# Modern transfer client in Docker

The project includes a general-purpose Alpine client in
[`clients/openssh-client/`](../clients/openssh-client/). It supplies `ssh`, modern
`scp`, `sftp` and `rsync`. Older hosts can use it instead of weakening server
restrictions. Modern SCP uses SFTP; do not pass `-O`. The supported rsync interface
remains daemon mode over SSH with explicit `-e ssh` and `::data`.

The host still needs Docker and a kernel capable of running the image. Supported
image platforms are Linux AMD64 and ARM64. This is a project-built image based on
[official Alpine](https://hub.docker.com/_/alpine), not an OpenSSH-project image.

## Build and inspect locally

From the repository root:

```sh
docker build --pull --no-cache -t ssh-transferd-openssh-client:local clients/openssh-client
docker run --rm ssh-transferd-openssh-client:local ssh -V
docker run --rm ssh-transferd-openssh-client:local rsync --version
docker run --rm ssh-transferd-openssh-client:local cat /opt/openssh-client/packages.json
```

The server and public client use Alpine 3.25.0, pinned to multiarchitecture digest
`sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc`.
Every fresh build runs `apk upgrade` for inherited packages, then installs the latest available
OpenSSH client, rsync and su-exec from the selected stable Alpine branch. APK
versions are not locked: security updates take priority over identical versions
between builds or architectures. Installed versions, origins and licenses are
recorded in `/opt/openssh-client/packages.json`; tool versions are recorded too.

Use `--no-cache` when rebuilding so Docker reruns package updates. An existing
image or running container does not update itself: rebuild, test and publish a new
image, then recreate the client from that image. Keep a published image by digest
when an investigation needs the exact same userland.

The pinned digest fixes the starting image, not the final Alpine patch version.
`apk upgrade` can update `alpine-release`, so the resulting client may report
**3.25.1** even though `FROM` still names **3.25.0**. It stays in the configured
3.25 branch; moving to another branch or enabling edge is explicit. The same rule
applies to the server and acceptance image. See
[updates and Alpine versions](../README.md#changes-and-updates).

There is no SSH server, listening port, Python, Perl, Bash, Docker CLI or embedded
credential in this client. The additional native `su-exec` package drops privileges
without interpreting command arguments.

## Users and file ownership

The entrypoint creates a non-root transfer account and a private temporary home,
then execs the supplied command as that account. Defaults are UID/GID 1000:1000.
Use `CLIENT_UID` and `CLIENT_GID` to match the local user on Linux; no mounted work
tree or credential file is chowned or chmodded by the entrypoint.

Both values must be positive integers at most 2147483647. Root IDs and a UID
already reserved by an unrelated image account are rejected. An existing image
GID can be reused. Use a fresh container when changing IDs. The default root
entrypoint needs writable account files and a writable temporary directory before
privilege drop; do not assume this startup path supports a read-only rootfs.
Passing an arbitrary Docker `--user` bypasses account creation and may leave
OpenSSH unable to resolve the UID. Prefer the two documented environment variables.

Docker Desktop can expose different numeric ownership views to different
containers. UID/GID configuration still determines the client process identity,
but host ownership follows Docker Desktop filesystem semantics.

## Connect with dedicated credentials

Use a dedicated key and a `known_hosts` file containing the independently verified
server host key. Never copy a private key into an image. The example mounts only
these credential files read-only, without an entire SSH configuration or Docker
socket. Replace the hostname and port with values reachable from the container;
`127.0.0.1` inside it refers to the client container itself.

From the local transfer directory, assuming these two credential files exist:

```sh
transfer_client() {
    docker run --rm -it \
        --env "CLIENT_UID=$(id -u)" --env "CLIENT_GID=$(id -g)" \
        --mount "type=bind,src=$PWD,dst=/work" \
        --mount "type=bind,src=$HOME/.ssh/transfer_key,dst=/ssh/key,readonly" \
        --mount "type=bind,src=$HOME/.ssh/transfer_known_hosts,dst=/ssh/known_hosts,readonly" \
        "${SSH_TRANSFERD_CLIENT_IMAGE:-ssh-transferd-openssh-client:local}" "$@"
}

transfer_client scp -P 2222 \
    -i /ssh/key -o UserKnownHostsFile=/ssh/known_hosts \
    -o StrictHostKeyChecking=yes \
    ./file.zip alice@server.example.com:/data/

transfer_client sftp -P 2222 \
    -i /ssh/key -o UserKnownHostsFile=/ssh/known_hosts \
    -o StrictHostKeyChecking=yes alice@server.example.com

transfer_client rsync -rtv --partial-dir=.rsync-partial \
    -e 'ssh -p 2222 -i /ssh/key -o UserKnownHostsFile=/ssh/known_hosts -o StrictHostKeyChecking=yes' \
    ./local/ alice@server.example.com::data/
```

For downloads, reverse source/destination using the same options. Automation should
omit TTY allocation (`-t`) and choose noninteractive authentication. Host-key
checking must remain enabled. The client does not change server account rules,
RO mounts or supported protocols.

## GHCR publication

Package name: **`ghcr.io/ssh-transferd/openssh-client`**. Source stays in this GitHub
repository; GHCR stores a separate package associated with it using the OCI source
label. Without the `ghcr.io/` prefix, `ssh-transferd/openssh-client` would normally
refer to Docker Hub instead.

The **Manual client release** workflow publishes an explicitly approved existing
SemVer Git tag containing the client files. A push or tag alone does not publish
it. Version `0.3.0` has been published; the inspected image digests and review
results are recorded in the [release evidence](release.md#v1-readiness-review--2026-12-16).
Select a published version or immutable digest before setting
`SSH_TRANSFERD_CLIENT_IMAGE` in the example above. For a complete example using
published server and client images, see the [quick sheet](../QUICKSHEET.md).

The workflow checks defaults and live interoperability on native AMD64/ARM64,
builds one multiarchitecture index with SBOM/provenance, and applies the existing
exact-tag and alias policy to this package. It shares the registry-write lock with
the server publisher. The registry helpers allow only the two project packages.
Published-client checks pull the exact resulting digest, test that user image and
build the acceptance derivative from that digest for server smoke checks.

Authentication uses repository `GITHUB_TOKEN` with package-write permission only
in the publication job. No personal token is needed. A new package may initially
be private; the maintainer must verify its intended visibility and repository
association. This code does not change GitHub settings automatically.
See [GitHub registry documentation](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry).

Review notices and corresponding-source obligations before approving publication.
The project MIT license does not relicense bundled rsync, BusyBox or other
components. Recorded package metadata and SBOM are useful evidence, not a
substitute for compliant source distribution. See [NOTICE](../NOTICE.md) and
[release policy](release.md).

## Shared test runtime

The acceptance image derives from this same transfer image and adds its test
dependencies: Perl, OpenSSL, Docker CLI/Buildx and diagnostic tools. It also upgrades
APKs and records its actual inventory in `/opt/acceptance-client/packages.json`.
The server image never copies either client image or their tooling.

Ordinary launchers build the public base locally under an isolated temporary tag,
record its image ID and build the acceptance derivative without Docker build cache.
The launcher removes its temporary tag and executes the derivative by ID. CI builds
unmerged source locally; it does not depend on a public release existing.

For an already published client, set `ACCEPTANCE_TRANSFER_IMAGE` to its full
`ghcr.io/ssh-transferd/openssh-client@sha256:...` reference. The launcher rejects
moving tags in this override, pulls the selected digest and records its image ID.
Normal acceptance still targets a separately selected server image. The selected published base remains immutable, while the test derivative can
upgrade inherited APKs to currently available revisions. Compare the recorded
inventories when diagnosing differences. The user client does not require a
Docker socket or Perl. Docker socket access is required only by test tooling.

The macOS routing shim and rsync diagnostic-signal workaround remain test behavior.
They are not injected into ordinary user-client commands. The native architecture
matrix, host-key checks, temporary fixture cleanup and strict refusal assertions
remain in force.

## Checks

```sh
sh tests/client-image.sh
TEST_IMAGE=ssh-transferd:local tests/acceptance/client.sh sh tests/client-transfer.sh
tests/acceptance/client.sh prove tests/acceptance/t
tests/acceptance/run.sh --local-image ssh-transferd:local --suite smoke
```

Build the referenced local server before running interoperability or smoke checks.
`tests/client-transfer.sh` exercises the actual user image as a non-root UID, not
just the acceptance derivative. It verifies SCP/SFTP/rsync byte interoperability,
shared keys, output ownership and a RO refusal with unchanged server content.
No personal credentials are used.
