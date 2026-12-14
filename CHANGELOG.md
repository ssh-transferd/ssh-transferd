# Changelog

## 0.1.1 — 2026-12-14 (development)

- Use native APK minimum-version constraints instead of parsing package descriptions.
- Provide `/dev/null` and root account entries in the build-time chroot.
- Wait for received upload data and saved partial files in interruption tests, and refresh the Docker host port after restart.
- Validate Docker builds and full integration tests locally on ARM64 and emulated AMD64; Trivy reports no HIGH or CRITICAL vulnerabilities on either image.

## 0.1.0 — 2026-12-13 (development)

Independent Alpine-only project, replacing the experimental rsync-ssh-gateway prototype. All users support SFTP, modern SCP and rsync daemon over SSH. Two data access modes: ro/rw. Four native SSH authentication configurations. Per-account public-key folders, no duplicate checks or deduplication. Persistent Ed25519 host identity, explicit data volumes, per-user chroot and tests. Docker and OpenSSH integration not yet validated in the generation environment.
