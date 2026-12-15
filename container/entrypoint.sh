#!/usr/bin/env bash
# No mounted file is modified; the master replaces this non-root process.
set -euo pipefail
profile=${NGINX_CRYPTO_PROFILE-hybrid-pq}
case "${profile}" in
    hybrid-pq|classical-compat) ;;
    *) echo "crypto: unknown or unavailable profile" >&2; exit 1 ;;
esac
legacy=${NGINX_LEGACY_TLS12-off}
case "${legacy}" in
    on|off) ;;
    *) echo "crypto: NGINX_LEGACY_TLS12 must be on or off" >&2; exit 1 ;;
esac
# Parse data, never source shell code. Unknown/duplicate keys fail closed.
declare -A policy=()
while IFS='=' read -r key value; do
    case "${key}" in
        version|groups|protocols|suites|legacy_ciphers) ;;
        *) echo "crypto: unknown profile key" >&2; exit 1 ;;
    esac
    test -n "${value}" && test -z "${policy[${key}]+set}" || {
        echo "crypto: empty or duplicate profile key" >&2; exit 1;
    }
    policy[${key}]=${value}
done < "/etc/nginx/crypto-profiles/${profile}.profile"
test "${#policy[@]}" = 5 && test "${policy[version]}" = 1 \
    && test "${policy[protocols]}" = TLSv1.3 || {
    echo "crypto: unsupported schema or protocol (TLS 1.3 required)" >&2; exit 1;
}
validate_list() {
    local list=$1 kind=$2 item seen=:
    local -a items
    [[ "${list}" != :* && "${list}" != *: && "${list}" != *::* ]] || return 1
    IFS=: read -r -a items <<< "${list}"
    for item in "${items[@]}"; do
        [[ "${seen}" != *":${item}:"* ]] || return 1
        seen+="${item}:"
        case "${kind}:${item}" in
            groups:X25519|groups:secp256r1) ;;
            groups:X25519MLKEM768) test "${profile}" = hybrid-pq || return 1 ;;
            suites:TLS_AES_256_GCM_SHA384|suites:TLS_AES_128_GCM_SHA256|suites:TLS_CHACHA20_POLY1305_SHA256) ;;
            legacy_ciphers:ECDHE-RSA-AES256-GCM-SHA384|legacy_ciphers:ECDHE-RSA-AES128-GCM-SHA256) ;;
            *) return 1 ;;
        esac
    done
}
for kind in groups suites legacy_ciphers; do
    validate_list "${policy[${kind}]}" "${kind}" || {
        echo "crypto: unknown, weak or duplicate ${kind}" >&2; exit 1;
    }
done
if test "${profile}" = hybrid-pq; then
    [[ "${policy[groups]}" == X25519MLKEM768:* ]] \
        && [[ ":${policy[groups]}:" == *:X25519:* ]] || {
        echo "crypto: hybrid preference and classical fallback required" >&2; exit 1;
    }
fi
# mkdir refuses pre-existing paths, including symlinks, in the shared /tmp.
umask 077
# Preserve the established missing-/tmp diagnostic and NGINX temp-path contract.
mkdir -p /tmp/nginx-client-body
mkdir /tmp/nginx-crypto
for prefix in ssl proxy_ssl grpc_ssl; do
    {
        printf '%s_protocols %s;\n' "${prefix}" "${policy[protocols]}"
        printf '%s_ciphers %s;\n' "${prefix}" "${policy[legacy_ciphers]}"
        printf '%s_conf_command Ciphersuites %s;\n' "${prefix}" "${policy[suites]}"
        printf '%s_conf_command MinProtocol TLSv1.3;\n' "${prefix}"
        printf '%s_conf_command MaxProtocol TLSv1.3;\n' "${prefix}"
        if test "${prefix}" = ssl; then
            printf 'ssl_ecdh_curve %s;\nssl_prefer_server_ciphers on;\n' "${policy[groups]}"
        else
            printf '%s_conf_command Groups %s;\n' "${prefix}" "${policy[groups]}"
        fi
    } >> /tmp/nginx-crypto/http.conf
done
# Only the dedicated outside-client listener includes this override.
if test "${legacy}" = on; then
    sed -e 's/ssl_protocols TLSv1.3;/ssl_protocols TLSv1.2 TLSv1.3;/' \
        -e 's/ssl_conf_command MinProtocol TLSv1.3;/ssl_conf_command MinProtocol TLSv1.2;/' \
        -e '/^proxy_ssl/d' -e '/^grpc_ssl/d' \
        /tmp/nginx-crypto/http.conf > /tmp/nginx-crypto/legacy.conf
fi
# An empty include leaves the isolated listener at TLS 1.3 when opt-in is off.
touch /tmp/nginx-crypto/legacy.conf
# NGINX validates these commands against its actual linked OpenSSL/provider,
# including keys, trust files and all rendered listener/upstream settings.
nginx -T "$@" > /tmp/nginx-crypto/effective.conf
# NGINX dumps included source files. Reject crypto overrides outside the renderer,
# including values OpenSSL might silently ignore in a colon-separated cipher list.
source_file=
policy_included=off
tls_used=off
while read -r line; do
    case "${line}" in
        '# configuration file '*) source_file=${line#\# configuration file }; source_file=${source_file%:};
            test "${source_file}" != /tmp/nginx-crypto/http.conf || policy_included=on
            continue ;;
        \#*|'') continue ;;
    esac
    if [[ "${line}" =~ (ssl_certificate|proxy_pass[[:space:]]+https:|grpc_pass[[:space:]]+grpcs:) ]]; then
        tls_used=on
    fi
    case "${line}" in
        *ssl_protocols*|*ssl_ciphers*|*ssl_ecdh_curve*|*ssl_conf_command*)
            case "${source_file}" in
                /tmp/nginx-crypto/http.conf|/tmp/nginx-crypto/legacy.conf) ;;
                *) echo "crypto: policy override outside generated includes" >&2; exit 1 ;;
            esac
            ;;
    esac
done < /tmp/nginx-crypto/effective.conf
if test "${tls_used}" = on && test "${policy_included}" != on; then
    echo "crypto: TLS configuration must include generated HTTP policy" >&2; exit 1
fi
rm /tmp/nginx-crypto/effective.conf
openssl version >&2
openssl list -providers >&2
digest=$(sha256sum "/etc/nginx/crypto-profiles/${profile}.profile")
printf 'crypto profile=%s version=%s sha256=%s groups=%s protocols=%s suites=%s legacy_outside_tls12=%s\n' \
    "${profile}" "${policy[version]}" "${digest%% *}" "${policy[groups]}" \
    "${policy[protocols]}" "${policy[suites]}" "${legacy}" >&2
exec nginx "$@"
