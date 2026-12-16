# Acceptance tests with a locked client

Run the same dedicated Linux test-client image on macOS and Linux, including the
native AMD64 and ARM64 GitHub runners. Docker is the only host test dependency;
host Perl, rsync, OpenSSH and Ubuntu packages are not used by this launcher.
The Alpine server image and its runtime are unchanged.

## Run locally

From the repository root with Docker running:

```sh
docker build -t ssh-transferd:local .
tests/acceptance/run.sh --local-image ssh-transferd:local --suite smoke
tests/acceptance/run.sh --local-image ssh-transferd:local --filter '^RO-05-concurrent$'
tests/acceptance/run.sh --tag 0.1.3 --suite smoke
tests/acceptance/run.sh --local-image ssh-transferd:local --suite full --max-size-mib 256
```

The launcher builds the test client using Docker's cache, then starts it by its
exact local image ID. It uses the host Docker daemon, not Docker-in-Docker.
The server target is still inspected and pinned separately by the harness.
`--local-image` never pulls that target; `--image`, `--tag`, or a positional tag
retain the explicit registry pull. `--previous-image` optionally pulls the old
published image for migration. Client build dependencies can require network access.

For interrupted-transfer tests and diagnostic archives:

```sh
tests/acceptance/run.sh --local-image ssh-transferd:local --filter '^DATA-11'
tests/acceptance/run.sh --local-image ssh-transferd:local --previous-image ghcr.io/ssh-transferd/ssh-transferd:0.1.3 --suite full --archive-log
```

Use `--suite normal|security|stress|full|smoke`, `--filter REGEX`, `--failed-from
/path/to/results.json`, `--preflight-only`, `--list-tests`, `--storage volume|bind`,
`--debug` or `--archive-log` as needed. The catalog retains 309 potential entries,
306 standard full entries including cleanup in registry mode, and excludes the
registry-index-only IMG-02 by default for local targets. Optional scenarios still
require their prerequisites. Both MOUNT scenarios already exercise volume and bind.

The native standalone Perl interface remains available for intentional compatibility
checks, for example `perl tests/acceptance/ssh-transferd-acceptance.pl --list-tests`.
It uses host tools and is not the reproducible CI path. `--client docker` delegates
to the new repository launcher; the old embedded Debian client build is removed.

## Versions and reproducibility

The [user-facing Docker client](../../docs/client-container.md) is now the shared
base for the acceptance image. The launcher builds it locally before the test
derivative and records both image IDs. The derivative verifies every inherited
package/version as well as its own complete 62-package lock.

The public client pins Alpine by multiarchitecture digest and its complete runtime
inventory in `clients/openssh-client/packages.lock`. The acceptance Dockerfile pins
the additional Docker CLI image by digest. `client/packages.lock` pins every
installed APK, including transitive
libraries and the base packages. Current client tools are rsync 3.5.2, OpenSSH
10.3p1, Perl 5.42.3, OpenSSL 3.5.10 and Docker CLI 27.5.1 / Buildx 0.20.1.
A build verifies the complete installed package inventory against the lock.

Package changes require a deliberate lock update, review and tests on both
architectures. If an old APK is removed from Alpine's repositories, a fresh build
fails instead of silently choosing a newer tool. Keep the built image by digest
for long-term reuse; the public client has a separate manual publication workflow.
The test derivative is built locally and is not published. A lock
plus pinned base does not guarantee byte-for-byte identical build timestamps or
continued upstream availability of old packages.

Docker, the host kernel, CPU architecture and scheduling still belong to the host;
containerization fixes the client userland, not those external factors. Linux uses
host networking. macOS uses the identical client image with an SSH routing shim
through `host.docker.internal`; server host-key verification is preserved, including
for SFTP/SCP. The server remains bound to loopback. Native Linux parity is validated
by CI rather than claimed from macOS-only results.

## Outputs and safety

Each invocation gets its own private `.acceptance-runs/client-XXXXXXXX/` directory.
Set `ACCEPTANCE_OUTPUT_DIR` to change the parent. Its contents include
`client-image.id`, `client-versions.txt`, reports and the harness's logs. The
launcher makes only that newly created directory owned by the invoking host user
when finished; it never changes customer data ownership. Reports retain the exact
client image ID and target image ID. Archives are generated inside this output
area, not in the read-only checkout.

The checkout is mounted read-only. The output parent is mounted at the same
absolute path so the Docker daemon sees generated bind fixtures. The launcher
requires a local Unix Docker socket and refuses remote daemon endpoints. Paths
containing commas are not supported. An external `--failed-from` file must be
inside the checkout or the mounted output parent to be visible to the client.

Access to the Docker socket grants powerful host access. Use trusted code only.
Test keys and passwords are temporary; do not share retained fixture directories.
Ordinary CI uploads selected reports and refusal diagnostics for seven days.
`debug` opts into verbose SSH logs and the diagnostic archive; inspect before
sharing. There is no strace mode, tracing wrapper, retry or extra test delay.

Rsync uses a disposable SSH wrapper that ignores SIGUSR1 so rsync error cleanup
cannot discard a remote refusal message before SSH forwards it. The wrapper
executes the normal SSH client (including macOS routing); TERM and timeout
cancellation remain active. SFTP, SCP and direct SSH use the normal client.
Refusal text, exit status and read-only storage assertions remain mandatory.

## Run other checks in the same environment

```sh
tests/acceptance/client.sh prove tests/acceptance/t
tests/acceptance/client.sh sh tests/unit.sh
TEST_IMAGE=ssh-transferd:local tests/acceptance/client.sh sh tests/integration.sh
```

CI and release acceptance use these launchers for all test clients. GitHub's manual
workflow retains image, storage, filter and ordinary debug inputs. The previous
strace inputs, installation and artifacts are removed.

See [V12 reference](V12-REFERENCE.md) for the original scenario criteria and
historical native-client commands. Its old embedded Debian launcher description is
historical, superseded by this guide. See [integration results](INTEGRATION-RESULTS.md)
for recorded validations and their limits.
