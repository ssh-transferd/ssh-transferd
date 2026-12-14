# Test results — 2026-12-13

Actual environment: Linux x86_64, Debian 13, rsync 3.4.1 (host test dependency, NOT the image version). No Docker, OpenSSH server or SSH client available.

Passed:
- POSIX shell syntax checks for scripts and tests.
- Account configuration defaults, CRLF handling and rejection of duplicate UID or obsolete access modes.
- Per-user key file association, same filenames, duplicate key preservation within and across accounts, no mutation of source files, key removal on regeneration. Synthetic key material used for assembly test only.
- Native auth config generation for all four choices (not actual authentication).
- rsync config generation and rejection of arbitrary command strings.
- Actual rsync protocol in separate Linux chroots with non-root UID/GID: uploads/downloads, RO rejection, account isolation, traversal rejection, symlink munging, shell command rejection, partial-file delta reuse (positive matched-data stats).

Not run: Alpine Docker build; OpenSSH key/password login and all four authentication modes; external SFTP subsystem and modern SCP; Docker read-only mount checks; real connection interruption/resumption; host key persistence; native ARM64/AMD64 integration; image scans; CI/release workflows. No claim of production readiness. `tests/integration.sh` covers these operational paths (except image scanning, which is in CI). Run it on a Docker host before relying on the service.
