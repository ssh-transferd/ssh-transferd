# ssh-transferd

**One SSH server. Three ways to transfer files.**

A small Alpine-only container for SFTP, modern SCP and rsync daemon over SSH. Every account uses the same three protocols, the same data directory and one of two access modes (`rw` or `ro`). No interactive shell, no Python, no Perl, no Bash, no database, no separate rsync port.

> v1.0.5 — current stable release. Supports SFTP, modern SCP and rsync daemon over SSH, with a shared OpenSSH/rsync client. See the [release evidence](docs/release.md#v1-readiness-review--2026-12-16), [security model and review](docs/security.md), and [support policy](SECURITY.md). GHCR image publication remains manual; a Git tag alone does not publish an image.

## Quick start

For a ready-to-run server and Docker client using published images, see
[QUICKSHEET.md](QUICKSHEET.md).

Requirements: Docker Engine or Docker Desktop with Compose v2; a modern OpenSSH client (9+ for SCP); a modern rsync client (3.x recommended; on macOS, `brew install rsync`). The sample Compose builds locally and binds port 2222 to loopback. Published images use GHCR; the sample builds locally.

1. Copy your **public** keys to the account directories. The `alice` and `bob` examples must both have at least one key; reuse a public key if you want to test both accounts.

   ```sh
   cp ~/.ssh/id_ed25519.pub config/keys/alice/laptop.pub
   cp ~/.ssh/id_ed25519.pub config/keys/bob/laptop.pub
   mkdir -p data/alice data/bob
   ```

2. Ensure the backing directories are accessible to their numeric owners. On Linux, for newly created directories only:

   ```sh
   sudo chown 10001:10001 data/alice
   sudo chown 10002:10002 data/bob
   sudo chmod 0700 data/alice data/bob
   ```

   Docker Desktop bind mount permissions may behave differently. For reproducible Mac/Windows deployments, prefer Docker named volumes: see [named-volume example](examples/named-volumes/README.md). The server never changes ownership or permissions of existing data.

3. Build and start:

   ```sh
   docker compose build --pull --no-cache
   docker compose up -d
   docker compose logs -f ssh-transferd
   ```

4. Verify the host key fingerprint through the trusted Docker control plane before accepting the SSH host key:

   ```sh
   docker compose exec ssh-transferd ssh-keygen -lf /hostkeys/ssh_host_ed25519_key.pub
   ```

## Transfer files

```sh
# SFTP: session starts in /data
sftp -P 2222 alice@127.0.0.1

# SCP: OpenSSH 9+ uses SFTP by default
scp -P 2222 ./file.zip alice@127.0.0.1:/data/

# rsync upload, with resumable partial files
rsync -rtv --partial-dir=.rsync-partial --progress \
  -e 'ssh -p 2222' ./local/ alice@127.0.0.1::data/

# rsync download
rsync -rtv -e 'ssh -p 2222' alice@127.0.0.1::data/ ./local/

# list the rsync module
rsync -e 'ssh -p 2222' alice@127.0.0.1::
```

The `::data` form with explicit `-e ssh` selects rsync daemon mode **over SSH**. Single-colon rsync, standalone rsync TCP port 873, legacy `scp -O`, arbitrary commands and interactive SSH shells are deliberately not supported. An `rw` account can delete or overwrite files using any supported protocol. `ro` accounts can download but not modify data. The same account can freely switch protocols.

For older machines, see the
[modern Docker transfer client](docs/client-container.md) for the local image,
UID/GID options and manual GHCR publication. Legacy SCP and classic rsync remain
unsupported.

## Configuration

`config/users.conf`:

```text
# username:uid:gid:access[:auth]
alice:10001:10001:rw:key
bob:10002:10002:ro:key
```

| Field        | Values                                                             |
| ------------ | ------------------------------------------------------------------ |
| `username`   | lowercase ASCII account name, 1–32 characters                      |
| `uid`, `gid` | distinct IDs per account, 1000–60000                               |
| `access`     | `rw` or `ro` (must match Docker mount mode)                        |
| `auth`       | `key` (default), `password`, `key-or-password`, `key-and-password` |

Each account requires an explicit volume mounted at `/jails/<username>/data`, using the corresponding `rw` or `ro` mode. `/config` must be read-only; `/hostkeys` must be a persistent writable volume. Existing filesystem ownership and permissions remain the administrator's responsibility. The chroot root is owned by root; writable data lives in its `data` subdirectory.

### User keys

```text
config/keys/
  alice/
    laptop.pub
    nas.pub
  bob/
    laptop.pub
```

One or more plain OpenSSH public keys per `.pub` file; multiple files per account. Files may have the same names across accounts. The same key may occur in multiple files or accounts, including intentional sharing. **No duplicate detection, no deduplication, no cross-account uniqueness policy.** Source keys are never overwritten or renamed. Startup rebuilds `/etc/ssh/authorized_keys/<username>` from that account's files. Key comments and file names are not used to authenticate. See [configuration details](docs/configuration.md).

### Passwords (optional)

Passwords are disabled by default. To enable them, choose the appropriate per-user authentication mode and mount a SHA-512 crypt password hash as `/run/secrets/<username>.hash`. Do not put plaintext passwords in configuration or environment variables. On a host with OpenSSL supporting `passwd -6`:

```sh
mkdir -p secrets/passwords
umask 077
openssl passwd -6 > secrets/passwords/charlie.hash
```

This prompts for a password. Hashes are sensitive and must be kept out of Git. See [password example](examples/password-auth/README.md). Passwords and combinations use native OpenSSH authentication; `key-and-password` requires both, not necessarily independent authentication factors.

### Host keys

An Ed25519 host key is generated on the first startup, or an existing valid Ed25519 host key can be imported. The `/hostkeys` volume persists the private key, public key and initialization marker. The private key is not overwritten; missing public keys can be derived; mismatched or missing initialized private keys stop startup. Back up this volume securely. Never use `docker compose down -v` on a production deployment unless you intend to delete its named volumes, including the host identity.

### Changes and updates

Edit the mounted configuration, then `docker compose restart ssh-transferd` if only account keys or user definitions change and the required mounts already exist. For changes to mounts or secrets, use `docker compose up -d --force-recreate`. Restart terminates existing sessions. Removing a key prevents future authentication after the restart. For security upgrades use `docker compose build --pull --no-cache` then `docker compose up -d --force-recreate`.

The pinned Alpine tag and digest identify the **starting image**, not the final
installed package versions. Each fresh build runs `apk upgrade`, which can also
update the `alpine-release` package: a build starting from `alpine:3.25.0@sha256:...`
can therefore report **Alpine 3.25.1** inside the resulting container. This applies
to the server, public client and acceptance client. Updates stay within the
configured **3.25** repository branch; moving to 3.26 or enabling edge repositories
requires an explicit configuration change. Existing images and running containers
do not update themselves: rebuild and recreate them to apply updates.

The [weekly dependency watch](docs/release.md#weekly-dependency-watch) reports new
Alpine and critical-component versions for review; it does not publish updates.

## Design and security

- Alpine 3.25.0 base pinned by digest, current OpenSSH and rsync packages; build refuses versions older than the documented security floors.
- Root-owned per-user OpenSSH chroot; unprivileged transfer process; no password hashes, user authorization files or host private keys inside the chroot.
- Strict literal command dispatcher selects external SFTP or rsync daemon; no evaluation of client commands; no PTY or forwarding.
- Native read-only flags plus required Docker read-only mount for `ro` accounts.
- No automatic changes to customer data ownership, no password in cleartext, no secret keys in image layers.
- One port, no standalone rsync daemon listener.
- rsync symlink munging enabled; links created through SFTP may behave differently. Regular file transfers are the main use case. Chroot prevents access to other accounts' jails; public runtime files inside one's own jail may be readable through SFTP. No promise of a data-only virtual filesystem.

See [architecture](docs/architecture.md), [security model](docs/security.md), and [migration from atmoz/sftp](docs/migration-from-atmoz.md).

## Tests and supported architecture targets

```sh
./tests/unit.sh
./tests/integration.sh    # Docker + modern rsync, OpenSSH clients, disposable volumes
# Optional Linux root-only test (not full SSH or Alpine integration):
sudo ./tests/local-chroot.sh
```

The CI workflow targets `linux/amd64` and `linux/arm64` on native GitHub-hosted runners. Native release validation is recorded in the [release evidence](docs/release.md#v1-readiness-review--2026-12-16). CI includes vulnerability scans; separate manual release workflows build multiarchitecture manifests with SBOM and provenance. See [test status](tests/TEST-RESULTS.md), [release process](docs/release.md), and [ROADMAP.md](ROADMAP.md).

## Support

Use [GitHub Issues](https://github.com/ssh-transferd/ssh-transferd/issues) for
ordinary support and bugs. For suspected vulnerabilities, use the private channel
described in [SECURITY.md](SECURITY.md); do not publish exploit details in Issues.
From v1.0.0, fixes target the latest stable 1.x release of each image only; see
the [supported-version policy](SECURITY.md#supported-versions).

## License

MIT for the project's own files, with the attribution recorded in [LICENSE](LICENSE). Alpine packages and upstream programs retain their own licenses. In particular, redistribution of rsync binaries requires compliance with the applicable GPL obligations; see [NOTICE.md](NOTICE.md). No code from atmoz/sftp is included.

## Published images and acceptance

The release policy supports these references (examples do not imply that each alias
has already been published):

```sh
docker pull ghcr.io/ssh-transferd/ssh-transferd:0.1.3
docker pull ghcr.io/ssh-transferd/ssh-transferd:0.1
docker pull ghcr.io/ssh-transferd/ssh-transferd:latest
docker pull ghcr.io/ssh-transferd/ssh-transferd:dev
```

Exact versions are immutable. Stable releases advance eligible `major.minor` and
`latest` aliases; prereleases advance only `dev`, with SemVer safeguards against
regression. Images target Linux AMD64 and ARM64. Publication is manually approved;
see the [release process](docs/release.md).

The Docker-based [acceptance harness](tests/acceptance/README.md) tests published
images or a locally built image without pulling that target:

```sh
docker build --pull --no-cache -t ssh-transferd:local .
tests/acceptance/run.sh --local-image ssh-transferd:local --suite smoke
tests/acceptance/run.sh --tag 0.1.3 --suite smoke
```

It supports smoke/normal/security/stress/full suites, filters, volume/bind storage,
optional migration from a published image, and Markdown/JSON/JUnit reports and
sanitized diagnostic archives. The same dedicated Alpine client image runs locally on macOS/Linux and on GitHub,
with base images pinned by digest and APKs upgraded to the latest available
versions in the selected stable Alpine branch on each fresh build. The launcher
bypasses Docker build cache; actual tool/package versions and image IDs are recorded.
The client shares the host
Docker socket and therefore has powerful host access;
run trusted tooling in a dedicated directory. Perl and the client image are test
requirements only and are excluded from the Alpine server image.
