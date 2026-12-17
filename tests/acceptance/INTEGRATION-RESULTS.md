# Acceptance integration results

## Weekly dependency watch — 2026-12-17

The new metadata-only workflow is scheduled Mondays at 06:17 UTC and supports
manual dispatch. It reads official Alpine/OpenSSH/rsync/BusyBox/OpenSSL metadata,
queries main APK indexes for both architectures in configured/latest stable
branches and produces JSON/Markdown reports. It does not build, publish or deploy
images, change versions or use Docker Hub credentials.

Twenty offline fixture assertions passed, covering numeric version ordering,
prerelease/signature exclusion, architecture-specific revisions, a newer stable
branch, fetch errors, missing APKs, malformed JSON and unrecognized upstream HTML.
All 194 tooling assertions, shell units and release simulations passed in the
Alpine test client with network access disabled. ShellCheck, perlcritic, Markdown
lint and actionlint passed. A separate live collection succeeded against the
official endpoints and produced the complete report for both architectures.
This validates metadata collection, not execution on native AMD64/ARM64 servers
or execution of the GitHub schedule; no scheduled GitHub run was performed
during this local validation.

## OpenSSH effective-policy keyword case — 2026-12-16

Both supplied manual-full runs now reach acceptance on both native architectures:
302 PASS, 2 FAIL and 1 optional SKIP per job. The only failures are SSH-02-agent
and SSH-02-x11, before their live requests, at lowercase-only effective-policy
checks. Local OpenSSH 10.6p2 reproduction emits `DisableForwarding yes` and
`X11Forwarding no` with mixed-case keywords. The server policy is unchanged.

The two prechecks now compare keywords case-insensitively while retaining their
required yes/no values and complete-line anchors. A regression test compiling the
actual harness guards failed four mixed-case disabled-policy cases before the fix.
All 16 guard assertions now pass, including enabled/missing-policy rejection.
All 174 tooling assertions and shell units passed in the Alpine client. The
targeted live ARM64 run passed 7 checks with zero FAIL/SKIP/BLOCKED, including real
agent/X11 requests, explicit X11 refusal, working SFTP and cleanup (9.45 seconds).
Perltidy, perlcritic and Markdown checks passed. The full suite and the updated
native GitHub runs were not re-executed locally; no server configuration,
OpenSSH option or security restriction was changed.

## Job-wide Docker authentication isolation — 2026-12-16

The latest supplied log is CI, not manual full acceptance. Both native runner
jobs failed before tests when Docker Hub returned 401 while resolving Alpine
3.25.0. The v1.0.2 step-private isolation only covered manual full acceptance;
CI still used its inherited Docker configuration. Credential values and their
origin are not visible in the supplied logs.

An inline initialization step now creates an empty private Docker configuration
and exports it through GITHUB_ENV in all eight jobs of the four workflows, before
any build or explicit registry login. Explicit GHCR logins remain in place. Inline
setup also works when a published-client job checks out an older candidate tag.

The new regression test failed for all eight missing job initializers before the
change. Its 64 assertions now pass, executing each actual workflow setup block and
checking ordering, exported config, empty auth/helper state, permissions and
unmodified inherited credentials. All 158 tooling assertions, shell units, release
simulations, actionlint, perlcritic and Markdown checks passed locally. No new
native GitHub run or successful Docker Hub pull from a GitHub runner is claimed.

## Alpine 3.25 base update — 2026-12-16

Server and public client bases now use the maintainer-selected Alpine 3.25.0 index
`sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc`.
Its manifest includes AMD64 and ARM64. The acceptance derivative inherits the
public client. All four server/public-client no-cache builds passed. Current APK
updates advance `/etc/alpine-release` to 3.25.1; the initial image remains pinned
to the requested 3.25.0 digest. Tools observed: OpenSSH 10.6p2, rsync 3.5.2,
OpenSSL 3.5.10 and test-only Perl 5.44.0, without raising standalone Perl requirements.

ARM64 native validation passed: 94 tooling assertions, shell units, full shell
integration (four authentication modes, SFTP/SCP/rsync, RO/isolation, interruption
and resume, revocation/restart/host identity), public-client checks and transfers,
and 19 smoke checks with volume/bind storage (zero FAIL/SKIP/BLOCKED). Smoke took
136.64 seconds through cleanup. All four server/client scans reported zero
HIGH/CRITICAL vulnerabilities on the review date.

AMD64 emulated builds, 94 tooling assertions and public-client identity/tool checks
passed. The emulated AMD64 public client also passed live SCP/SFTP/rsync
interoperability against the native ARM64 server. Full AMD64 server integration
failed before its first transfer, including when using a native ARM64 client. Retained server logs show:

```text
ssh_sandbox_child: prctl(PR_SET_SECCOMP): Invalid argument [preauth]
```

This failure was observed under local AMD64 emulation on an ARM64 Docker Desktop
host; native AMD64 execution has not been verified for this base update. No seccomp
profile, OpenSSH sandbox, capability or production restriction was weakened to
make emulation pass. Run the existing native GitHub AMD64 matrix before publishing.

## Manual workflow Docker Hub authentication — 2026-12-16

Both supplied manual-full runs failed resolving the Alpine base before acceptance
started: three jobs reported Docker Hub 401 invalid credentials and one reported
429 too many failed login attempts. No transfer or security scenario ran in those
jobs. The logs do not reveal the runner's credential values or establish why its
authentication failed.

The manual workflow now uses a job-specific empty Docker configuration for public
pulls; GHCR credentials remain scoped separately inside the test client. Regression
fixtures reproduced inherited auth/helper configuration before the fix. All 18 new
assertions passed after isolation, covering local/published targets, test/build
failure status, cleanup, unchanged inherited config and preserved test arguments.
An anonymous Alpine manifest read with an isolated local config also succeeded.
A native GitHub rerun is still needed; this does not prove that runner IP throttling
or Docker Hub availability is resolved.

## Current APK updates without version locks — 2026-12-16

The two supplied CI logs failed before tests on AMD64 because the requested
BusyBox r32 revision was absent from its current APK index. A no-cache local
AMD64 build reproduced the solver failure. The inspected indexes offered
BusyBox 1.37.0-r34 on x86_64 and r32 on aarch64. The r31 shown in the solver error
was the preinstalled base package, not the current repository revision.

At the maintainer's request, both APK lock files were removed. Both client images
now upgrade inherited APKs and install current dependencies. Launcher and release
builds bypass Docker build cache; actual inventories/tool versions remain recorded.
A regression test failed before the launcher change and now verifies fresh APK
layers for both builds on macOS and Linux.

No-cache public-client and acceptance-image builds passed on ARM64 natively and
AMD64 under emulation. The 76 tooling assertions and shell unit tests passed on
both; release simulations passed in the AMD64 derivative. Both public clients
passed identity/home/argv/stdin checks and live SCP/SFTP/rsync interoperability,
shared-key access, output ownership and RO refusal against the local server.
Trivy found zero HIGH/CRITICAL vulnerabilities in either public client on this date.
Perltidy, perlcritic, Markdown lint and actionlint passed (with the existing
concurrency.queue compatibility exception). This does not claim a new native
GitHub AMD64 run or a fresh full/security acceptance suite.

## Local v1.0.0 candidate — 2026-12-16

Native ARM64 server and client builds passed. All 28 server and 31 client APK
versions/origin commits match the verified 0.3.0 source collection. The 74 tooling
assertions, shell unit and release simulation suites, public-client checks and
19 server smoke checks passed with zero failures. Smoke includes volume and bind
storage and took 135.47 seconds through cleanup. This does not claim that v1.0.0
GitHub publication/native AMD64 checks have already run.

## Published v0.3.0 security review — 2026-12-16

The published server passed 191 security-suite checks locally on native ARM64,
with zero failures, skips or blocked checks. Public server/client transfers from
the quick sheet and dated HIGH/CRITICAL scans also passed. Exact image digests,
SBOM/provenance inspection, scope and remaining v1 gates are recorded in the
[release review](../../docs/release.md#v1-readiness-review--2026-12-16).

## Shared public transfer client — 2026-12-16

The public Alpine client has 31 locked APKs, OpenSSH 10.3p1 and rsync 3.5.2.
It uses native su-exec to drop to configurable UID/GID without changing mounted
data. The acceptance derivative has 62 locked packages and verifies all inherited
versions. The base update also records current apk-tools/BusyBox/zlib revisions;
the transfer binary versions are unchanged.

Local ARM64-native validation passed: public-image identity/home/argument/stdin
checks, public SCP/SFTP/rsync interoperability and RO refusal, the existing full
shell integration, 74 quick assertions and 19 smoke results (zero failures).
The AMD64 public image built and passed its identity/tool and real interoperability
checks under emulation; native AMD64 validation belongs to CI and is not claimed.

Initial public interoperability failed an ownership assertion because the root
test container saw 0:0 for a file created by UID 13741 on Docker Desktop. The
corrected check verifies the client-side UID/GID and admits host-view calibration
only on Docker Desktop with an independently created private witness. Native Linux
still requires the exact numeric host-view ownership.

Release simulations passed for both allowlisted packages, including client token
scope, write destinations, exact-tag idempotence and digest-divergence refusal.
The immutable published-runtime path and rejection of moving references are covered
by launcher tests. Devel::Cover measured 99.0% statement coverage of that Perl test
file; this does not measure shell or live-transfer coverage. Trivy found zero
HIGH/CRITICAL vulnerabilities in the public client's 31 packages on this date.
Actionlint passed with the existing concurrency.queue exception. No GHCR client
publication, tag or native GitHub workflow execution was performed locally.

## Rsync refusal diagnostic correction — 2026-12-16

With the locked rsync 3.5.2/OpenSSH 10.3p1 client on macOS ARM64, repeating
RO-05-concurrent on one server reproduced missing refusal text at repetition 28
with bind storage and repetition 99 with named volumes. A DEBUG2 reproduction
failed at repetition 6: SSH received 104 bytes of extended data but did not forward
them before exiting. An additional storage snapshot assertion before checking the
refusal text confirmed that the RO data remained unchanged in that failure.

A temporary wrapper recorded 500 SIGUSR1 events across 100 successful repetitions
while allowing SSH to finish. Another experiment ignoring SIGUSR1 passed 100
repetitions. The integrated fix generates a disposable rsync-only SSH wrapper,
ignores SIGUSR1 and immediately execs the normal client. It preserves macOS routing,
strict refusal checks, concurrent writes and TERM cancellation. Server runtime and
security settings are unchanged.

The five new regression assertions exercise signal survival, refusal output,
arguments/stdin, exit status and TERM cancellation. All 64 quick assertions and the
shell unit and release simulation suites passed inside the locked client.
The integrated fix passed 100 RO-05-concurrent repetitions in each storage mode
(1,000 concurrent write attempts in total), with strict refusal and storage checks.
The five signal regression assertions also passed in the AMD64 client under
emulation; this is not native AMD64 runner validation.
The targeted acceptance selection (`RO-`, `RW-`, `MOUNT-`, `DATA-06`,
`DATA-11-rsync`, `OPS-03`, prerequisites and cleanup) finished with 108 PASS,
zero FAIL/SKIP/BLOCKED in 412.62 seconds. Both mount backends, interrupted
upload/download resumption and stopping the server during transfer passed.
Devel::Cover measured 94.8% statement coverage of the new Perl test file; this does
not measure SSH or shell coverage. Native GitHub AMD64/ARM64 validation remains
required; Docker Desktop routing and the host kernel differ from those runners.

## Locked client validation — 2026-12-16

Advanced strace workflow inputs, support script and its tests are removed. A
separate Alpine client image is now built from two pinned multiarchitecture base
digests and a complete 61-package APK lock. ARM64 and AMD64 builds both verified
their installed inventory against the same lock. Tools include rsync 3.5.2,
OpenSSH 10.3p1, Perl 5.42.3, OpenSSL 3.5.10 and Docker CLI 27.5.1.

Executed on Apple Silicon through the new Docker launcher:

- 59 quick assertions passed inside the locked client; the original V12 selection
  fixtures still pass. New launcher tests cover macOS/Linux routing, exact client
  image IDs, read-only source mounts, arguments, status propagation and rejection
  of remote Docker endpoints.
- Unit shell tests and all four release-policy/registry simulation scripts passed
  inside that same client. A real container returning status 17 was propagated as 17.
- Targeted RO-05-concurrent recipe: six entries passed, including prerequisites
  and cleanup, in 8.32 seconds.
- Smoke: 19 PASS, zero FAIL/SKIP/BLOCKED, in 134.62 seconds; both MOUNT backends
  passed. Its opt-in debug archive was generated in the output directory.
- Existing full Docker/OpenSSH/SFTP/SCP/rsync integration script passed using the
  locked client against the local server image.
- Perl syntax, default perlcritic, shell syntax, diff checks and actionlint passed
  (the pre-existing actionlint exception for `concurrency.queue` remains required).
- The new Perl launcher test was run with Devel::Cover (98.5% statement coverage
  for that test file); this does not measure shell launcher or live-test coverage.
  Markdown formatting was applied; markdownlint still reports MD013 long-line
  findings in literal examples and inherited prose, without other rule failures.

The first containerized smoke exposed the old client-OS-based Desktop detection.
It failed closed on the existing ownership calibration. Detection now queries the
daemon for bind tests regardless of the client's OS. The independent account-created
0600 witness and all account/observer permission checks are preserved; the rerun
passed. Server scripts and its Dockerfile were not changed.

CI, manual acceptance, release-normal and published-smoke now use the same locked
client launcher without Ubuntu client package installation. Native standalone Perl
remains available for deliberate compatibility checks; its old embedded Debian
client builder delegates to the new launcher. Client IDs and tool versions are
saved with reports. Docker Desktop routing is adapted only in the client image.

Limitations: no native GitHub rerun, native AMD64 execution or full 309-scenario
recipe has been performed for this change. AMD64 validation here is an emulated
build. A fixed userland does not fix host kernel, CPU or scheduling differences,
and the absence of future intermittent failures is not claimed. A historical APK
removed upstream makes a fresh locked build fail rather than changing versions.
The dedicated client was not published. No commit, tag or push was performed.

## Follow-up: zero-size assertion regression

The manual full run at commit `3fb5b15` reported the same five size-probe failures
on both native GitHub architectures (299 PASS, 5 FAIL, 1 optional SKIP). Removing
the original `check ($$)` prototype changed regex arguments to list context: a
successful capture of `0` became a false assertion. Restore the original scalar
context and retain a targeted perlcritic exemption explaining its purpose.

Local validation of this correction: 49 quick assertions passed; the real
`--filter '^(DATA-06|DATA-11)'` recipe on macOS ARM64 completed with **15 PASS**,
zero FAIL/SKIP/BLOCKED in 66.43 seconds, including cleanup. No full-suite or native
Linux rerun was performed. The Node.js warning in that old run came from
`upload-artifact@v4`; commit `09fbd56` already changes all three workflows to v7.

## Original integration validation

These results describe local validation of the integration prepared for 0.2.0, not a
published release or successful GitHub Actions run.

## Executed

- Imported source: V12 script and guide from `~/Downloads/tests-ssh-transferd/`.
- `perl -c` and perltidy output comparison passed; perlcritic's default profile passed.
- `prove tests/acceptance/t`: 43 assertions passed. Offline registry selections
  match V12 for smoke, normal, security, stress, full, big-file, preflight and
  filters. Full has 306 entries including cleanup; big-file has 309.
- Local image selection fixtures cover present/missing images, OS/architecture,
  explicit platform, argument conflicts, no target pull, no registry lookup,
  explicit inapplicability of IMG-02, offline listing and failed-from selection.
- `sh tests/release/policy.sh`, `transport.sh`, `index.sh`, and `promotion.sh`
  passed: SemVer ordering, late versions, exact-tag collisions/idempotence,
  ambiguous aliases, HTTP errors/absence, incomplete platform indexes, missing
  attestation predicates and digest divergence. All registry writes were fakes.
- Existing `tests/unit.sh`, shell syntax checks and `git diff --check` passed.
- Native macOS ARM64 smoke against `ssh-transferd:acceptance`: **19 PASS**, zero
  FAIL/SKIP/BLOCKED, 143.49 seconds. Both volume and bind MOUNT scenarios passed.
- Native macOS ARM64 smoke against GHCR `0.1.3`: **20 PASS**, zero
  FAIL/SKIP/BLOCKED, 139.05 seconds. This includes the registry index check;
  it does not mean that AMD64 tests executed locally.
- Built the Alpine server and verified that it contains no Perl package/binary,
  `/tests` or `/tools`. Its Dockerfile/COPY and `.dockerignore` are unchanged.
- The neighboring AGENTS updater in report mode with `--to 1.8.0` returned
  `Unchanged`, preserving the merged local instructions. It was never invoked
  with `--commit-push`; the neighboring repository was not changed.
- Devel::Cover ran the initial 40-assertion offline tests: harness statement
  coverage 23.5%, total coverage 22.5%. Live Docker smoke was not instrumented.
  This is limited setup/selection coverage, not coverage of all 309 scenarios.

## Limitations

- Native Linux launcher execution, native AMD64, full/normal/security/stress and
  large-file recipes were not executed here. The launcher retains V12's same
  host-daemon socket and argument forwarding; native CI is the next validation.
- GHCR publication was not run. Authentication, real alias promotion and live
  attestation verification require an explicitly approved publication later.
- Local actionlint predates `concurrency.queue`; validation passed with only its
  `unexpected key "queue"` diagnostic excluded. All other diagnostics were checked.
- Prettier ran on modified guides. markdownlint-cli2 reports only MD013 line
  length findings in inherited prose, tables and literal command examples;
  they were not mass-rewrapped or globally disabled.
- `.gitignore` is ignored by the maintainer's global ignore file. Its targeted
  acceptance exclusions exist locally but require `git add -f .gitignore` if
  they are to be included in a later authorized commit. No staging was performed.

## Decisions and residual risks

The actual Perl conventions v1.8.0 updater uses a leading version marker and a
three-way merge, not managed comment blocks. AGENTS preserves its generic text,
all repository-specific rules, and a local explanation limiting Perl to tests.
No Perl runtime dependency, security relaxation or production script change was made.

Release aliases use genuine SemVer ordering and paginated registry tag discovery.
Unknown alias version metadata blocks promotion rather than guessing. Exact tags
are checked before the candidate write and again before tagging. Rebuilds can
produce a different attested index and are deliberately refused if an exact tag
already names another digest. Queue serialization protects cooperating workflows;
external registry writers remain a race outside that lock. Attestation descriptor
checks are not cryptographic signatures. See the release guide for these limits.

## Manual commands

Run from the repository root on macOS with OpenSSH 9+, rsync 3.x and OpenSSL,
or Linux using the V12 automatic Debian 12 client when needed:

```sh
prove tests/acceptance/t
sh tests/release/policy.sh
sh tests/release/transport.sh
sh tests/release/index.sh
sh tests/release/promotion.sh
docker build -t ssh-transferd:local .
perl tests/acceptance/ssh-transferd-acceptance.pl --local-image ssh-transferd:local --suite smoke
perl tests/acceptance/ssh-transferd-acceptance.pl --tag 0.1.3 --suite smoke
perl tests/acceptance/ssh-transferd-acceptance.pl --local-image ssh-transferd:local --client auto --preflight-only
perl tests/acceptance/ssh-transferd-acceptance.pl --local-image ssh-transferd:local --previous-image ghcr.io/ssh-transferd/ssh-transferd:0.1.3 --suite full --max-size-mib 256 --archive-log
```
