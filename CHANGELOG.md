# Changelog

## 1.0.5 — 2026-12-17

- Add a Monday 06:17 UTC dependency watch (also manual) for Alpine, OpenSSH, rsync,
  BusyBox and OpenSSL, with upstream/current-Alpine metadata for AMD64 and ARM64,
  job summaries and 90-day report artifacts; no automatic changes or publication.

## 1.0.4 — 2026-12-16

- Accept mixed-case OpenSSH `sshd -T` directive names in agent/X11 forwarding
  prechecks, preserving real forwarding-request and refusal validation.

## 1.0.3 — 2026-12-16

- Initialize an isolated Docker registry configuration in all eight CI/release
  jobs before any public pull or explicit GHCR login; extend the manual-only fix
  to CI and publication checks without changing developer Docker configuration.

## 1.0.2 — 2026-12-16

- Move server and public client bases to Alpine 3.25.0 at the maintainer-selected
  multiarchitecture digest; acceptance inherits the updated client and keeps
  installing current APK security updates at build time. Document that APK updates
  can advance the installed Alpine patch version beyond the pinned starting image.

- Isolate Docker configuration for manual full acceptance public-image builds,
  preventing inherited Docker Hub credentials/helpers from breaking public pulls;
  preserve separate GHCR authentication and cleanup after test failures.

## 1.0.1 — 2026-12-16

- Remove APK version locks from the public and acceptance clients; upgrade inherited
  packages and install current stable-Alpine dependencies on each fresh build.
- Bypass Docker build cache in client launchers and CI/release builds, while
  retaining actual package inventories, tool versions and exact image identifiers.

## 1.0.0 — 2026-12-16

- Establish the first stable release with the existing SFTP, modern SCP and rsync
  daemon-over-SSH behavior; classic rsync and legacy SCP remain unsupported.

- Record complete source mappings for both published 0.3.0 images on AMD64/ARM64,
  with 22 recipe origins, 173 verified source files and native workflow evidence.

- Define the latest stable 1.x support policy for both images and document
  dispositions of the supplied security review, password cost and transfer modes.

- Document GitHub Issues for ordinary support and GitHub private vulnerability
  reporting for suspected security issues; activation and notification delivery
  were tested and confirmed by the maintainer.

- Record published-image verification, the local pre-v1 security review and
  remaining stable-release evidence and corresponding-source requirements.

- Add a quick sheet for starting the published server and client, verifying the
  host key and transferring files with modern SCP, SFTP and rsync over SSH.

## 0.3.0 — 2026-12-16 (development)

- Add a minimal Alpine OpenSSH/SFTP/SCP and rsync client image, with configurable
  non-root UID/GID and version-locked packages shared with the acceptance image.
- Add a separate manual GHCR client publication workflow using the existing exact
  tag, alias, provenance and native architecture checks. Ordinary CI builds and
  tests local images without publishing them.

## 0.2.8 — 2026-12-16 (development)

- Preserve rsync refusal diagnostics in acceptance tests by ignoring SIGUSR1 only
  in rsync's SSH subprocess, which otherwise may exit before forwarding remote
  stderr. Keep concurrent writes, strict refusal assertions and cancellation.
- Reproduce the missing-diagnostic failure locally with locked rsync 3.5.2 and
  OpenSSH 10.3p1 in both bind and volume modes; the integrated fix passed 100
  repetitions in each mode. Server configuration and security are unchanged.

## 0.2.7 — 2026-12-16 (development)

- Replace advanced strace debugging with a dedicated, version-locked Alpine test client used locally and in CI, including modern rsync/OpenSSH and recorded image/tool versions.
- Remove syscall tracing inputs, wrappers and tests; preserve ordinary SSH diagnostics and strict acceptance assertions.

## 0.2.6 — 2026-12-15 (development)

- Add opt-in native GitHub syscall tracing for RO-05-concurrent, with lightweight
  rsync process/signal tracing or full rsync/SSH tracing and separate diagnostic
  artifacts. Keep normal acceptance unchanged and exclude private-key reads.

## 0.2.5 — 2026-12-15 (development)

- Add optional test filtering and opt-in SSH debug archives to the manual
  acceptance workflow for targeted comparison of intermittent failures.

## 0.2.4 — 2026-12-15 (development)

- Capture targeted RO/MOUNT refusal diagnostics (command, exit code and output
  at assertion time versus cleanup) and server failure logs in CI artifacts.
  Preserve failures and pacing while investigating intermittent rsync refusals;
  exclude stdin, keys, credentials and unrelated diagnostics from uploads.

## 0.2.3 — 2026-12-15 (development)

- Restore scalar argument context in acceptance assertions: a successful numeric
  regex capturing zero must pass while an interrupted upload has not written data
  yet. This fixes DATA-06 and DATA-11 upload/batch size probes without changing
  transfer assertions, retry policies or the server. Add regression tests for zero,
  nonzero and malformed size output.

## 0.2.2 — 2026-12-15 (development)

- Upgrade report uploads to actions/upload-artifact v7 (Node.js 24) in CI,
  acceptance and release workflows to remove Node.js 20 deprecation warnings.

## 0.2.1 — 2026-12-15 (development)

- Keep Perl formatting local and remove the version-dependent perltidy comparison
  from CI; retain Perl syntax checks and automated tests.
- Split the SFTP probe's loop, assertion and eval return onto separate lines so
  perltidy 20230309 (Ubuntu 24.04 CI) and 20260826 produce identical formatting.
  The probe's behavior and formatting configuration are unchanged.

## 0.2.0 — 2026-12-15 (development)

- Integrate the V12 acceptance harness with explicit local-image selection, image-ID pinning and regression checks for the original catalog.
- Add native CI acceptance smoke, manual full acceptance and pre/post-publication release checks.
- Add SemVer-aware GHCR exact tags and non-regressing aliases, serialized publication, fail-closed registry reads and index/attestation checks.
- Import Perl tooling conventions v1.8.0 while retaining all server-specific instructions and the Perl-free Alpine runtime.

## 0.1.3 — 2026-12-15 (development)

- Space expected authentication failures in the integration test so OpenSSH's
  default per-source penalties expire between cases. Faster rsync sessions
  after the reverse DNS fix exposed accumulated penalties that blocked later
  valid logins. Server configuration and `PerSourcePenalties` remain unchanged.

## 0.1.2 — 2026-12-15 (development)

- Disable rsync reverse DNS lookup globally to remove the fixed per-session delay.
  Maintainer-provided PERF-03 measurements on GHCR image 0.1.1: original
  configuration 5.581 s; reverse lookup disabled 0.548 s; forward lookup
  disabled 5.581 s; both disabled 0.543 s; original configuration restored
  5.562 s. Only `reverse lookup = no` is added; forward lookup is unchanged.
  The repository defines no hostname-based `hosts allow` or `hosts deny` rules.
  Add regression coverage for the global directive in both RO and RW configurations.

## 0.1.1 — 2026-12-14 (development)

- Use native APK minimum-version constraints instead of parsing package descriptions.
- Provide `/dev/null` and root account entries in the build-time chroot.
- Wait for received upload data and saved partial files in interruption tests, and refresh the Docker host port after restart.
- Validate Docker builds and full integration tests locally on ARM64 and emulated AMD64; Trivy reports no HIGH or CRITICAL vulnerabilities on either image.

## 0.1.0 — 2026-12-13 (development)

Independent Alpine-only project, replacing the experimental rsync-ssh-gateway prototype. All users support SFTP, modern SCP and rsync daemon over SSH. Two data access modes: ro/rw. Four native SSH authentication configurations. Per-account public-key folders, no duplicate checks or deduplication. Persistent Ed25519 host identity, explicit data volumes, per-user chroot and tests. Docker and OpenSSH integration not yet validated in the generation environment.
