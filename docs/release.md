# Release process

Server publication remains manual through **Manual release candidate**. Ordinary pushes
and pull requests only test local images. No GitHub release is created by this workflow.

1. Review native AMD64/ARM64 CI, license notices and source distribution obligations.
2. Create and push an approved `vX.Y.Z` Git tag separately. Select it in the manual
   workflow and explicitly enable `approved`. SemVer prereleases are supported;
   `+build` metadata is rejected because Docker tags cannot represent it without
   transformation and possible collisions. Numeric prerelease identifiers cannot
   have leading zeros. Image tags must fit the 128-character Docker limit.
3. Native runners build the tagged checkout and run `normal` acceptance before any
   publication. Those local images are distinct from the subsequent multiarch build.
4. The authorized publication job snapshots the registry, builds one multiarch
   candidate by digest with provenance and SBOM, checks its index/attestation
   descriptors and promotes references to that same index. No staging tag is used.
5. The workflow verifies promoted digests and protected aliases, then runs smoke
   against the exact published digest on both native architectures.

## Exact tags and moving aliases

| Git tag          | Exact image tag | Eligible aliases |
| ---------------- | --------------- | ---------------- |
| `v0.1.3`         | `0.1.3`         | `0.1`, `latest`  |
| `v0.1.4-alpha.1` | `0.1.4-alpha.1` | `dev`            |
| `v0.1.4-beta.1`  | `0.1.4-beta.1`  | `dev`            |
| `v0.1.4-rc.1`    | `0.1.4-rc.1`    | `dev`            |
| `v0.1.4`         | `0.1.4`         | `0.1`, `latest`  |
| `v0.2.0`         | `0.2.0`         | `0.2`, `latest`  |

These are policy examples, not evidence that these aliases already exist.
`latest` tracks the highest stable version, each `major.minor` alias tracks the
highest stable patch in that series, and `dev` tracks the highest prerelease.
Comparison follows SemVer, including `rc.10 > rc.2`. An older release published
late gets its exact tag without regressing newer aliases. A stable release never
changes `dev`; a prerelease never changes stable aliases. No `major` alias is added.

The workflow never overwrites an exact tag. If it already exists, its digest must
match the candidate; an identical candidate can repair eligible aliases without
rewriting the exact tag. A rebuild may have a different index digest, especially
with fresh attestations: that is an intentional refusal, not permission to replace
an existing release. Missing candidate information, authentication/network errors,
unverifiable alias version metadata and ambiguous registry responses fail closed.
Existing aliases require an index version annotation tied to an exact tag with the
same digest; legacy aliases without that evidence require maintainer review.

All package writes share the `ghcr-ssh-transferd-package-writes` concurrency group,
with `cancel-in-progress: false` and `queue: max` (up to 100 pending requests).
Alias correctness does not depend on execution order. Beyond GitHub's queue limit,
requests may be canceled and must be submitted again by the maintainer. External
writers do not share this lock: read/check/write protection is not atomic registry
immutability. Do not introduce another writer without sharing the same group.

The initial workflow had no build cache, signing step or post-publication checks.
Provenance and SBOM remain enabled. The verifier checks the BuildKit index's two
runtime platforms and platform-linked attestation manifests carrying SPDX/SLSA
predicate descriptors; it is not cryptographic signature verification. Unknown
attestation layouts fail rather than being silently accepted. No signatures are
invented or registry permissions changed. Failures never trigger automatic deletion,
rollback, or publication of a replacement release.

## Acceptance and development

See [acceptance tooling](../tests/acceptance/README.md). Run locally:

```sh
docker build --pull --no-cache -t ssh-transferd:local .
tests/acceptance/run.sh --local-image ssh-transferd:local --suite smoke
tests/acceptance/run.sh --tag 0.1.3 --suite smoke
tests/acceptance/run.sh --local-image ssh-transferd:local --previous-image ghcr.io/ssh-transferd/ssh-transferd:0.1.3 --suite full --max-size-mib 256 --archive-log
prove tests/acceptance/t
sh tests/release/policy.sh
sh tests/release/transport.sh
```

The **Manual full acceptance** workflow supports local builds or published references
and one selected storage backend; both MOUNT scenarios already exercise volume and
bind. CI uploads selected reports, client image/tool identities and refusal diagnostics
for seven days. Ordinary runs exclude archives; the manual debug option explicitly
adds the harness's diagnostic archive. Whole run directories and credentials are
never uploaded. Review diagnostics before sharing.

## Debug an intermittent acceptance failure

In GitHub Actions, start a new **Manual full acceptance** run on the branch
containing the workflow changes. Set `image` to `local`, `storage` to `volume`,
`filter` to `^RO-05-concurrent$`, and enable `debug`. The harness selects the
scenario and its prerequisites, retaining the five concurrent writes and existing
pacing. An empty filter still runs full acceptance; debug defaults to off.

Download the `debug-ubuntu-24.04-arm` and `debug-ubuntu-24.04` artifacts after the
run, including failed runs. They contain the harness diagnostic archive: command
logs, stdout/stderr, server logs and reports, excluding stdin dumps and secret
fixture directories. Inspect archives before sharing because diagnostic logs may
still contain sensitive information. Retention is seven days. Compare a failed
run with a successful run using the same inputs and revision. No retry or extra
latency is introduced by this workflow option.

## Docker Hub authentication failures before acceptance

If `docker build` fails resolving `alpine` with `401 Unauthorized` or
`429 too many failed login attempts`, acceptance has not started. This is registry
authentication failure, not a transfer/security scenario failure. The runner's
Docker Hub credentials can affect public pulls even though the workflow does not
perform a Docker Hub login.

Every Docker job in CI, manual full acceptance and both release workflows now
starts with **Isolate Docker registry configuration**, immediately after checkout
and before builds or registry logins. It creates an empty private configuration
under `RUNNER_TEMP` and writes `DOCKER_CONFIG` to `GITHUB_ENV` for subsequent steps.
Public base-image pulls therefore do not inherit runner credentials or helpers.
Explicit `docker/login-action` steps still authenticate only to GHCR using this
job-scoped configuration. The step is inline, so published-client checks can still
check out older tags without needing a new helper file in that tag.

GitHub clears `RUNNER_TEMP` at job boundaries, subject to file ownership; see the
[runner variable reference](https://docs.github.com/en/actions/reference/workflows-and-actions/variables).
The manual full wrapper also keeps its step-private configuration and exit cleanup.
These settings target GitHub's local default Docker daemon; developer Docker
Desktop contexts/configuration are unchanged.

GHCR authentication remains inside the test client with a separate temporary
configuration and the read-only repository token. Do not use a GitHub token as a
Docker Hub credential. Anonymous Docker Hub limits and registry outages can still
prevent downloads; the wrapper does not mask those failures or retry failed tests.

## Shared Alpine test client

Maintainer decision, 2026-12-16: current stable-Alpine security updates take
priority over APK revision parity between architectures. Do not reintroduce APK
version locks or downgrade one architecture to match another.

All CI and release acceptance commands use the dedicated Alpine test client through
`tests/acceptance/run.sh` or `client.sh`. APK versions are not locked: fresh builds
upgrade inherited packages and install current dependencies from the selected
stable Alpine branch. The launchers and release builds bypass Docker build cache.
Base image digests remain explicit, and actual inventories, tool versions and image
IDs are recorded. See the acceptance guide for rebuilding and Docker Desktop routing.
The public OpenSSH/rsync image is built first from `clients/openssh-client/`; the test
image derives from it and can upgrade its inherited APKs. The production server
image never copies the client tools or tests.

## Manual client release

The separate **Manual client release** workflow publishes
`ghcr.io/ssh-transferd/openssh-client` from this same repository. It requires an
approved existing SemVer tag containing the client sources and tests; older tags
without these files cannot publish a client. No push or tag triggers publication.
Its version is selected from that Git tag, using the same exact-tag and alias
rules as the server package, independently of server publication.

Native AMD64 and ARM64 jobs build the tagged client/server, verify non-root
execution and UID/GID handling, and run public-client interoperability and server
smoke before publication. The publication job selects the allowlisted client
package through `GHCR_PACKAGE`, uses the repository token, and shares the existing
registry-write concurrency group. Server publication explicitly selects the
server package. No namespace can be supplied arbitrarily to these helpers.

After promotion, native jobs pull the exact published client digest, check the
user-facing image and derive the acceptance client from that same immutable
reference for server smoke checks. Registry visibility is not changed by the
workflow. Verify public availability and source/license obligations as part of
the maintainer release process; SBOM/provenance do not replace that review.

See [client usage and the shared runtime](client-container.md) for credentials,
host ownership and the `ACCEPTANCE_TRANSFER_IMAGE` digest override. The public
client needs no Docker socket; only its test derivative requires Docker access.

## Weekly dependency watch

**Weekly dependency watch** runs every Monday at **06:17 UTC** and can also be
started with **Run workflow**. Scheduled runs use the default branch and may be
delayed by GitHub; the workflow must be pushed to that branch before scheduling
starts. See [GitHub schedule behavior](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule).

It checks official release metadata for Alpine, portable OpenSSH, rsync, BusyBox
and OpenSSL. It reports the latest upstream release archives (excluding prerelease
names/signatures), the latest Alpine patch in each pinned base branch, the latest
stable Alpine branch, and available critical APK versions from `main` for both
x86_64/AMD64 and aarch64/ARM64. It queries both the configured branch(es) and the
latest stable branch when different. Architecture-specific APK revisions are
reported separately, not required to match. Alpine release detection does not
check whether a matching Docker tag/digest has been published.

Read the job summary or download `dependency-watch-<run-id>` (JSON, Markdown and
raw source metadata, retained 90 days). New available versions are informational
and do not fail the job. Download errors, invalid metadata, missing critical
packages or unrecognized upstream listings fail explicitly instead of claiming
nothing has changed. Reports are snapshots; earlier runs provide the history.

This is available-version monitoring, not a CVE audit or inspection of deployed
images. Alpine can backport security fixes or maintain an older upstream branch,
so a different latest upstream version is not proof of vulnerability. The pinned
base is the initial image: `apk upgrade` can already have installed a newer patch
revision. Continue to review the actual release SBOM/inventories and Trivy results.

The job only downloads metadata over HTTPS using curl/jq/tar; it does not use
Docker or Docker Hub authentication. It has read-only repository permissions and
never changes project sources, opens issues/PRs, creates tags, publishes images
or deploys.
Source parsing and report behavior have offline fixture tests in the normal CI.

To inspect a report locally (requires curl, jq, tar and standard shell tools):

```sh
watch_parent=$(mktemp -d)
sh tools/maintenance/check-updates.sh "$watch_parent/report"
cat "$watch_parent/report/report.md"
```

The output directory must be new to avoid confusing a failed collection with a
stale successful report. Base pins are read from the current server and public
client Dockerfiles. The collector does not execute upstream code or APKBUILDs.

## v1 readiness review — 2026-12-16

The maintainer reports successful server and client release workflows for v0.3.0.
The public workflow summaries were subsequently checked and both report Success:
[server release](https://github.com/ssh-transferd/ssh-transferd/actions/runs/49854507920)
and [client release](https://github.com/ssh-transferd/ssh-transferd/actions/runs/49859599386).
Their acceptance and published-smoke matrices each completed two jobs. Job logs
and authenticated artifact downloads were not accessed; local checks below are
separate evidence. Preserve authenticated reports before artifact retention expires.

Local verification of the public `latest` references resolved these indexes:

| Package                        | Published index digest                                                    |
| ------------------------------ | ------------------------------------------------------------------------- |
| `ssh-transferd/ssh-transferd`  | `sha256:3f5f3210c43cba4c841e2ae0cbb2ba6daa8a0978468ff8a0f846b81ef82ff6d8` |
| `ssh-transferd/openssh-client` | `sha256:fd9b5b24136e48a4842ae1936e03481aaa03290dcb4c20c639f4af0b0696e152` |

Both indexes advertise Linux AMD64 and ARM64 plus platform-linked attestation
manifests. The retrieved SPDX 2.3 payloads include 29 package records for the server and
32 for the client on each architecture (including an image record). All installed
ARM64 APK name/version pairs occur in both corresponding architecture SBOMs.
The retrieved SLSA payloads declare revision
`fb3e03f43a8ec2dbedbb470da989b34624c74d2d` and version `0.3.0` for both
architectures of both packages. This is payload consistency inspection, not
cryptographic signature verification or independent proof of build identity. Local ARM64 image sizes are 27,946,323 bytes
(server) and 24,089,662 bytes (client), uncompressed Docker image size, excluding
per-user jail growth. Trivy scans of these exact references found zero
HIGH/CRITICAL vulnerabilities on the review date, with unfixed findings included.
This is a dated scan, not a guarantee of absence of vulnerabilities.

Published-server security acceptance completed locally on native ARM64 using the
exact server index above: **191 PASS, zero FAIL/SKIP/BLOCKED**, including all four
authentication modes, shared keys and revocation, RO mutation attempts, concurrent
writes, isolation, inaccessible secrets, shell/PTY/forwarding refusals, symlink
confinement, restart and host-key persistence. Runtime was 708.46 seconds including
493.86 seconds of existing pacing waits. This was the `security` suite with named
volumes, not a new native AMD64 run or the full stress/performance suite.

The published-image [quick sheet](../QUICKSHEET.md) was executed successfully on
macOS/Docker Desktop ARM64: fresh key, named data and host-key volumes, trusted
host-key retrieval, modern SCP upload/download, SFTP listing, rsync upload/download,
byte comparisons and container stop/start. Test resources were disposable.

### Stable release gate

Before declaring v1.0.0, complete these concrete records:

- Preserve native workflow links/results for both images and both architectures.
- Review the supplied security findings and their recorded dispositions in the
  [security model](security.md). No independent audit certification is claimed.
- Confirm project attribution. The supported-version policy is recorded in
  `SECURITY.md`: fixes target the latest stable 1.x server/client releases only.
- Private vulnerability reporting and notification delivery were confirmed by the
  maintainer on 2026-12-16; preserve this channel and retest after changes.
  See [GitHub instructions](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository).
- Provide corresponding-source distribution records for **both** images and
  **both** architectures, as described in [NOTICE](../NOTICE.md).
- Preserve the inspected SBOM/provenance payloads with the release evidence.
- Only then update version references and supported-release documentation, tag the
  approved v1.0.0 commit, run both manual image publishers, and create the GitHub
  release manually with the evidence and source archives attached.

No v1 tag, release, registry publication or GitHub setting change is performed by
this review. Existing 0.3.0 exact image tags remain immutable.

### Readiness decision

**GO to prepare v1.0.0 for maintainer publication.** The current runtime behavior
has passed the recorded local checks and the public native release workflow
summaries are successful. The supplied security review has recorded dispositions;
no untested server hardening change was introduced. The latest-stable-1.x support
policy and private security-report channel are documented and notification receipt
was confirmed by the maintainer.

Existing project attribution (`2026 ssh-transferd contributors`), repository name
and GHCR namespaces are retained as already established by LICENSE and the
published packages; no ownership reassignment or new copyright claim is made.
The complete 0.3.0 component source mapping is available in
[source-record.json](releases/0.3.0/source-record.json). All 173 checksum-listed
source files and 22 recipe origins have been collected and verified locally.

The remaining steps are release operations, not claims that unpublished v1 images
have already passed: update the version references/changelog, review and commit
the candidate, create the approved tag, run both manual native publishers, verify
the exact v1 inventories against the source collection, and publish the GitHub
release manually with the appropriate source/evidence assets and checksums.
Refresh the source collection for any changed packages and include the actual v1
project source. Do not silently relabel 0.3.0 evidence as v1 execution results.

No release operation is performed automatically by this readiness decision.

### v1.0.0 local candidate checks — 2026-12-16

The source version references and Compose examples have been updated to 1.0.0.
Local native ARM64 server and client images built successfully. All 28 server and
31 client APK names, versions, origins and aports commits match the verified 0.3.0
source collection. The 74 tooling assertions, shell unit tests and release policy,
transport, package and promotion simulations passed. Public-client tool, non-root,
UID/GID, home, stdin, argument and exit-status checks also passed. The local
server smoke suite passed **19 checks, zero FAIL/SKIP/BLOCKED**, including named
volumes and bind mounts (135.47 seconds through cleanup).

These are local candidate checks, separate from the published 0.3.0 records above.
The v1 Git tag does not publish images: run both approved manual publishers with
`v1.0.0`, verify their exact published inventories and attach the matching component
sources and actual v1 project source to the manually created GitHub release.
