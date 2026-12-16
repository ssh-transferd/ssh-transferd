# Roadmap

## Before stable v1 release

- [x] Run native AMD64 and ARM64 release checks (v0.3.0 server/client workflows reported successful by the maintainer).
- [x] Record successful public server/client workflow URLs and preserve inspected public SBOM/provenance and local security evidence.
- [ ] Attach the reviewed source/evidence assets to the manual GitHub release and preserve authenticated workflow reports.
- [x] Run password, key revocation, RO and concurrent-session security acceptance against the published Alpine v0.3.0 server (local native ARM64).
- [x] Review privilege drop, jail construction and isolation source paths locally; record scope and limitations in docs/security.md.
- [x] Verify malicious-symlink confinement in the published-image security suite.
- [x] Assess the security review supplied by the maintainer and record each finding/disposition in docs/security.md (no claim of audit certification).
- [x] Define support for the latest stable 1.x server/client releases in SECURITY.md, effective when v1.0.0 is published.
- [x] Verify published image sizes, HIGH/CRITICAL scans and SBOM/provenance payload consistency (2026-12-16; see docs/release.md).
- [x] Retain the established project name, GHCR namespaces and LICENSE attribution; record all source mappings and collect/verify sources for the published images.
- [x] Enable GitHub private vulnerability reporting (confirmed by the maintainer) and document GitHub Issues/private reports in SECURITY.md.
- [x] Confirm receipt of private vulnerability report notifications (tested and confirmed by the maintainer on 2026-12-16).
- [ ] Prepare/tag v1.0.0 with maintainer approval, run both native manual publishers and verify v1 source mapping before the manual GitHub release.

See the dated [v1 readiness review](docs/release.md#v1-readiness-review--2026-12-16)
for verified published digests, local checks and remaining release gates.

## Later, only if justified

- More Alpine-supported architectures after native tests.
- Operator documentation for quotas, external log collection, snapshots and shared storage.
- Image signing and automated security rebuilds with tested CI.

## Architecture decision — 2026-12-16

Classic rsync over SSH (`user@host:/data/`) is **NO-GO**. No evaluated solution
has demonstrated sufficient security, compatibility and performance within the
project's minimal runtime and maintenance constraints. Do not implement it or
resume exploration without an explicit maintainer decision to reopen the topic.

`rrsync` and a Python runtime are excluded from the solution. A custom POSIX
shell parser is also rejected; a compiled syntax probe is not an approved
dispatcher. Keep SFTP, modern SCP and rsync daemon over SSH
(`user@host::data/`).

See the
[recorded decision and historical evidence](docs/research/rsync-classic-over-ssh.md).

Legacy SCP (`scp -O`) is also excluded, including an optional compatibility mode.
Restricting wildcard/path behavior would complicate compatibility and user
instructions. Keep modern SCP over SFTP. Older hosts should use a recent OpenSSH
client, installed locally or provided by a client-only container, rather than
relaxing server restrictions.

Non-goals: classic rsync over SSH, legacy SCP compatibility, Debian variant, custom identity policy,
duplicate-key tracking, database, web UI, Python/Perl/Bash runtime, unrestricted
SSH shell, rsync-only deposit modes, password plaintext configuration.
