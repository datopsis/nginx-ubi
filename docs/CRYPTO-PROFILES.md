# Cryptographic profiles

Set **one selector**, `NGINX_CRYPTO_PROFILE`, and recreate the container:

- `hybrid-pq` (default): prefer `X25519MLKEM768`, then explicit classical
  `X25519` and P-256 (`secp256r1`) fallback. TLS 1.3 only.
- `classical-compat`: X25519 and P-256; ML-KEM is excluded. TLS 1.3 only.
- `cnsa2`: reserved and unavailable. Selecting it fails startup. It needs a
  separately qualified ML-KEM-1024, signature, trust and suite policy.

This implements hybrid confidentiality with **classical authentication**.
A classical fallback is compatibility evidence, not hybrid evidence. No FIPS,
CNSA or full-stack post-quantum claim follows from selecting a profile.

The versioned data files in `container/crypto-profiles/` own ordered groups,
protocols, TLS 1.3 suites and exception-listener TLS 1.2 ciphers. There are no
algorithm environment overrides. Change the reviewed profile data, then run its
native contract before rollout. Profile files may be mounted read-only at
`/etc/nginx/crypto-profiles/`; unrecognized keys, duplicates, empty lists, unknown
or weak algorithms and protocols below TLS 1.3 are rejected. Adding an algorithm
requires allowlist review as well as native library qualification.

The non-root entrypoint parses data without shell evaluation, creates private
`/tmp/nginx-crypto` includes and runs `nginx -T` against the actual linked
OpenSSL before starting PID 1. This validates commands, certificates, keys and
trust files using NGINX's existing checks. It rejects crypto overrides in mounted
configuration outside the generated includes. Every shipped configuration
includes `/tmp/nginx-crypto/http.conf` in `http`; HTTPS, HTTP/2 gRPC and
`proxy_ssl_*`/`grpc_ssl_*` inherit the same policy. Custom configurations must
consume that include and keep certificate verification enabled for TLS upstreams.
The [proxy](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ssl_conf_command)
and [gRPC](https://nginx.org/en/docs/http/ngx_http_grpc_module.html#grpc_ssl_conf_command)
OpenSSL commands set upstream Groups and Ciphersuites separately from ingress.

Only `/tmp` is written. Keep the existing bounded writable tmpfs and read-only
config/key mounts. Profile changes require container recreation; certificate
renewal can still use `nginx -t` and SIGHUP. Re-running the entrypoint in the same
container refuses a pre-existing generated directory rather than replacing it.
Do not invoke the NGINX binary directly to bypass startup policy validation.
Existing HTTP-only profiles still serve HTTP by design; applying crypto policy
does not turn a plaintext listener into a TLS listener.

Startup logs contain profile name/version/SHA-256, ordered groups, protocols,
suites, legacy state and OpenSSL/provider versions. TLS access logs contain the
**selected** `$ssl_curve` as `tls_group`, plus protocol, cipher, resumption and
request ID. They never log Authorization, query strings or private keys. Empty
or unknown selected groups are unverified, never counted as PQ. Downstream logs
do not prove upstream negotiation: CI's TLS backend records its own selected
group and protocol for the actual proxied request.

## Isolated outside-client TLS 1.2 exception

Use `examples/profiles/legacy-outside/nginx.conf` and explicitly set
`NGINX_LEGACY_TLS12=on`. Only its **9443** outside-client listener gains TLS 1.2;
8443 and all upstream TLS remain TLS 1.3. With the opt-in absent or `off`, both
listeners refuse TLS 1.2. The option never adds listeners to other profiles.
The exception uses only ECDHE-RSA AES-GCM suites from the selected profile.

Before deploying an exception, record client, listener, reason, accountable
owner, review/expiry date and allowed suites in deployment configuration. Limit
9443 at the network boundary to those outside clients. Never send internal
service traffic there. No exception is enabled or published by the default image.
CI tests opt-in on and off and confirms 8443 never accepts TLS 1.2.

## Trino ingress

Mount `examples/profiles/trino/nginx.conf`, server certificate/key at the usual
`/etc/nginx/tls` paths, and share **only the network namespace** with Trino.
NGINX listens on 8443; Trino HTTP must bind only `127.0.0.1:8081` in that namespace.
Do not publish 8081, bind it to a bridge interface, or share Trino secrets with
NGINX. Trino operators configure `http-server.process-forwarded=true` where
supported and retain JWT and authorization checks.

Why: the Java 25 JSSE baseline lacks hybrid TLS named-group negotiation (a
standalone ML-KEM API does not provide it). NGINX's locked OpenSSL 3.5 provides
hybrid ingress while Java and outbound hops are qualified separately. This is
the boundary in lakehouse-integration `docs/PQ-PLAN.md` §5–8 at `ed986f6`.
NGINX preserves Authorization/JWT, request Host and request bodies; overwrites
X-Forwarded-For/Proto/Host/Port and strips untrusted Forwarded. Trino still
validates tokens and authorizes requests. There is no authentication in NGINX.

The native fixture verifies headers, streaming, separate key mounts, namespace
sharing, loopback-only backend access, no bridge bypass, certificate negatives
and actual ingress group selection. It is an HTTP backend fixture, **not Trino**:
real Trino secure-proxy JWT acceptance and OPA/SQL checks must be qualified in
trino-ubi/lakehouse-integration without disabling authentication. If that path
requires backend HTTPS, retain verified loopback HTTPS and qualify it separately.

![Trino hybrid ingress and runtime profile rendering](architecture/crypto-profiles.svg)

## Qualification boundary

The existing native amd64/arm64 image jobs run `tests/tls.sh` (Podman and Docker)
and `tests/tls-proxies.sh` (rootless Podman). Fresh verified OpenSSL operations
prove TLS 1.3/X25519MLKEM768, X25519 fallback, classical-only selection, hybrid-only
rejection in classical mode, and TLS 1.2 rejection/isolated opt-in. Actual HTTPS,
gRPC and upstream operations correlate server-selected groups with the request.
Existing trust, hostname, expiry, revocation, client identity and exposure tests
remain required. Unsupported/provider-specific behavior fails `nginx -T`; it is
not silently replaced with auto/default algorithms.

Follow-up in lakehouse-integration: update `docs/diagrams/pq-target.{md,svg}` for
this profile/8443 → loopback 8081 contract and inventory residual classical
outbound Java hops. This repo PR does not modify that separate repository.
