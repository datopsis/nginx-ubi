#!/usr/bin/env bash
# Resolver-only transfer: metadata integrity is not available in this path.
set -Eeuo pipefail

url=${1:?usage: download-source.sh URL DESTINATION}
destination=${2:?usage: download-source.sh URL DESTINATION}

for attempt in 1 2 3; do
    status=0
    http_code=$(curl --fail --location --proto '=https' --proto-redir '=https' \
        --silent --show-error --write-out '%{http_code}' \
        --connect-timeout 20 --speed-limit 1024 --speed-time 30 \
        --output "${destination}" "${url}") || status=$?
    if test "${status}" -eq 0; then
        exit 0
    fi
    rm -f -- "${destination}"
    # HTTP errors take precedence over transport errors. In particular, curl's
    # built-in --retry would also retry 408, which the owner rule excludes.
    case "${http_code}" in
        429|5[0-9][0-9]) retry=true ;;
        4[0-9][0-9]) retry=false ;;
        *)
            case "${status}" in
                5|6|7|18|28|52|55|56) retry=true ;;
                *) retry=false ;;
            esac
            ;;
    esac
    if test "${retry}" = false || test "${attempt}" -eq 3; then
        exit "${status}"
    fi
    sleep "$((2 ** (attempt - 1)))"
done
