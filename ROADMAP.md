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
