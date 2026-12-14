# Contributing

Keep it small: POSIX shell, Alpine packages, native OpenSSH/rsync behavior, two access modes. Avoid adding custom policy or runtime dependencies without a concrete reason. Add tests for any security-sensitive behavior. Never commit production credentials, private keys, data or password hashes. Run `tests/unit.sh` and `tests/integration.sh` before submitting changes. Preserve source keys and avoid automatic mutations of backing storage. Document limitations and migration implications. See SECURITY.md for private reports.
