# Test results — 2026-12-14

Environment: macOS on Apple Silicon with Docker Desktop, Alpine 3.24.4 containers,
and rsync 3.5.2 on the client. ARM64 ran natively; AMD64 ran under emulation.

Passed:
- Unit tests and POSIX shell syntax checks (`./tests/unit.sh`).
- Docker image builds for Linux ARM64 and AMD64.
- Full `tests/integration.sh` suite against both images: OpenSSH authentication
  in all four modes, SFTP/SCP/rsync transfers, read-only access and isolation,
  interrupted upload with partial-file reuse, key revocation, restart and host
  key persistence.
- Trivy scans of both images: zero HIGH or CRITICAL vulnerabilities, including
  unfixed findings, using the database downloaded on the test date.
- `git diff --check`.

The integration test waits for actual upload data before interrupting the
connection and refreshes the ephemeral Docker host port after restart.
GitHub Actions has not been rerun with these changes. AMD64 validation was
emulated, not performed on a native AMD64 host.

## Previous results — 2026-12-13

Actual environment: Linux x86_64, Debian 13, rsync 3.4.1 (host test dependency, NOT the image version). No Docker, OpenSSH server or SSH client available.

Passed:
- POSIX shell syntax checks for scripts and tests.
- Account configuration defaults, CRLF handling and rejection of duplicate UID or obsolete access modes.
- Per-user key file association, same filenames, duplicate key preservation within and across accounts, no mutation of source files, key removal on regeneration. Synthetic key material used for assembly test only.
- Native auth config generation for all four choices (not actual authentication).
- rsync config generation and rejection of arbitrary command strings.
- Actual rsync protocol in separate Linux chroots with non-root UID/GID: uploads/downloads, RO rejection, account isolation, traversal rejection, symlink munging, shell command rejection, partial-file delta reuse (positive matched-data stats).

Not run: Alpine Docker build; OpenSSH key/password login and all four authentication modes; external SFTP subsystem and modern SCP; Docker read-only mount checks; real connection interruption/resumption; host key persistence; native ARM64/AMD64 integration; image scans; CI/release workflows. No claim of production readiness. `tests/integration.sh` covers these operational paths (except image scanning, which is in CI). Run it on a Docker host before relying on the service.
