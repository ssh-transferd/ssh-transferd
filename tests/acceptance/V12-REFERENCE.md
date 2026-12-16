# ssh-transferd — Acceptance tests v12

> Historical V12 reference. For the current Alpine Docker client and commands,
> use [the acceptance guide](README.md). Embedded Debian launcher descriptions
> below document the original version and are not the current CI implementation.

## Purpose and status

This standalone Perl 5 harness tests the **published GHCR artifact**, not a locally rebuilt server image. It uses only core Perl modules, Docker, OpenSSH 9+, rsync 3.x and OpenSSL with `passwd -6` in the test client environment. V12 can automatically provide that client environment on a Linux host with older or missing OpenSSH. It preserves the original 0.1.1 user/configuration/transport checks while adding pacing, dedicated penalty verification, targeted reruns, a corrected upgrade scenario and additional forwarding/link tests.

V3 extends V2 with multi-file transfer matrices, interrupted uploads/downloads and timestamped rsync diagnostics. V3 and its generated tracing wrapper passed syntax checks, suite selection checks, and a real local rsync tracing smoke test. The V2 harness previously passed offline report/classifier checks. Docker is not available in the authoring environment: the new live scenarios, including the exact pacing values, still require execution on the user's Mac or Linux host. No change was made to the image or the repository. Do not treat the documentation as a completed release certification.

V4 adds optional diagnostic archive export; the functional test catalog and test criteria are unchanged from V3. The 2026-12-15 V3 run reported 284 PASS, 8 FAIL and 11 SKIP (no BLOCKED). The eight RO hardlink / SSH restriction failures are not corrected by V4.

## V12: integrated client launcher and timing

V12 keeps the exact V11 test catalog and acceptance criteria (306 entries for `full`, including cleanup; 309 with `--big-file`). It introduces two independent conveniences: a built-in monotonic clock and an integrated Linux Docker client. No old-client protocol compatibility, rollback, migration resume, report consolidation or product modifications are introduced.

### Run directly on macOS or Linux

Copy only the Perl script and optionally this Markdown guide to a dedicated test directory on the Linux host. The same command works on the Mac and on Rocky Linux 8.10; no `acceptance()` function or external `time` is needed.

```sh
cd ~/tests-ssh-transferd
perl ssh-transferd-acceptance.pl --tag 0.1.3 --preflight-only
perl ssh-transferd-acceptance.pl --tag 0.1.3 \
  --filter '^MOUNT-' --archive-log --keep-on-failure
perl ssh-transferd-acceptance.pl --tag 0.1.3 \
  --previous-image ghcr.io/ssh-transferd/ssh-transferd:0.1.1 \
  --platform linux/amd64 --storage bind --suite full \
  --max-size-mib 256 --timeout 300 --archive-log --keep-on-failure
```

On an ARM64 machine, omit `--platform` or specify `linux/arm64`. For a volume-backed full recipe substitute `--storage volume`. Both dedicated MOUNT scenarios still execute in either full recipe. The `--platform` option targets the **server artifact**; the launcher client container uses the host's native architecture.

| Client mode               | Behaviour                                                                                                                                                |
| ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--client auto` (default) | On Linux, selects the Debian 12 Docker client if `ssh -V` fails or reports OpenSSH older than 9. Otherwise uses native clients. On macOS, always native. |
| `--client native`         | Bypasses the launcher. Requires OpenSSH 9+, rsync 3.x and appropriate OpenSSL locally.                                                                   |
| `--client docker`         | Forces the Linux Docker client regardless of installed OpenSSH. Not supported on macOS (host networking assumptions).                                    |

`--help` and `--list-tests` remain offline. Linux hosts using the container launcher need Perl with core modules and a working local Docker CLI/daemon, but no recent host OpenSSH, rsync or OpenSSL. The preflight inside the client still validates the actual tools. The launcher reuses the existing local image `ssh-transferd-acceptance:debian12` when present. If absent, it builds the image with an embedded Dockerfile using `debian:bookworm-slim` and `docker:26.1.3-cli`; the build context contains only the generated Dockerfile. Building requires network access to the base images and Debian packages. The image is cached locally; there is no automatic rebuild of an existing client image. A failed build stops the launcher before creating test fixtures. The published server image is still pulled every test run.

The launcher uses `exec docker run --rm --network host`, preserves the test arguments and returns Docker's status (normally the harness exit status). The host socket `/var/run/docker.sock` is mounted into the client and the working directory is mounted at the same absolute path; the Perl script is additionally mounted read-only. The launcher is intentionally limited to the local rootful Unix socket context (remote/rootless Docker contexts are not supported). Socket access grants high privileges on the host. Run trusted code only, in a dedicated directory. No `--privileged`, system package update, daemon restart, automatic SELinux change or global prune is performed. As in the previous wrapper, Docker Desktop metadata calibration is available only in the native macOS client.

By default, the containerized launcher creates `runs/` under the launch directory (mode 0700 on creation). An explicit `--output-dir` must already exist and resolve inside that directory; `--failed-from` must also resolve inside the working directory. Custom `--openssl`/`--rsync` overrides require native mode. Archives are created in the original working directory; run reports remain accessible under the selected output directory. With native clients, the earlier temporary-directory behaviour remains unchanged. The Docker client uses the existing socket and runs as the image's root user, so newly created files may be owned by root on the host.

### Timing without shell `time`

The new summary and cleanup durations are measured with `CLOCK_MONOTONIC` (no clock adjustments). At the end of a run, including failed preflight runs that reach report generation, the script prints three lines. Example only:

```text
Total elapsed time: 00:39:55.74 (2395.74 seconds; through cleanup)
Pacing wait time:   00:11:42.05 (702.05 seconds; included above)
Harness wall time:  00:39:56.10 (2396.10 seconds; including reports/archive)
```

- `Total elapsed time` covers startup, tests and actual cleanup, before report writing. It matches `metadata.elapsed_seconds` in JSON, the Markdown header, and the JUnit testsuite `time` attribute. CLEANUP now records its own real duration, instead of an unconditional zero.
- `Pacing wait time` is the accumulated harness pacing wait (`metadata.pacing_wait_seconds`), already included in the elapsed time. It is not necessarily a separate critical-path duration for every parallel test.
- `Harness wall time` also includes report generation and archive creation, if requested. This final terminal-only figure cannot be written into an already-created archive without changing its scope.
- Docker launcher mode additionally prints `Client setup elapsed` before launching the client container, including any initial image build. The three harness times measure execution inside the client and exclude that outer setup and container startup/removal. JSON includes `metadata.client_mode` and `metadata.client_image` (null in native mode). Launcher errors before starting the harness have no acceptance report.

V12 passed Perl syntax checks, 20 identical suite-selection comparisons against V11, nine simulated launcher paths (including missing image build, exit-code propagation, auto/native modes, offline listing and path/context refusal), and a native failure-path report/archive verification. A live Docker launch or image build was not possible in the authoring environment and still needs verification on the target Linux host. No product code or existing image was changed.

## V11: calibrated ownership on Docker Desktop for macOS

The V10 live run on macOS ARM64 passed `MOUNT-01-volume` but failed `MOUNT-01-bind` at the first uploaded ownership check. A separate account-created `mktemp` witness reproduced the exact discrepancy: root saw `0:0:600`, while UID 10001 saw `10001:10001:600`. This proves that the observation is not specific to SFTP; it does not certify every aspect of bind-mount security or persistence.

V11 uses a disposable account-created witness on the actual mounted RW directory. It compares `stat` as the account, as root inside the server and as root in the independent storage helper. A root-view exception is enabled only on a Darwin test host with Docker reporting `Docker Desktop`, for bind storage, and only for each observer that reproduces the exact `0:0:600` discrepancy while the account sees the expected UID/GID and mode. For uploads, the account must see the configured owner, all observers must agree on mode, and any root-view mismatch must be the calibrated `0:0` case. Named volumes, Linux native and pre-existing explicitly chowned private files remain strict. Unexpected owner, mode or account-view discrepancies fail. `mounts.json` records actual views, calibration and per-upload decisions even when the ownership assertion fails. All SHA-256, RO, isolation, external visibility and persistence checks are unchanged. No change to ssh-transferd or its image is required.

V11 retains the V10 test IDs and counts. Live MOUNT and smoke/bind runs passed on macOS ARM64. Subsequent full V11 campaigns reported 306 PASS on Linux AMD64 with both storage modes; the macOS ARM64 full bind campaign reported 305 PASS and one ISO-06 timeout. V12 does not change the ISO-06 scenario or claim to fix this timeout.

## V10: named volumes and bind mounts

V10 keeps every V9 functional scenario, and adds two executable storage scenarios using the same acceptance criteria: `MOUNT-01-volume` and `MOUNT-01-bind`. Both run by default in `normal`, `smoke` and `full`; use a filter to run them alone. `security` and `stress` retain their existing catalog. No rollback, resume across migration, report consolidation, older OpenSSH support, manual GUI tests or release-security audit has been added. LIFE-03 remains the existing optional upgrade test.

### Two independent choices

- `--storage volume` (default): the regular test server, auxiliary servers and persistent test fixtures use named Docker volumes, as in V9.
- `--storage bind`: the same regular test catalog uses private bind-mounted directories for both account data and `/hostkeys`, including isolated upgrade fixtures if requested. `/config` and `/run/secrets` are always read-only bind mounts as before (except deliberate negative configuration tests). OPS-01 retains its special bounded 16 MiB tmpfs for the account being filled.
- Regardless of `--storage`, the two `MOUNT-01-*` scenarios each use their own independent storage backend. They are not duplicate passes of the entire catalog and do not depend on the main server being started. `FIX-01` generates the shared synthetic credentials and fixtures. Each MOUNT scenario uses two accounts, one RW and one RO, a separate host identity and a separate loopback port.

### Test procedure for each backend

1. Create dedicated data storage for both users and independent host-key storage. For binds, the harness writes a unique witness directly into the local data directory before assigning it to the synthetic UID. For named volumes, a disposable independent helper container writes the witness. Start the pinned image and verify `docker inspect` reports the expected source, destination, type and RW/RO flags for all three mounts.
2. For each of SFTP, modern SCP and rsync over SSH, download the external witness and the RO reference file; upload a distinct 16 KiB file and download it again. Require exact SHA-256, including an independent read of the storage through a read-only helper container. Require the uploaded UID/GID to match the configured account in the account view and both root views, except for the narrowly calibrated V11 macOS bind exception above. Where host permissions permit, read the bind-mounted file directly and compare its SHA-256 too.
3. For each protocol, reject creation and overwrite in the RO account; require no new file and unchanged reference bytes. Reject a read of the other account's unique uploaded filename and require zero downloaded bytes. Reject SFTP deletion; check the original private file's configured owner and mode 0600 for both accounts.
4. While the server runs, update the witness from outside the server (direct host write for bind if permitted; otherwise a separate helper; helper for volume). Read the exact updated contents through all three protocols without restarting the server.
5. Remove the test server, recreate it from the same pinned image with exactly the same data and host-key storage, verify a different container ID and the same trusted host public key, and recheck all three uploaded files, the witness and RO data. This tests same-image persistence, not rollback or recovery of an interrupted transfer across upgrade.

The `mounts.json` diagnostic report records storage type, mount mapping, phases completed, per-protocol SHA-256 and ownership, direct host read/write availability and container recreation. It is included in `--archive-log`. A false `direct_host_read` or live `direct_host_write` is not a failure if the filesystem correctly denies direct access to the harness user's UID: the independent storage helper must still verify the bytes, and initial direct host seeding is mandatory for bind. No production paths, `/var/lib/docker/volumes` paths, global prune, or permission relaxation on existing directories are used.

### Run the storage scenarios first

```sh
perl -c ssh-transferd-acceptance.pl
perl ssh-transferd-acceptance.pl --filter '^MOUNT-' --list-tests
perl ssh-transferd-acceptance.pl --tag 0.1.3 \
  --filter '^MOUNT-' --archive-log --keep-on-failure
```

This selects five scenarios plus CLEANUP (six entries). Test just `MOUNT-01-bind` or `MOUNT-01-volume` using the exact ID filter. For the whole suite in bind mode:

```sh
mkdir -p "$PWD/runs"
chmod 700 "$PWD/runs"
perl ssh-transferd-acceptance.pl --tag 0.1.3 \
  --storage bind --suite full --pace normal --max-size-mib 256 \
  --previous-image ghcr.io/ssh-transferd/ssh-transferd:0.1.1 \
  --timeout 300 --output-dir "$PWD/runs" --archive-log --keep-on-failure
```

Run the same command with `--storage volume` to reproduce the existing storage mode. For a shorter complete-backend check, use `--suite smoke --storage bind` (20 entries including cleanup). Both targeted storage tests run in either full recipe; no report merger is required. `metadata.storage` and the Markdown header identify the main storage mode.

### Host and cleanup requirements

- The Docker daemon must see the same absolute run-directory path as the harness. A unique sentinel in each new bind source is read through an explicit read-only Docker bind before any account data or host-key initialization. An inaccessible or mismatched source fails rather than falling back to a named volume or creating a missing source on the daemon. Generated storage uses explicit `--mount` for binds; paths containing colon, comma or newline are rejected. Docker Desktop VM path prefixes are accepted when inspecting the same source.
- On macOS, choose a directory shared with Docker Desktop, e.g. a private `runs` under the user's test directory. On Linux, SELinux policy, rootless Docker/user namespace mapping or filesystem permissions can affect whether UID/GID and mode semantics work. No automatic SELinux relabel, privilege escalation or ownership change outside generated fixture directories is performed. A failed mapping/permission criterion is a real test failure; only the V11 calibrated root-view metadata discrepancy is treated as diagnostic. Do not use a production path or disable security policy to obtain PASS.
- The V12 integrated Linux launcher mounts the test directory at exactly the same absolute path on both sides, uses host networking for loopback SSH and mounts the host Docker socket. No separate shell function is needed. Docker socket access is equivalent to high privileges on the host; use trusted harness code only.
- On normal cleanup, the harness removes its own server containers and named volumes, then uses a disposable helper to empty each registered bind source (which may be owned by a synthetic UID). It removes the empty local directories, preserving reports. If a Docker cleanup fails, bind data is retained rather than deleting storage still in use. `--keep-on-failure` retains generated sources including disposable host keys and test data; the diagnostic archive excludes the entire `storage/` tree. Never publish the full run directory.

### V9 history and scope

V9 removed four unconditional placeholder SKIPs (`IMG-03`, `COMP-01`, `COMP-02`, `COMP-03`) and preserved the full unique run identifier including underscores. IMG-02 remains a real registry manifest check. Run the same suite independently on native AMD64 and ARM64; SBOM, signatures, provenance and vulnerability policy remain the repository/release pipeline's responsibility. OpenSSH 9+ remains a prerequisite. V8 was validated on ARM64 and AMD64; the 304 PASS/4 SKIP AMD64 campaign is not evidence that the new V10 storage tests pass. V10 was checked offline; live Docker validation of its storage modes remains outstanding.

## V8: percentage-based interruption and complete resume

V8 is a targeted revision of V7: the default interruption threshold is now 10% of the large file, followed by a single unthrottled resume through completion. It applies to DATA-06 and all eight rsync/SFTP DATA-11 cases. The file remains 8 MiB by default. `--resume-at-percent` accepts integer thresholds 1..90. The minimum target is rounded up to whole bytes: for 8 MiB at 10%, 838,861 bytes. The actual retained size can exceed this target due to polling, buffering and shutdown; exact equality is not required. An incomplete retained file at or above the target and an identical prefix are mandatory. The initial transfer rate is at least 512 KiB/s and increases for large targets according to the command timeout; the observation deadline is tied to that timeout instead of a fixed 30-second ceiling. Only the initial transfer is throttled. The final tree and SHA-256 must match; rsync must account for all resumed payload bytes and reuse the retained prefix within a 64 KiB block tolerance. `resume.json` records target, observed and retained bytes, retained percent, remaining bytes and initial throttle; DATA-06 also now records metrics. SCP remains a separate interruption/full retry, not a resume, and retains its previous early-cut threshold. No new test IDs, suites or product settings are added.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.3 --filter '^DATA-(06$|11)' --archive-log --keep-on-failure
# Optional later interruption:
perl ssh-transferd-acceptance.pl --tag 0.1.3 --filter '^DATA-11-(rsync|sftp)' --resume-at-percent 50 --archive-log
```

V8 was subsequently validated in live Docker runs on macOS ARM64 (resume at 10% and 90%) and Linux AMD64 (full suite with Debian 12 clients). The comparison/migration extensions previously discussed are not part of V8, V9 or V10.

## V7: OPS-01 destination integrity after ENOSPC

On 2026-12-15, the V6 `PERF-03` run against GHCR 0.1.1 completed with five PASS entries. Median times (three samples each): baseline 5.581 s, reverse-off 0.548 s, forward-off 5.581 s, both-off 0.543 s, restored 5.562 s. This supports disabling reverse lookup globally in the product's generated `rsyncd.conf`, before `[data]`. No product or repository changes are made by this harness. PERF-03 remains a diagnostic (not a latency gate); on a corrected image the baseline should already be fast, and disabling reverse lookup again should have little effect.

The targeted V6 agent rerun also passed: the client actually issued `agent-req`. The previously failing eight V3 scenarios have now passed in targeted reruns; this does not replace a single complete run of a new release.

V6 OPS-01 confirmed a full 16 MiB tmpfs, successful authentication and nonzero exits with write errors for SFTP and SCP. SFTP left a zero-byte destination; SCP left a destination with logical length 131,072 bytes. No allocation or digest measurements of the SCP residue were recorded, so its possible sparse-file nature is not yet proven. The test stopped before rsync and recovery.

V7 keeps the same isolated tmpfs and finite fill, and changes only the OPS-01 destination checks:

- Before new uploads require zero available blocks; before overwrites require less free space than the payload. Verify mount type and exact capacity throughout.
- Require successful authentication and an actual nonzero, storage-related refusal. For SFTP/SCP generic `Failure` must be associated with a remote write error. Network, authentication and timeout failures still do not qualify.
- Record logical size, 512-byte block count, allocated bytes, full readback SHA-256 through SFTP, and whether bytes match the source. Never download an unexpected oversized destination. Record `full-size-sparse-invalid` or `full-size-invalid` if the length matches but the digest does not. A failed transfer leaving an exact copy is an ambiguous client outcome and remains FAIL. Record `absent`, `truncated`, `partial-new-content`, `original-preserved` or `changed-other-content` for other results.
- Retain the rsync default-overwrite original-file requirement, unrelated-file integrity, separate-account isolation, and retry/readback after freeing capacity. A full-size but invalid residue is not a successful upload. The scenario passes only when recovery and the other original assertions succeed.

V7 passed `perl -c`, OPS-01 selection, and 12 offline assertions exercising the exact revised classification closure with simulated client/Docker responses and real local sparse, partial, complete and oversized files. It has not been run with Docker in the authoring environment. The full live scenario remains to be validated.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^OPS-01$' --archive-log --keep-on-failure
```

## V6: bounded capacity and DNS A/B diagnostic

The V5 targeted rerun passed the five RO hardlink cases, SSH-01 and SSH-02-x11. SSH-02-agent still failed because the OpenSSH 10.5 client used `agent-req` rather than `auth-agent-req@openssh.com`. V6 requires a real debug channel request matching either name (not just a message of intent), the effective disabled forwarding policy, and a complete SFTP VERSION exchange. This remains a configuration + request test, not an independent forwarded-channel access test.

The V5 PERF-02 results on image 0.1.1 show about 5.55–5.62 s for each small rsync session, almost regardless of whether 1, 10 or 100 files were transferred. Ten individual upload sessions took 55.674 s versus 5.596 s for one 10-file upload. Keepalive interval changes did not explain this. V6 tests the DNS hypothesis without changing the published artifact.

### OPS-01 — capacity exhaustion, not I/O saturation

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^OPS-01$' --archive-log --keep-on-failure
```

- Runs the pinned, unmodified published image in a separate disposable server with two fresh test accounts and independent data storage. Account A gets a 16 MiB Docker tmpfs with its own UID/GID; account B gets an independent named volume. The main test server is not required. No privileged container, host filesystem fill, loop device, IOPS target, concurrent fill or global Docker prune.
- Before any fill, inspect `/proc/self/mountinfo` and `df -Pk` inside the auxiliary container to prove the exact mount is tmpfs and capacity is exactly 16,384 KiB. Unexpected mount or size fails the test, not a fallback to disk. A single `dd` under the test UID writes only the remaining space, with an absolute 16 MiB bound. Require zero available blocks. This is a finite sequential allocation; tmpfs uses VM memory and can be swapped, so it is not a guarantee of zero physical I/O. It is not a throughput or IOPS benchmark.
- Seed protected content and 4 KiB overwrite targets. Attempt new uploads of a 128 KiB fixture over SFTP, SCP and rsync. Require successful SSH authentication, nonzero exit with a storage-related failure (SFTP/SCP may report generic SFTP `Failure` associated with a remote write error under proven capacity exhaustion), absent or content-invalid destination regardless of logical size, and continued exact reads of the protected file. Transport failure, auth failure or timeout does not qualify.
- Prove account B can write and read its own data despite A's full tmpfs. For each protocol attempt to overwrite a distinct 4 KiB file with the 128 KiB fixture. Record original-preserved, truncated, partial-new-content, full-size-sparse-invalid, full-size-invalid, changed-other-content or absent; default rsync must preserve the old file. No atomic overwrite guarantee is asserted for SFTP/SCP. The protected unrelated file must remain intact.
- Remove the filler over SFTP, verify freed capacity, then retry complete uploads (including overwrites) and verify all round trips with SHA-256. Verify protected files and running container with zero restarts. Store intermediate checks in `capacity.json`, included in the archive even on ordinary failure. With `--keep-on-failure`, the bounded tmpfs can remain allocated until the retained test container is removed.
- OPS-01 is selected by `stress`, `full` or an explicit filter (without explicit normal suite). It is excluded from normal/smoke/security. V6 established that the mount and two initial refusal operations work; V7 requires a live Docker rerun to validate all protocols and recovery. No claim of certification yet. The ordinary suite no longer reports the unimplemented OPS-01 placeholder.

### PERF-03 — rsync DNS diagnostic

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^PERF-03$' --archive-log --keep-on-failure
```

In a separate disposable server, read the runtime `/jails/<generated-user>/etc/rsyncd.conf` of the pinned image, capture resolver/hosts files (including missing files inside the jail) and preserve the original configuration. Use the same 4 KiB source and fresh local destination for each measurement. Each variant is derived independently from the original, with global lookup directives before `[data]`, and is verified by reading the file back. Do not alter hostname-based access rules or configurations containing includes/module-specific lookup options. No image, repository, host DNS or production config is modified. No package install or image rebuild is required.

| Configuration | Repetitions | Purpose                        |
| ------------- | ----------: | ------------------------------ |
| baseline      |           3 | Exact published runtime config |
| reverse-off   |           3 | Only `reverse lookup = no`     |
| forward-off   |           3 | Only `forward lookup = no`     |
| both-off      |           3 | Both disabled                  |
| restored      |           3 | Exact original config restored |

All 15 transfers must complete with exact SHA-256 and 4096 literal data bytes. The harness records elapsed client time outside pacing, command-to-file timing when the diagnostic messages are present, config hash, and raw monotonic traces. The report lists median/min/max by configuration and baseline/restoration differences. A substantial reproducible drop with reverse-off and return of the delay on restoration would support the DNS hypothesis; no effect means the hypothesis is not supported by this experiment. PASS means the experiment succeeded, not that DNS was proven or a latency target was met. Original config is restored on completion or ordinary failure; interruption or restoration failure can leave a retained disposable diagnostic container with changed config. Cleanup removes it unless requested otherwise.

Outputs: `rsync-dns.json`, `rsync-dns.md`, `logs/PERF-03-trace-*.tsv`, original and variant runtime configs and command/server logs. All are automatically archived with `--archive-log`. PERF-03 is excluded from normal and security; selected in stress/full or by filter. See [rsyncd.conf manual](https://www.samba.org/ftp/rsync/rsyncd.conf.5) for global `reverse lookup` and `forward lookup` behavior.

### Verification status

V6 passed `perl -c`, suite/filter listing, and 14 offline assertions (lookup variant generation, global setting replacement, rejection of module overrides, median calculations, mount/size guards, and recognition of both agent request names, including the actual V5 trace). The new Docker scenarios have not been executed in the authoring environment, which lacks Docker. Actual tmpfs mount compatibility, ENOSPC messages, recovery and DNS effects must be verified on a Docker host.

## V5: targeted corrections from the 2026-12-15 run

- Five RO hardlink tests recognize the exact `Server does not support hardlink@openssh.com extension` refusal; the original unchanged-volume assertion remains mandatory. This does not establish RW hardlink support.
- SSH-01 accepts exit 126 only for the explicit transfer-gate refusal, not for general negative tests. Both remote command and shell are still tested.
- SSH-02-agent explicitly overrides IdentityAgent for its disposable empty agent and requests forwarding with `-A`; the real request and effective disabled policy remain mandatory. No personal agent is used.
- SSH-02-agent and SSH-02-x11 exchange binary SFTP INIT/VERSION over a pipe, keeping stdin open until the complete version packet arrives. The X11 rejection is still required. The pipe addresses the observed regular-file stdin failure; live macOS behavior remains to be verified.
- V4 diagnostic archive behavior is retained. The test catalog is unchanged. No image changes.

Targeted rerun:

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^(RO-03-.*-hardlink|SSH-01|SSH-02-agent|SSH-02-x11)$' --archive-log --keep-on-failure
```

## Quick start (macOS / Linux)

```sh
brew install rsync openssl@3   # macOS, if necessary
perl -c ssh-transferd-acceptance.pl
perl ssh-transferd-acceptance.pl --tag 0.1.1 --preflight-only
```

Recommended first, short, targeted verification of OpenSSH penalties:

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 \
  --filter '^SEC-01$' --keep-on-failure --verbose
```

Then normal functional acceptance:

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 \
  --suite normal --pace normal --keep-on-failure --archive-log
```

If another penalty occurs, retain its logs and retry with a more conservative pace:

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 \
  --suite normal --pace slow --keep-on-failure --debug
```

The default image is `ghcr.io/ssh-transferd/ssh-transferd:latest`. This tag was absent in the initial 0.1.1 publication; use `--tag 0.1.1` until the release workflow publishes `latest`. Every executable image test starts with `docker pull` and pins the resolved local image ID. No fallback to a local stale image is allowed.

## 1. Connection scheduling and penalties

OpenSSH's default `PerSourcePenalties` settings include `authfail:5s`, `noauth:1s`, and `min:15s`. Multiple failures from one source can accumulate. Docker Desktop may present all local clients as the same gateway IP. This caused the first acceptance run to report 136 failures, with early connection rejection (`kex_exchange_identification`) in the affected period.

| Mode               | Minimum interval between serial client starts | Cooldown after explicit authentication failure |
| ------------------ | --------------------------------------------: | ---------------------------------------------: |
| `normal` (default) |                                           1 s |                                            8 s |
| `slow`             |                                           2 s |                                           15 s |
| `fast`             |                                           0 s |                                            0 s |

`--ssh-gap` and `--auth-cooldown` override the values. The scheduler uses a monotonic clock. It sleeps only for the remaining time before the next connection; commands that already take several seconds naturally satisfy the interval. An unexpected pre-authentication transport failure adds a cooldown of at least 20 s if cooldown is enabled. Unknown failures without evidence of successful authentication are conservatively delayed as well. This is a fixed bounded heuristic for ordinary tests, not a guarantee against every possible server configuration. No mutation is retried automatically, no server security setting is changed, and a real transport failure remains a FAIL.

The deliberate concurrent scenarios (`OPS-02-*`, `RO-05-concurrent`, `ISO-06`) bypass the serial interval, while respecting any outstanding cooldown. They must still exercise concurrency rather than becoming sequential transfers.

`logs/commands.log` records each command, return code, duration, and `PACE`/`cooldown` events. JSON metadata records `pace`, `ssh_gap_seconds`, `auth_cooldown_seconds`, `ssh_client_commands`, and `pacing_wait_seconds`. Ordinary SSH-client invocations count as commands rather than individual network packets or authentication attempts.

### SEC-01: dedicated PerSourcePenalties scenario

The test uses a new container, its own generated host identity and independent data volume, all bound to a unique loopback port. It never uses an external host. It checks effective `sshd -T` configuration; verifies a valid SFTP read; makes bounded invalid-key attempts (up to 10); requires a real authentication refusal followed by pre-authentication rejection of a valid client; confirms activation/refusal in Docker logs; then periodically tries a read-only valid SFTP connection until recovery. Recovery is bounded by `--penalty-recovery-timeout` (90 s by default, plus at most the last command's timeout). It verifies the original bytes and SHA-256 after recovery, without restarting the server. Pacing is bypassed only for this dedicated scenario. The exact log messages are based on those observed from 0.1.1; another OpenSSH version or logging configuration may require adapting the matchers. A failure to demonstrate the penalty is FAIL, not PASS.

Artifacts include `logs/SEC-01-effective-sshd.conf`, `logs/SEC-01-penalty.server.log`, and `metadata.penalty_test` on success (count of confirmed invalid authentications and observed recovery duration). Run independently with `--filter '^SEC-01$'`; included in security/full, excluded from normal.

## 2. LIFE-03: upgrade, not downgrade

The original harness started the older image using data and host-key volumes already initialized by the target image. v2 creates an independent set of volumes, starts the previous image first, verifies all eight accounts and every configured successful authentication mode with SFTP, and uploads a marker. It removes the previous container without deleting volumes, starts the target image, checks the unchanged host identity against the previous trust and repeats the read checks. The marker must survive byte-identically, and the RO account must reject an overwrite with the original SHA-256 unchanged. The two image IDs must differ. This is an SFTP-focused compatibility test, not a full cross-version transfer matrix or an application data migration test.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.2 \
  --previous-image ghcr.io/ssh-transferd/ssh-transferd:0.1.1 \
  --filter '^LIFE-03$' --keep-on-failure
```

Both tags in this example must actually exist. Without `--previous-image`, LIFE-03 is `SKIP [OPTIONAL]`. The old image must support the same configuration contract; an incompatibility is reported as a failure, not silently bypassed.

## 3. Forwarding and symbolic links

| Test                     | Acceptance criterion                                                                                                                                                                                                                                                                                       |
| ------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| SSH-02-direct            | Direct TCP channel and PTY request denied (existing).                                                                                                                                                                                                                                                      |
| SSH-02-remote            | Remote forwarding explicitly refused (existing).                                                                                                                                                                                                                                                           |
| SSH-02-local             | Client listener opens, an actual local connection requests a direct-tcpip channel, server explicitly prohibits it. No external destination is contacted.                                                                                                                                                   |
| SSH-02-agent             | Effective agent forwarding policy denies forwarding, a disposable empty ssh-agent is used, client debug output proves a request was sent, SFTP VERSION arrives. Agent requests have no mandatory reply; this is policy + request evidence, not proof from an independently opened forwarded agent channel. |
| SSH-02-x11               | Effective policy denies X11, actual forwarding request with synthetic cookie explicitly rejected, SFTP VERSION arrives. No real X server or personal cookie.                                                                                                                                               |
| DATA-08                  | Existing SFTP confinement check.                                                                                                                                                                                                                                                                           |
| DATA-08-sftp-internal    | Relative symlink resolves inside data directory; content and stored target verified.                                                                                                                                                                                                                       |
| DATA-08-sftp-broken      | Link exists with expected dangling target, read refused and no bytes returned.                                                                                                                                                                                                                             |
| DATA-08-rsync-links      | `--links` upload produces documented `/rsyncd-munged/` targets; download restores relative and dangling link values; regular file SHA-256 matches.                                                                                                                                                         |
| DATA-08-rsync-copy-links | Attempt to dereference a link to another synthetic account is refused; no bytes recovered, target account remains readable.                                                                                                                                                                                |

`SSH-02-other` and `DATA-08-other` are replaced by the concrete tests above. The link behavior follows the project's documented rsync munging contract; a future policy change should update the expected behavior deliberately rather than simply mark the test PASS. Some new checks inspect container state via Docker as an independent verification channel.

## 4. Suites and targeted reruns

| Suite    | Scope                                                                                     | Default size limit | Selected tests including CLEANUP (without --big-file) |
| -------- | ----------------------------------------------------------------------------------------- | -----------------: | ----------------------------------------------------: |
| normal   | Standard acceptance, excluding deliberate penalty burst, performance and bounded capacity |             64 MiB |                                                   301 |
| smoke    | Minimal setup/transfer/RO/isolation/shell checks plus both storage scenarios              |             64 MiB |                                                    20 |
| security | Authentication, RO, confinement, forwarding, penalties and declared dependencies          |             64 MiB |                                                   191 |
| stress   | Data, operations, performance and declared dependencies                                   |            256 MiB |                                                    82 |
| full     | Entire catalog except opt-in big files                                                    |            256 MiB |                                                   306 |

Counts are catalog entries, not guaranteed PASS counts. Selecting a suite can include transitive dependencies outside its nominal family. `--big-file` adds three optional boundary cases when the selected suite includes DATA tests. Full with big files: 309 entries including cleanup.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --suite smoke
perl ssh-transferd-acceptance.pl --tag 0.1.1 --suite security
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^SSH-02'
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^DATA-08'
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^AUTH-01-arw'
perl ssh-transferd-acceptance.pl --tag 0.1.1 --failed-from /path/to/old/results.json
perl ssh-transferd-acceptance.pl --failed-from /path/to/old/results.json --list-tests
```

`--filter` is a Perl regex on stable scenario IDs; quote it in zsh. `--failed-from` selects FAIL and BLOCKED IDs (except CLEANUP); it recreates fresh accounts, credentials and volumes and executes declared prerequisites, not the exact old environment. Without an explicit suite, a selector can access the full catalog but retains the 64 MiB default. If both selectors are supplied, they intersect. A prior report is not evidence that omitted tests have passed in the new run. In the 0.1.1 archive, selecting the 136 failed scenarios selects 140 scenarios before cleanup (four declared setup dependencies). `--list-tests` previews selection without invoking Docker. A no-match selection exits 2.

## 5. Sizes and timing

Normal tests include small, empty, text, binary, 1 MiB, 8 MiB interruption fixture, and 64 MiB regular transfers. The 256 MiB cases are optional for ordinary acceptance: no protocol boundary exists at that size. The full/stress suite runs them by default, or use `--max-size-mib 256`. The size limit controls test selection, not server file limits.

To test the 32-bit boundary explicitly:

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 \
  --filter '^DATA-09-big-' --big-file --timeout 1800 --keep-on-failure
```

The sparse local fixture has exactly 4 GiB + 1 byte and randomized data at its boundaries. Each of three protocols performs upload, download, SHA-256 comparison and remote deletion. Allow ample host and Docker VM disk capacity (the server and downloaded copy may each consume more than 4 GiB, and failed copies may be retained); total logical transferred data is just over 24 GiB. Never enable this routinely simply to avoid a SKIP. This does not benchmark random-data throughput at large sizes.

`PERF-01` measures three end-to-end downloads of a small file and a 1 MiB file per protocol; it verifies data and writes 18 samples to `performance.json` and report metadata. It helps compare the approximately constant rsync latency observed in 0.1.1, but does not decompose the exact SSH negotiation/rsync startup/transfer/shutdown durations. `--debug` enables verbose SSH diagnostics for investigation; PERF-02 adds client event timestamps; full internal profiling remains future work.

## 5a. Multi-file transfers and real resume (V3)

### DATA-10 — directory trees

Every protocol (SFTP, modern SCP and rsync daemon over SSH) uploads and downloads a fresh directory tree in one command per direction. The 10-, 250- and 1000-file cases contain nested and empty directories, hidden files, empty files, and random files of mixed small sizes. The exact local manifests (paths, types, sizes, SHA-256) must match; extra files and missing directories are failures. This is a key-authenticated RW test; the existing V2 auth/RO matrix remains in place. The normal suite runs 10 and 250, and reports the 1000-file cases as optional SKIP; full/stress or an explicit filter executes them. DATA-02 is retained for compatibility with older results.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^DATA-10' --keep-on-failure
```

### DATA-11 — interrupted uploads and downloads

For rsync and SFTP, there are eight combinations: upload/download × single large file/three-file batch × protocol. The large random file defaults to 8 MiB, configurable with `--large-mib`. The batch has a 4 KiB completed file, a large active file and a 4 KiB pending file. The first transfer is throttled (at least 512 KiB/s, adjusted for larger targets and timeout); the harness observes a real partial transfer of at least the configured percentage (10% by default) but less than the entire file before sending TERM to the client. A successful or timed-out first command cannot pass. It waits for the partial to stabilize, checks the exact prefix against the source, checks that the first batch file survived and the pending one was not transferred, resumes, then compares the exact complete tree. The upload case independently downloads the resulting tree with rsync. `resume.json` records partial bytes and, for rsync, matched/literal bytes and regular files transferred. DATA-06 retains its historical ID but uses the same percentage threshold and records its metrics.

- rsync: `--partial-dir=.rsync-partial --no-whole-file`, followed by the same transfer with `--stats`. Require nonzero matched data, reduced literal data and exactly one transferred file (single) or two (batch). The completed file must not be retransferred; the pending file must arrive. A correctly re-sent full file alone is insufficient.
- SFTP: `reput` or `reget`; the completed file is explicitly skipped by the client and the pending file transferred normally. This is offset-based resume, not rsync delta matching or automatic tree synchronization. The prefix is verified before resume; the final hash verifies end-to-end correctness. No claim is made about exact wire-byte savings for SFTP.
- SCP: DATA-11-scp-retry interrupts a real upload then restarts the entire transfer. SCP has no equivalent built-in resume option. It is not counted as a resumed transfer.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^DATA-11' --large-mib 64 --timeout 180 --keep-on-failure
```

Start with 8 MiB to validate the harness. With 64 MiB the default target is 6.4 MiB. The observation deadline follows the command timeout; increase `--timeout` if necessary. These are client interruptions, separate from the existing OPS-03 server-stop test. No server security policy is modified.

### PERF-02 — fixed session overhead vs per-file cost

The first 0.1.1 archive shows a TCP connection at 20:55:27.481 UTC, accepted public key at 20:55:27.505, forced-command start at 20:55:27.516, and session close at 20:55:32.918. This places the ~5 s latency after authentication, without distinguishing initialization, transfer or shutdown. The current public transfer-gate.sh dispatches directly to rsync via exec and contains no explicit sleep; it is not proof of the exact published image contents.

PERF-02 compares 1, 10 and 100 random 4 KiB files in one session, in both directions, plus no-op re-syncs. It then transfers the same 10 files individually in both directions. Finally, it measures the same small download twice each with `ServerAliveInterval` set to 0, 1, 5 and 15 seconds (a client-side A/B diagnostic, not a proposed production change). There are 37 measured rsync invocations. Every successful download is checked against its source. Pacing waits occur before the command timer; reported totals sum client command time, excluding inter-command pacing and setup. No absolute performance threshold is imposed.

A local Perl wrapper timestamps rsync stdout and stderr separately with a monotonic clock. SSH runs with `-vv`; rsync uses line-buffered `--out-format=FILE_DONE %n %b`, providing a completion-log marker rather than a packet-level delivery timestamp. The markers are best-effort and may be absent or delayed by buffering or different client versions. The wrapper does not touch the SSH binary stream. Output:

- `rsync-performance.md`: totals by case/direction; individual mode sums ten sessions.
- `rsync-performance.json`: each measurement, literal bytes, transferred file count, keepalive, optional timestamps for auth, sending command, first/last completion marker, SSH exit and process exit.
- `logs/PERF-02-trace-*.tsv`: raw timestamped lines; normal command and server logs also retained.

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^PERF-02$' --keep-on-failure
```

Interpretation: similar batch times for 1, 10 and 100 files but much larger summed time for 10 separate sessions suggests a fixed per-session cost. A long interval before the first file indicates initialization or transfer setup; a long interval after the last completion marker suggests finalization/shutdown. A no-op with the same overhead rules out file content transfer as the sole cause. Keepalive dependence suggests investigation of SSH channel liveness; it does not prove causation. If required, use a separate instrumented server build and compare native Linux versus Docker Desktop. No conclusion about the live measurements is claimed before execution.

## 6. Options reference

```text
Usage: perl ssh-transferd-acceptance.pl [--tag TAG | TAG | --image REF]
  --client auto|native|docker         auto: Linux with OpenSSH <9/missing uses Debian 12 client
  --platform linux/arm64|linux/amd64   optional Docker platform
  --keep-on-failure                   retain server and test storage on failure
  --storage volume|bind               persistent fixture backend (default volume); MOUNT tests always cover both
  --timeout 90                        timeout per command, seconds
  --pull-timeout 900                   timeout for docker pull, seconds
  --large-mib 8                        interrupted-transfer fixture size (4..1024 MiB)
  --resume-at-percent 10              interrupt rsync/SFTP at >= this percent (1..90)
  --max-size-mib 64                    regular size limit; full/stress default 256
  --openssl PATH                      OpenSSL supporting passwd -6
  --rsync PATH                        rsync 3.x client
  --previous-image REF                optional prior image for upgrade scenario
  --big-file                          opt in to 4 GiB + 1 byte round trips (3 protocols)
  --pace normal|slow|fast             normal: gap 1s, auth cooldown 8s; slow: 2s/15s
  --ssh-gap SECONDS                   minimum start-to-start interval (serial clients)
  --auth-cooldown SECONDS             pause after pre-authentication failure
  --penalty-recovery-timeout 90       maximum wait in dedicated penalty scenario
  --suite normal|security|stress|full|smoke
                                     normal default; full/stress default to 256 MiB
  --filter REGEX                      select IDs plus declared prerequisites
  --failed-from RESULTS.JSON          rerun FAIL/BLOCKED IDs plus prerequisites
  --output-dir DIRECTORY              existing parent for unique private run directory
  --archive-log                       timestamped .tar.gz of logs/reports in launch directory
  --verbose                           show blocked scenarios and each pacing delay
  --debug                             enable verbose SSH client diagnostics
  --preflight-only                    only client and image checks
  --list-tests                        list selected IDs without executing tests
  --no-color                          accepted; terminal output is always plain text
  V12: integrated Linux Docker client and monotonic elapsed time; same test catalog
Default: ghcr.io/ssh-transferd/ssh-transferd:latest; always docker pull.
Exit 0 = all executed tests pass; 1 = failure/blocked/cleanup/archive error; 2 = usage.
Reports and logs retained in a unique private temporary directory.
```

The script uses a private unique temporary directory and labelled run-specific containers/volumes and private generated bind directories. Use `--output-dir` with an existing parent directory to retain the run outside macOS's temporary directory. Every invocation still creates a unique child directory; avoid shared/world-readable parents. `--keep-on-failure` retains credentials and resources: never publish the entire directory. Logs/reports are retained regardless. Docker pulls use the selected architecture; emulation is not equivalent to testing on a native runner.

### V4: automatic diagnostic archive

```sh
perl ssh-transferd-acceptance.pl --tag 0.1.1 --keep-on-failure --archive-log
perl ssh-transferd-acceptance.pl --tag 0.1.1 --filter '^PERF-02$' --archive-log
```

`--archive-log` (alias `--archive-logs`) is opt-in. After cleanup and report generation, it creates `ssh-transferd-acceptance-YYYYMMDD_HHMMSS-RUNID.tar.gz` in the directory from which Perl was launched, not the unique temporary run directory and not the `--output-dir` parent. Local timestamp plus run ID distinguishes concurrent runs. The archive is created with mode 0600, using the system `tar` (gzip support required). A temporary file in the launch directory is published via a hard link only after tar succeeds; the destination filesystem must support hard links. An existing archive is never overwritten. The full archive path and byte count are printed at the end.

Included: `logs/` (except `*.stdin`), `results.md`, `results.json`, `junit.xml`, and, if present, `image-inspect.json`, `performance.json`, `rsync-performance.json`, `rsync-performance.md`, `resume.json`, `capacity.json`, `mounts.json`, `rsync-dns.json`, `rsync-dns.md`. Excluded: `keys/`, `secrets/`, `config/`, `fixtures/`, `out/`, `storage/`, `debug-passwords.json` and all other top-level files. The archive does not sanitize stdout/stderr or server logs: they may still contain sensitive data. Review before sharing; do not publish as a public CI artifact without inspection/sanitization.

The archive is generated even for failed/blocked tests and normally handled interruptions, provided the harness reaches its report stage; `--help`, `--list-tests`, invalid arguments and abrupt termination (e.g. SIGKILL) do not generate one. Archive failure is reported separately and yields exit 1 unless a signal exit code takes precedence; it does not change scenario counts or delete original logs. `--keep-on-failure` continues to operate independently. The metadata field `archive_log_requested` records whether the option was used, not whether compression succeeded.

To package a previous run manually from your current directory:

```sh
RUN_DIR=/path/to/ssh-transferd-acceptance-XXXXXXXX
(umask 077; COPYFILE_DISABLE=1 tar -czf "ssh-transferd-acceptance-$(date +%Y%m%d_%H%M%S).tar.gz" --exclude='*.stdin' -C "$RUN_DIR" logs results.md results.json junit.xml)
```

## 7. Results, logs and remaining gaps

- PASS: verified acceptance criterion; FAIL: unexpected outcome or insufficient evidence; BLOCKED: declared dependency not passed; SKIP: explicit omission, with category OPTIONAL or ENVIRONMENT. Unselected tests are not included in the report and are not SKIP.
- `results.md`, `results.json`, `junit.xml`, `logs/commands.log`, per-command stdout/stderr, final server logs/inspect. Failure snapshots `logs/<ID>-<container>.failure.server.log` capture the last 200 server lines immediately. Terminal prints the tail of the failing command's stderr when available, and suppresses repetitive BLOCKED lines unless `--verbose`.
- Successful transfer checks use SHA-256. For negative cases the expected diagnostic must be observed; early kex failure, unrelated authentication failure, timeout and arbitrary nonzero exit do not count as functional refusals. rsync secondary protocol errors do not override a clear primary refusal. Host-key failure is allowed only for a test explicitly expecting it. Transport/auth/timeout categories are annotated for failed success checks, not every possible exception.
- Release-security audit (Trivy, provenance, SBOM, signature policy) belongs to the repository/release pipeline, not the functional test catalog.
- `OPS-01` is now implemented as a bounded tmpfs capacity scenario in stress/full (or explicit filter); validated in the supplied 0.1.3 campaigns. Run ARM64 and AMD64 independently; manual Windows GUI testing is outside this catalog. Both data storage backends now have dedicated executable MOUNT tests. Agent forwarding lacks independent live channel verification as noted above. PERF-02 provides client-side event timing, not a server-side syscall or packet trace.

For debugging:

```sh
RUN_DIR=/path/to/ssh-transferd-acceptance-XXXXXXXX
jq -r '.tests[] | select(.status=="FAIL") | [.id,.detail] | @tsv' "$RUN_DIR/results.json"
jq -r '.tests[] | select(.status=="SKIP") | [.id,.skip_category,.detail] | @tsv' "$RUN_DIR/results.json"
jq '.metadata | {counts,skip_counts,pace,ssh_client_commands,pacing_wait_seconds}' "$RUN_DIR/results.json"
grep -E 'PACE|cooldown' "$RUN_DIR/logs/commands.log"
```

Do not use `docker system prune` or `docker volume prune` for debug cleanup. With retained resources, inspect labels `ssh-transferd.test=<run_id>` and remove only the containers and volumes from this run. Files may contain test-only credentials, hashes, host keys and file contents; share only necessary sanitized reports/logs.

## 8. Validation of the harness itself

- `perl -c`: passed.
- Option parser, suite selection, filter selection, old-report selection: passed.
- No-Docker preflight: FAIL for ENV-01, BLOCKED for dependent image tests, exit 1; valid JSON/JUnit reports.
- V9 removed unconditional placeholder SKIPs; V10 adds two real storage tests. Legitimate optional and environmental SKIPs remain. V10 passed syntax and 20 exact suite/backend/big-file ID comparisons with V9 (all old IDs retained, only expected MOUNT entries added), plus three filter/preflight selection checks, 21 offline assertions against mocked Docker calls (storage creation, witness cleanup, mount argument generation, rejection of unregistered sources and incorrect mount mapping), and a no-Docker preflight report check. No Docker executable is available in the authoring environment.
- Offline diagnostics against the supplied log archive: 142 kex log records excluded as expected refusals, 22 explicit authentication-refusal log records accepted, and 6 sampled operation-refusal records accepted. These are log records, not test scenario counts. This validates the classifiers only.
- Live Docker acceptance, scheduling under real OpenSSH load, SEC-01, upgrade, forwarding and links: not yet executed in this environment.

## Appendix — complete catalog

All catalog entries (including opt-in big files and cleanup).

| Test                          | Description                                                                       |
| ----------------------------- | --------------------------------------------------------------------------------- |
| `ENV-01`                      | Client dependencies and Docker daemon                                             |
| `IMG-01`                      | Always pull published image; pin local image ID                                   |
| `IMG-02`                      | Published manifest advertises AMD64 and ARM64                                     |
| `FIX-01`                      | Generate eight accounts, keys, random passwords and persistent storage            |
| `IMG-04`                      | Start container on unique loopback port and trust host key via Docker             |
| `CFG-02a`                     | Duplicate name                                                                    |
| `CFG-02b`                     | Duplicate UID                                                                     |
| `CFG-02c`                     | Duplicate GID                                                                     |
| `CFG-02d`                     | UID outside range                                                                 |
| `CFG-03a`                     | Invalid uppercase username                                                        |
| `CFG-03b`                     | Invalid access mode                                                               |
| `CFG-03c`                     | Invalid authentication mode                                                       |
| `CFG-03d`                     | Extra field                                                                       |
| `CFG-04a`                     | Missing public key                                                                |
| `CFG-04b`                     | Invalid public key                                                                |
| `CFG-04c`                     | Private key input rejected                                                        |
| `CFG-04d`                     | Authorized_keys options rejected                                                  |
| `CFG-05a`                     | Missing password hash                                                             |
| `CFG-05b`                     | Invalid password hash                                                             |
| `CFG-06a`                     | Missing data mount                                                                |
| `CFG-06b`                     | Inconsistent data mount mode                                                      |
| `CFG-06c`                     | Writable config rejected                                                          |
| `CFG-07`                      | Read-only host key mount rejected                                                 |
| `CFG-01`                      | Comments, blank lines and default key authentication                              |
| `CFG-08`                      | Existing private file owner and mode preserved                                    |
| `AUTH-01-krw-key-sftp`        | krw key sftp: allow                                                               |
| `AUTH-01-krw-key-scp`         | krw key scp: allow                                                                |
| `AUTH-01-krw-key-rsync`       | krw key rsync: allow                                                              |
| `AUTH-01-krw-password-sftp`   | krw password sftp: deny                                                           |
| `AUTH-01-krw-password-scp`    | krw password scp: deny                                                            |
| `AUTH-01-krw-password-rsync`  | krw password rsync: deny                                                          |
| `AUTH-01-krw-both-sftp`       | krw both sftp: allow                                                              |
| `AUTH-01-krw-both-scp`        | krw both scp: allow                                                               |
| `AUTH-01-krw-both-rsync`      | krw both rsync: allow                                                             |
| `RW-krw-key-sftp`             | Upload/download krw key sftp                                                      |
| `RW-krw-key-scp`              | Upload/download krw key scp                                                       |
| `RW-krw-key-rsync`            | Upload/download krw key rsync                                                     |
| `AUTH-01-kro-key-sftp`        | kro key sftp: allow                                                               |
| `AUTH-01-kro-key-scp`         | kro key scp: allow                                                                |
| `AUTH-01-kro-key-rsync`       | kro key rsync: allow                                                              |
| `AUTH-01-kro-password-sftp`   | kro password sftp: deny                                                           |
| `AUTH-01-kro-password-scp`    | kro password scp: deny                                                            |
| `AUTH-01-kro-password-rsync`  | kro password rsync: deny                                                          |
| `AUTH-01-kro-both-sftp`       | kro both sftp: allow                                                              |
| `AUTH-01-kro-both-scp`        | kro both scp: allow                                                               |
| `AUTH-01-kro-both-rsync`      | kro both rsync: allow                                                             |
| `RO-kro-key-sftp`             | RO new file and overwrite denied (kro key sftp)                                   |
| `RO-kro-key-scp`              | RO new file and overwrite denied (kro key scp)                                    |
| `RO-kro-key-rsync`            | RO new file and overwrite denied (kro key rsync)                                  |
| `AUTH-01-prw-key-sftp`        | prw key sftp: deny                                                                |
| `AUTH-01-prw-key-scp`         | prw key scp: deny                                                                 |
| `AUTH-01-prw-key-rsync`       | prw key rsync: deny                                                               |
| `AUTH-01-prw-password-sftp`   | prw password sftp: allow                                                          |
| `AUTH-01-prw-password-scp`    | prw password scp: allow                                                           |
| `AUTH-01-prw-password-rsync`  | prw password rsync: allow                                                         |
| `AUTH-01-prw-both-sftp`       | prw both sftp: allow                                                              |
| `AUTH-01-prw-both-scp`        | prw both scp: allow                                                               |
| `AUTH-01-prw-both-rsync`      | prw both rsync: allow                                                             |
| `RW-prw-password-sftp`        | Upload/download prw password sftp                                                 |
| `RW-prw-password-scp`         | Upload/download prw password scp                                                  |
| `RW-prw-password-rsync`       | Upload/download prw password rsync                                                |
| `AUTH-01-pro-key-sftp`        | pro key sftp: deny                                                                |
| `AUTH-01-pro-key-scp`         | pro key scp: deny                                                                 |
| `AUTH-01-pro-key-rsync`       | pro key rsync: deny                                                               |
| `AUTH-01-pro-password-sftp`   | pro password sftp: allow                                                          |
| `AUTH-01-pro-password-scp`    | pro password scp: allow                                                           |
| `AUTH-01-pro-password-rsync`  | pro password rsync: allow                                                         |
| `AUTH-01-pro-both-sftp`       | pro both sftp: allow                                                              |
| `AUTH-01-pro-both-scp`        | pro both scp: allow                                                               |
| `AUTH-01-pro-both-rsync`      | pro both rsync: allow                                                             |
| `RO-pro-password-sftp`        | RO new file and overwrite denied (pro password sftp)                              |
| `RO-pro-password-scp`         | RO new file and overwrite denied (pro password scp)                               |
| `RO-pro-password-rsync`       | RO new file and overwrite denied (pro password rsync)                             |
| `AUTH-01-orw-key-sftp`        | orw key sftp: allow                                                               |
| `AUTH-01-orw-key-scp`         | orw key scp: allow                                                                |
| `AUTH-01-orw-key-rsync`       | orw key rsync: allow                                                              |
| `AUTH-01-orw-password-sftp`   | orw password sftp: allow                                                          |
| `AUTH-01-orw-password-scp`    | orw password scp: allow                                                           |
| `AUTH-01-orw-password-rsync`  | orw password rsync: allow                                                         |
| `AUTH-01-orw-both-sftp`       | orw both sftp: allow                                                              |
| `AUTH-01-orw-both-scp`        | orw both scp: allow                                                               |
| `AUTH-01-orw-both-rsync`      | orw both rsync: allow                                                             |
| `RW-orw-key-sftp`             | Upload/download orw key sftp                                                      |
| `RW-orw-key-scp`              | Upload/download orw key scp                                                       |
| `RW-orw-key-rsync`            | Upload/download orw key rsync                                                     |
| `RW-orw-password-sftp`        | Upload/download orw password sftp                                                 |
| `RW-orw-password-scp`         | Upload/download orw password scp                                                  |
| `RW-orw-password-rsync`       | Upload/download orw password rsync                                                |
| `AUTH-01-oro-key-sftp`        | oro key sftp: allow                                                               |
| `AUTH-01-oro-key-scp`         | oro key scp: allow                                                                |
| `AUTH-01-oro-key-rsync`       | oro key rsync: allow                                                              |
| `AUTH-01-oro-password-sftp`   | oro password sftp: allow                                                          |
| `AUTH-01-oro-password-scp`    | oro password scp: allow                                                           |
| `AUTH-01-oro-password-rsync`  | oro password rsync: allow                                                         |
| `AUTH-01-oro-both-sftp`       | oro both sftp: allow                                                              |
| `AUTH-01-oro-both-scp`        | oro both scp: allow                                                               |
| `AUTH-01-oro-both-rsync`      | oro both rsync: allow                                                             |
| `RO-oro-key-sftp`             | RO new file and overwrite denied (oro key sftp)                                   |
| `RO-oro-key-scp`              | RO new file and overwrite denied (oro key scp)                                    |
| `RO-oro-key-rsync`            | RO new file and overwrite denied (oro key rsync)                                  |
| `RO-oro-password-sftp`        | RO new file and overwrite denied (oro password sftp)                              |
| `RO-oro-password-scp`         | RO new file and overwrite denied (oro password scp)                               |
| `RO-oro-password-rsync`       | RO new file and overwrite denied (oro password rsync)                             |
| `AUTH-01-arw-key-sftp`        | arw key sftp: deny                                                                |
| `AUTH-01-arw-key-scp`         | arw key scp: deny                                                                 |
| `AUTH-01-arw-key-rsync`       | arw key rsync: deny                                                               |
| `AUTH-01-arw-password-sftp`   | arw password sftp: deny                                                           |
| `AUTH-01-arw-password-scp`    | arw password scp: deny                                                            |
| `AUTH-01-arw-password-rsync`  | arw password rsync: deny                                                          |
| `AUTH-01-arw-both-sftp`       | arw both sftp: allow                                                              |
| `AUTH-01-arw-both-scp`        | arw both scp: allow                                                               |
| `AUTH-01-arw-both-rsync`      | arw both rsync: allow                                                             |
| `RW-arw-both-sftp`            | Upload/download arw both sftp                                                     |
| `RW-arw-both-scp`             | Upload/download arw both scp                                                      |
| `RW-arw-both-rsync`           | Upload/download arw both rsync                                                    |
| `AUTH-01-aro-key-sftp`        | aro key sftp: deny                                                                |
| `AUTH-01-aro-key-scp`         | aro key scp: deny                                                                 |
| `AUTH-01-aro-key-rsync`       | aro key rsync: deny                                                               |
| `AUTH-01-aro-password-sftp`   | aro password sftp: deny                                                           |
| `AUTH-01-aro-password-scp`    | aro password scp: deny                                                            |
| `AUTH-01-aro-password-rsync`  | aro password rsync: deny                                                          |
| `AUTH-01-aro-both-sftp`       | aro both sftp: allow                                                              |
| `AUTH-01-aro-both-scp`        | aro both scp: allow                                                               |
| `AUTH-01-aro-both-rsync`      | aro both rsync: allow                                                             |
| `RO-aro-both-sftp`            | RO new file and overwrite denied (aro both sftp)                                  |
| `RO-aro-both-scp`             | RO new file and overwrite denied (aro both scp)                                   |
| `RO-aro-both-rsync`           | RO new file and overwrite denied (aro both rsync)                                 |
| `AUTH-07-krw-key`             | Wrong credentials krw key                                                         |
| `AUTH-07-kro-key`             | Wrong credentials kro key                                                         |
| `AUTH-07-prw-password`        | Wrong credentials prw password                                                    |
| `AUTH-07-pro-password`        | Wrong credentials pro password                                                    |
| `AUTH-07-orw-key`             | Wrong credentials orw key                                                         |
| `AUTH-07-orw-password`        | Wrong credentials orw password                                                    |
| `AUTH-07-oro-key`             | Wrong credentials oro key                                                         |
| `AUTH-07-oro-password`        | Wrong credentials oro password                                                    |
| `AUTH-07-arw-both`            | Wrong credentials arw both                                                        |
| `AUTH-07-aro-both`            | Wrong credentials aro both                                                        |
| `AUTH-02`                     | Unknown user, root, empty password and keyboard-interactive denied                |
| `AUTH-03`                     | RSA and ECDSA public keys                                                         |
| `AUTH-04`                     | Second independent key                                                            |
| `AUTH-05`                     | Same key for RW and RO accounts, distinct bytes and rights                        |
| `AUTH-06`                     | Duplicate keys, multiline public-key file, sources unchanged                      |
| `AUTH-07-cross`               | Crossed key/password refused for AND authentication                               |
| `RW-01`                       | SFTP mkdir, listing, rename, chmod, removal                                       |
| `RW-02`                       | SCP recursive tree round trip                                                     |
| `RW-03`                       | rsync module listing and listing data                                             |
| `RW-05`                       | rsync incremental sync and --delete in a dedicated directory                      |
| `RO-03-kro-key-mkdir`         | RO kro key mkdir denied                                                           |
| `RO-03-kro-key-rmdir`         | RO kro key rmdir denied                                                           |
| `RO-03-kro-key-rm`            | RO kro key rm denied                                                              |
| `RO-03-kro-key-rename`        | RO kro key rename denied                                                          |
| `RO-03-kro-key-chmod`         | RO kro key chmod denied                                                           |
| `RO-03-kro-key-chown`         | RO kro key chown denied                                                           |
| `RO-03-kro-key-chgrp`         | RO kro key chgrp denied                                                           |
| `RO-03-kro-key-symlink`       | RO kro key symlink denied                                                         |
| `RO-03-kro-key-hardlink`      | RO kro key hardlink denied                                                        |
| `RO-04-kro-key`               | RO rsync --delete and metadata denied (kro key)                                   |
| `RO-05-kro-key`               | RO repeated write attempts leave no changes (kro key)                             |
| `RO-03-pro-password-mkdir`    | RO pro password mkdir denied                                                      |
| `RO-03-pro-password-rmdir`    | RO pro password rmdir denied                                                      |
| `RO-03-pro-password-rm`       | RO pro password rm denied                                                         |
| `RO-03-pro-password-rename`   | RO pro password rename denied                                                     |
| `RO-03-pro-password-chmod`    | RO pro password chmod denied                                                      |
| `RO-03-pro-password-chown`    | RO pro password chown denied                                                      |
| `RO-03-pro-password-chgrp`    | RO pro password chgrp denied                                                      |
| `RO-03-pro-password-symlink`  | RO pro password symlink denied                                                    |
| `RO-03-pro-password-hardlink` | RO pro password hardlink denied                                                   |
| `RO-04-pro-password`          | RO rsync --delete and metadata denied (pro password)                              |
| `RO-05-pro-password`          | RO repeated write attempts leave no changes (pro password)                        |
| `RO-03-oro-key-mkdir`         | RO oro key mkdir denied                                                           |
| `RO-03-oro-key-rmdir`         | RO oro key rmdir denied                                                           |
| `RO-03-oro-key-rm`            | RO oro key rm denied                                                              |
| `RO-03-oro-key-rename`        | RO oro key rename denied                                                          |
| `RO-03-oro-key-chmod`         | RO oro key chmod denied                                                           |
| `RO-03-oro-key-chown`         | RO oro key chown denied                                                           |
| `RO-03-oro-key-chgrp`         | RO oro key chgrp denied                                                           |
| `RO-03-oro-key-symlink`       | RO oro key symlink denied                                                         |
| `RO-03-oro-key-hardlink`      | RO oro key hardlink denied                                                        |
| `RO-04-oro-key`               | RO rsync --delete and metadata denied (oro key)                                   |
| `RO-05-oro-key`               | RO repeated write attempts leave no changes (oro key)                             |
| `RO-03-oro-password-mkdir`    | RO oro password mkdir denied                                                      |
| `RO-03-oro-password-rmdir`    | RO oro password rmdir denied                                                      |
| `RO-03-oro-password-rm`       | RO oro password rm denied                                                         |
| `RO-03-oro-password-rename`   | RO oro password rename denied                                                     |
| `RO-03-oro-password-chmod`    | RO oro password chmod denied                                                      |
| `RO-03-oro-password-chown`    | RO oro password chown denied                                                      |
| `RO-03-oro-password-chgrp`    | RO oro password chgrp denied                                                      |
| `RO-03-oro-password-symlink`  | RO oro password symlink denied                                                    |
| `RO-03-oro-password-hardlink` | RO oro password hardlink denied                                                   |
| `RO-04-oro-password`          | RO rsync --delete and metadata denied (oro password)                              |
| `RO-05-oro-password`          | RO repeated write attempts leave no changes (oro password)                        |
| `RO-03-aro-both-mkdir`        | RO aro both mkdir denied                                                          |
| `RO-03-aro-both-rmdir`        | RO aro both rmdir denied                                                          |
| `RO-03-aro-both-rm`           | RO aro both rm denied                                                             |
| `RO-03-aro-both-rename`       | RO aro both rename denied                                                         |
| `RO-03-aro-both-chmod`        | RO aro both chmod denied                                                          |
| `RO-03-aro-both-chown`        | RO aro both chown denied                                                          |
| `RO-03-aro-both-chgrp`        | RO aro both chgrp denied                                                          |
| `RO-03-aro-both-symlink`      | RO aro both symlink denied                                                        |
| `RO-03-aro-both-hardlink`     | RO aro both hardlink denied                                                       |
| `RO-04-aro-both`              | RO rsync --delete and metadata denied (aro both)                                  |
| `RO-05-aro-both`              | RO repeated write attempts leave no changes (aro both)                            |
| `RO-01-list-kro-key`          | RO SFTP and rsync listing (kro key)                                               |
| `RO-01-list-pro-password`     | RO SFTP and rsync listing (pro password)                                          |
| `RO-01-list-oro-key`          | RO SFTP and rsync listing (oro key)                                               |
| `RO-01-list-oro-password`     | RO SFTP and rsync listing (oro password)                                          |
| `RO-01-list-aro-both`         | RO SFTP and rsync listing (aro both)                                              |
| `DATA-01-empty-sftp`          | Transfer empty via sftp; verify SHA-256                                           |
| `DATA-01-empty-scp`           | Transfer empty via scp; verify SHA-256                                            |
| `DATA-01-empty-rsync`         | Transfer empty via rsync; verify SHA-256                                          |
| `DATA-01-one-sftp`            | Transfer one via sftp; verify SHA-256                                             |
| `DATA-01-one-scp`             | Transfer one via scp; verify SHA-256                                              |
| `DATA-01-one-rsync`           | Transfer one via rsync; verify SHA-256                                            |
| `DATA-01-text-sftp`           | Transfer text via sftp; verify SHA-256                                            |
| `DATA-01-text-scp`            | Transfer text via scp; verify SHA-256                                             |
| `DATA-01-text-rsync`          | Transfer text via rsync; verify SHA-256                                           |
| `DATA-01-payload-sftp`        | Transfer payload via sftp; verify SHA-256                                         |
| `DATA-01-payload-scp`         | Transfer payload via scp; verify SHA-256                                          |
| `DATA-01-payload-rsync`       | Transfer payload via rsync; verify SHA-256                                        |
| `DATA-01-large-sftp`          | Transfer large via sftp; verify SHA-256                                           |
| `DATA-01-large-scp`           | Transfer large via scp; verify SHA-256                                            |
| `DATA-01-large-rsync`         | Transfer large via rsync; verify SHA-256                                          |
| `DATA-01-1MiB-sftp`           | Transfer 1 MiB via sftp; verify SHA-256                                           |
| `DATA-01-1MiB-scp`            | Transfer 1 MiB via scp; verify SHA-256                                            |
| `DATA-01-1MiB-rsync`          | Transfer 1 MiB via rsync; verify SHA-256                                          |
| `DATA-01-64MiB-sftp`          | Transfer 64 MiB via sftp; verify SHA-256                                          |
| `DATA-01-64MiB-scp`           | Transfer 64 MiB via scp; verify SHA-256                                           |
| `DATA-01-64MiB-rsync`         | Transfer 64 MiB via rsync; verify SHA-256                                         |
| `DATA-01-256MiB-sftp`         | Transfer 256 MiB via sftp; verify SHA-256                                         |
| `DATA-01-256MiB-scp`          | Transfer 256 MiB via scp; verify SHA-256                                          |
| `DATA-01-256MiB-rsync`        | Transfer 256 MiB via rsync; verify SHA-256                                        |
| `DATA-02`                     | Tree with 250 files, nested directories, empty directories                        |
| `DATA-03-sftp`                | Spaces, UTF-8 accents, hidden filename (sftp)                                     |
| `DATA-03-scp`                 | Spaces, UTF-8 accents, hidden filename (scp)                                      |
| `DATA-03-rsync`               | Spaces, UTF-8 accents, hidden filename (rsync)                                    |
| `DATA-04-sftp-sftp`           | Interoperability sftp -> sftp                                                     |
| `DATA-04-sftp-scp`            | Interoperability sftp -> scp                                                      |
| `DATA-04-sftp-rsync`          | Interoperability sftp -> rsync                                                    |
| `DATA-04-scp-sftp`            | Interoperability scp -> sftp                                                      |
| `DATA-04-scp-scp`             | Interoperability scp -> scp                                                       |
| `DATA-04-scp-rsync`           | Interoperability scp -> rsync                                                     |
| `DATA-04-rsync-sftp`          | Interoperability rsync -> sftp                                                    |
| `DATA-04-rsync-scp`           | Interoperability rsync -> scp                                                     |
| `DATA-04-rsync-rsync`         | Interoperability rsync -> rsync                                                   |
| `DATA-05`                     | Missing file and file/directory conflict                                          |
| `DATA-06`                     | Interrupt rsync, preserve partial, resume and verify matched bytes                |
| `DATA-07`                     | Identical rsync transfer sends zero literal data                                  |
| `DATA-08`                     | Symlink confinement (absolute path into another jail)                             |
| `ISO-01`                      | Same filename in all accounts yields distinct content                             |
| `ISO-02`                      | Cross-account paths and unknown module denied                                     |
| `ISO-03`                      | Hash, authorized keys and host private key inaccessible                           |
| `OPS-02-2`                    | 2 simultaneous clients, exact file integrity                                      |
| `OPS-02-5`                    | 5 simultaneous clients, exact file integrity                                      |
| `OPS-02-10`                   | 10 simultaneous clients, exact file integrity                                     |
| `RO-05-concurrent`            | Five simultaneous RO writes rejected without mutation                             |
| `ISO-06`                      | Same remote filename across simultaneous accounts                                 |
| `SSH-01`                      | Shell and arbitrary command denied                                                |
| `SSH-02-direct`               | Direct TCP forwarding and PTY denied                                              |
| `SSH-02-remote`               | Remote TCP forwarding denied                                                      |
| `SSH-03`                      | Legacy SCP and single-colon rsync denied                                          |
| `SSH-04`                      | No rsync port exposed or listening (873)                                          |
| `OPS-03`                      | Stop server during an active transfer and recover service without corruption      |
| `LIFE-01`                     | Restart preserves verified host identity and file data                            |
| `AUTH-08`                     | Remove shared key only from RO account, revoke extra key, add new key             |
| `AUTH-09`                     | Rotate password, switch password-only account to key-only                         |
| `LIFE-02`                     | Recreate same image with same storage and verify identity/data                    |
| `LIFE-03`                     | Upgrade previous image to target using independently initialized storage          |
| `OPS-04`                      | Server logs contain no plaintext password, hash or private key marker             |
| `LIFE-04`                     | Fresh hostkeys storage creates different identity; old trust rejected             |
| `LIFE-05`                     | Import an Ed25519 host private key and derive its missing public key              |
| `LIFE-06a`                    | Initialized hostkeys storage with missing private key refuses startup             |
| `LIFE-06b`                    | Inconsistent host key pair refuses startup without replacing private key          |
| `LIFE-07`                     | Add and remove accounts by recreating configuration and mounts                    |
| `SEC-01`                      | PerSourcePenalties: trigger, reject valid client, recover and verify data         |
| `SSH-02-local`                | Local TCP forwarding: listener established, actual channel refused                |
| `SSH-02-agent`                | Agent forwarding disabled; client sends actual forwarding request                 |
| `SSH-02-x11`                  | X11 forwarding request explicitly refused; SFTP still works                       |
| `DATA-08-sftp-internal`       | SFTP internal relative symlink resolves to correct content                        |
| `DATA-08-sftp-broken`         | SFTP dangling symlink exists but read fails                                       |
| `DATA-08-rsync-links`         | rsync --links munges uploaded links, restores link values on download             |
| `DATA-08-rsync-copy-links`    | rsync --copy-links cannot dereference a link into another account                 |
| `DATA-09-big-sftp`            | Transfer 4 GiB + 1 byte via sftp, verify bytes and SHA-256                        |
| `DATA-09-big-scp`             | Transfer 4 GiB + 1 byte via scp, verify bytes and SHA-256                         |
| `DATA-09-big-rsync`           | Transfer 4 GiB + 1 byte via rsync, verify bytes and SHA-256                       |
| `PERF-01`                     | Sample small and 1MiB download durations for each protocol                        |
| `DATA-10-sftp-10`             | sftp: recursive lot of 10 files, exact tree and SHA-256                           |
| `DATA-10-sftp-250`            | sftp: recursive lot of 250 files, exact tree and SHA-256                          |
| `DATA-10-sftp-1000`           | sftp: recursive lot of 1000 files, exact tree and SHA-256                         |
| `DATA-10-scp-10`              | scp: recursive lot of 10 files, exact tree and SHA-256                            |
| `DATA-10-scp-250`             | scp: recursive lot of 250 files, exact tree and SHA-256                           |
| `DATA-10-scp-1000`            | scp: recursive lot of 1000 files, exact tree and SHA-256                          |
| `DATA-10-rsync-10`            | rsync: recursive lot of 10 files, exact tree and SHA-256                          |
| `DATA-10-rsync-250`           | rsync: recursive lot of 250 files, exact tree and SHA-256                         |
| `DATA-10-rsync-1000`          | rsync: recursive lot of 1000 files, exact tree and SHA-256                        |
| `DATA-11-rsync-put-single`    | rsync put single: interrupt active file, resume and verify exact data             |
| `DATA-11-rsync-put-batch`     | rsync put batch: interrupt active file, resume and verify exact data              |
| `DATA-11-rsync-get-single`    | rsync get single: interrupt active file, resume and verify exact data             |
| `DATA-11-rsync-get-batch`     | rsync get batch: interrupt active file, resume and verify exact data              |
| `DATA-11-sftp-put-single`     | sftp put single: interrupt active file, resume and verify exact data              |
| `DATA-11-sftp-put-batch`      | sftp put batch: interrupt active file, resume and verify exact data               |
| `DATA-11-sftp-get-single`     | sftp get single: interrupt active file, resume and verify exact data              |
| `DATA-11-sftp-get-batch`      | sftp get batch: interrupt active file, resume and verify exact data               |
| `DATA-11-scp-retry`           | SCP interrupted upload then complete restart, exact SHA-256                       |
| `PERF-02`                     | rsync: fixed session overhead vs per-file cost, upload/download and no-op         |
| `MOUNT-01-volume`             | volume: external visibility, SHA-256, RO/RW, isolation and persistence            |
| `MOUNT-01-bind`               | bind: external visibility, SHA-256, RO/RW, isolation and persistence              |
| `OPS-01`                      | Bounded 16 MiB tmpfs: ENOSPC, read/isolation, overwrite and recovery              |
| `PERF-03`                     | DNS diagnostic: baseline, reverse/forward lookup off, both off, restored baseline |
| `CLEANUP`                     | Capture Docker logs and dispose only this run resources                           |

## Local image selection

Use `--local-image ssh-transferd:local` after `docker build -t ssh-transferd:local .`. This option conflicts with registry selectors. The target must already exist in the Docker daemon; it is inspected and pinned by image ID without a pull. IMG-02 is excluded by default because a local image need not have a registry index. An explicitly selected IMG-02 reports NOT_APPLICABLE. Client dependency images and an explicitly requested `--previous-image` may still require network access.
