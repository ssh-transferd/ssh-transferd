# Changelog

## 0.1.0 — 2026-12-13 (development)

Independent Alpine-only project, replacing the experimental rsync-ssh-gateway prototype. All users support SFTP, modern SCP and rsync daemon over SSH. Two data access modes: ro/rw. Four native SSH authentication configurations. Per-account public-key folders, no duplicate checks or deduplication. Persistent Ed25519 host identity, explicit data volumes, per-user chroot and tests. Docker and OpenSSH integration not yet validated in the generation environment.
