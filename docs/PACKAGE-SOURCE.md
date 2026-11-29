# NGINX package-source decision

Status: official NGINX stable implemented for first-release qualification;
`nginx-2:1.30.8-1.el9.ngx` is the current qualification candidate. The
superseded Red Hat UBI AppStream development input remains documented in
[RPM provenance](RPM-PROVENANCE.md).

## Open source only

This project packages open source NGINX. No NGINX Plus capability is used,
documented, or assumed anywhere in the image, the examples, or the tests, and
none may be introduced without a separate licensing and support decision.

This is a design constraint rather than a preference, and it shapes several
profiles. Active upstream health checks (`health_check`), session persistence
(`sticky`), the `/api` and extended `status` surfaces, `keyval`, and
`zone_sync` are commercial features. Where a profile needs the behaviour they
provide, it solves the problem with open source directives and states the
resulting limitation instead of implying the capability exists: load balancing
uses passive `max_fails` and `fail_timeout`, readiness proxies to an upstream's
own health endpoint, and the operator status surface uses `stub_status`.

## Recommendation

Use the official NGINX stable RPM repository for the first release while
retaining digest-pinned Red Hat UBI 9 Minimal and Micro base images. The
selected implementation candidate is `nginx-2:1.30.8-1.el9.ngx`. Pin this
exact epoch, version, and release independently for each architecture. Do not
track the newest package implicitly during an ordinary or release build.

Package publication and package acquisition are separate decisions. NGINX
remains the publisher even when an approved intermediary transfers the
unchanged, signed RPM. All downloading and verification occurs before the
container build as defined in
[External artifact acquisition](ARTIFACT-ACQUISITION.md).

The current candidate is 1.30.8, published for both `x86_64` and `aarch64`
with a matching source RPM. Independent owner review of this changed selection
is **pending**; the previous candidate's review does not approve this refresh.
Publisher signatures, dependency locks, native runtime tests, SBOMs, and
scanner results must be checked before accepting release-candidate evidence.

### Why the candidate moved from 1.30.6

The weekly input-drift report (#42) identified stable 1.30.8 on both
architectures and moved UBI 9.8 Minimal/Micro manifest digests. Refresh both
native locks and bind the component inventory to their new SHA-256 values.
The [stable changelog](https://nginx.org/en/CHANGES-1.30) records the
1.30.7 resolver, HTTP/2, HTTP/3, stream, mail and TLS fixes, followed by
1.30.8's TLS 1.3 early-data CPU fix (CVE-2026-132779).

The [publisher advisory index](https://nginx.org/en/security_advisories.html)
lists CVE-2026-93479 as fixed in 1.30.6 and later. Thus 1.30.8 includes
the fix; this refresh is not its first fixed stable release. The watched
Grype-only finding must still be assessed using retained scanner evidence;
no finding is suppressed by this version selection.

### Why the candidate moved from 1.30.5

The [upstream advisory index](https://nginx.org/en/security_advisories.html)
now identifies 1.30.6 as fixing CVE-2026-15176, CVE-2026-93479,
CVE-2026-95101, CVE-2026-97629, and CVE-2026-97205. The previously reported
unfixed alias/rewrite and AIO findings therefore have a stable update available.
CVE-2026-15176 requires alias plus rewrite using `$request_filename`;
CVE-2026-97205 concerns asynchronous file I/O, including SSI with AIO.
Configuration-specific exposure does not justify retaining the vulnerable
package or suppressing scanner findings. Both signed 1.30.6 RPM seeds retain
the existing approved signing fingerprint.

### Why the candidate moved from 1.30.4

CVE-2026-90439, a **major**-severity buffer overflow when using `map` with a
regular expression, affects 1.29.2 through 1.31.5 and is fixed in 1.30.5.

This one is not a theoretical exposure for this project. Every configuration
profile validates the inbound correlation identifier with a regular-expression
`map` over `$http_x_request_id`, so the affected construct evaluates a
client-supplied header on every request in every profile. The control that
exists to bound an untrusted value sat on the vulnerable path.

The two advisories fixed in 1.30.4 covered the slice and SSI modules, which no
profile enables. The distinction matters: an advisory against an unused module
is a reason to schedule an update, and this one was a reason to make it
promptly.

The scheduled input-drift check reported 1.30.5 the week it published.

The release workflow must recheck the advisory index and repository state
before freezing final inputs. A superseding stable package or new advisory
requires a reviewed lock update or an explicit, time-bounded acceptance; an
ordinary build must never follow that change automatically.

Prefer stable over mainline for the initial release. Mainline provides features
sooner but creates a faster qualification and update cadence. A mainline-only
feature should be identified and approved before accepting that cost.

## Why change

The official NGINX repository makes upstream stable releases available sooner
than the RHEL application stream. That reduces dependence on Red Hat's module
stream cadence and makes the image's displayed NGINX version easier to compare
with upstream security advisories.

An older Red Hat version is not automatically unpatched. Red Hat can backport
security corrections while retaining the upstream version and identifying the
change in the RPM release. Moving suppliers trades that backport and RHEL
integration model for NGINX's release cadence; it does not eliminate patch
management.

## Comparison

| Area | Red Hat UBI AppStream RPM | Official NGINX RPM |
| --- | --- | --- |
| Release cadence | RHEL module-stream lifecycle with Red Hat backports. | NGINX stable or mainline release cadence. |
| Package position | Superseded development input: `nginx-core-2:1.26.3-9.module+el9.8.0+24845+a897661e.4`, itself a replacement for a module build withdrawn upstream. | Selected candidate: `nginx-2:1.30.8-1.el9.ngx`. |
| Package trust | Red Hat repository metadata and release key. | NGINX repository and NGINX signing key. |
| Platform statement | Packaged as part of UBI/RHEL content. | NGINX documents RHEL 9 packages for x86_64 and aarch64; this project must qualify them on UBI 9. |
| Security maintenance | Red Hat errata and backported fixes. | New upstream NGINX package releases. |
| Package shape | Minimal `nginx-core` plus `nginx-filesystem`. | One main `nginx` RPM containing standard binary, debug binary, service files, defaults, and documentation. |
| Scanner interpretation | Red Hat package metadata and advisories. | NGINX `.el9.ngx` metadata; scanner matching and advisory coverage require validation. |
| Controlled network | Mirror or snapshot UBI repositories. | Mirror or snapshot both UBI dependencies and NGINX packages, keys, metadata, and source RPMs. |
| Vendor support | Aligns with Red Hat's packaged content boundary. | Introduces NGINX as an additional software supplier; no Red Hat support claim for this combination. |

## Change difficulty

This is a moderate change. The multi-stage UBI design, rootless runtime,
unprivileged ports, custom configuration, and package-manager-free final image
can remain. The package acquisition and assurance boundary must change.

Implementation requires:

1. Choose official stable or mainline; stable is recommended.
2. Acquire the NGINX signing key outside the container build through a reviewed
   process, verify its full fingerprint, pin its checksum, and define
   key-expiration and rotation handling. The official key bundle observed on
   2026-09-12 has SHA-256
   `55385da31d198fa6a5012d40ae98ecb272a6c4e8fffffba94719ffd3e87de37a`
   and contains three primary keys. The selected 1.30.8 RPMs are signed by
   fingerprint `8540 A6F1 8833 A80E 9C16 53A4 2FD2 1310 B49F 6B46`; the
   artifact locks accept that signer specifically. Do not infer approval of
   every certificate in the downloaded bundle. The official installation
   instructions also identify the older
   `573B FD6B 3D8F BC64 1079 A6AB ABF5 BD82 7BD9 BF62` fingerprint, so key
   rotation must compare the actual package signer with independently reviewed
   NGINX key information.
3. Resolve and download the exact NGINX RPM and dependency closure outside the
   build through the configured approved artifact source.
4. Verify RPM signatures, fingerprints, checksums, NEVRA, architecture, and
   bundle completeness before starting the build.
5. Install the verified local bundle into `/runtime` with build networking and
   pulling disabled, then remove package tools and service-management content
   not needed at runtime from the final image.
6. Reconcile package-created users, directories, default configuration, debug
   binary, service files, and dependencies with the arbitrary-UID design.
7. Compare installed modules from `nginx -V` with every intended use case and
   record any added or removed capability.
8. Repeat rootless, arbitrary-UID, read-only-root, dropped-capability, logging,
   graceful shutdown, reverse-proxy, and TLS tests.
9. Regenerate native AMD64 and ARM64 SBOMs and vulnerability results. Verify
   that both scanners correctly identify the NGINX package and findings.
10. Record binary RPM and source RPM locations, checksums, signatures, licenses,
   update ownership, mirror procedure, and release evidence.

The official RPM declares dependencies including UBI-provided OpenSSL, PCRE2,
zlib, shell, user-management, process, and service packages. Some of those are
packaging-time conveniences rather than runtime requirements, so the prototype
must measure the final dependency closure and remove files only when tests and
license records show that doing so is safe.

## Versioning impact

Changing package suppliers changes image contents and release evidence. Because
no image release exists yet, the first accepted direct-NGINX build uses the
approved date-based release identifier. A supplier or channel change after
release requires a new immutable release date and daily sequence even when the
displayed NGINX version remains the same.

The package supplier and exact RPM EVR belong in OCI labels, the SBOM,
provenance, and the release evidence. They do not need another field in the
human-readable release tag.

## Acceptance criteria

Approve the direct RPM only when:

- an exact stable RPM exists for both release architectures;
- signing-key authenticity and package signature verification are automated;
- all direct downloads and base images are immutably selected;
- CI downloads and verifies all artifacts before a network-disabled build;
- the acquisition process introduces no credentials or private trust material
  into the build context or image;
- required NGINX modules and configuration behavior match the supported uses;
- rootless and restricted-runtime tests pass on both architectures;
- Trivy and Grype findings receive vendor-advisory review;
- the final image contents and size are understood;
- source, license, support, update, and controlled-network responsibilities are
  documented; and
- a rollback to the last accepted package input has been rehearsed.

## Authoritative NGINX references

- [Official Linux packages, repositories, keys, and supported platforms](https://nginx.org/en/linux_packages.html)
- [Stable RHEL 9 x86_64 RPM repository](https://nginx.org/packages/rhel/9/x86_64/RPMS/)
- [Stable RHEL 9 aarch64 RPM repository](https://nginx.org/packages/rhel/9/aarch64/RPMS/)
- [NGINX security advisories](https://nginx.org/en/security_advisories.html)
