# Roadmap

## Before public release

- [ ] Run native AMD64 and ARM64 Docker integration matrix; fix failures.
- [ ] Run password, key revocation, RO and concurrent-session tests on current Alpine.
- [ ] Audit privilege drop, jail file permissions and filesystem isolation, including malicious symlinks.
- [ ] Verify image size, CVE scan and actual build provenance/SBOM.
- [ ] Confirm project name, registry namespaces, copyright and upstream source redistribution obligations.
- [ ] Enable private vulnerability reporting and document maintainer contact.
- [ ] Publish immutable versioned tags, then latest only after acceptance.

## Later, only if justified

- More Alpine-supported architectures after native tests.
- Operator documentation for quotas, external log collection, snapshots and shared storage.
- Image signing and automated security rebuilds with tested CI.

Non-goals: Debian variant, custom identity policy, duplicate-key tracking, database, web UI, Python/Perl/Bash runtime, unrestricted SSH shell, rsync-only deposit modes, password plaintext configuration.
