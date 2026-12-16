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
docker build -t ssh-transferd:local .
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

## Locked test client

All CI and release acceptance commands use the dedicated Alpine test client through
`tests/acceptance/run.sh` or `client.sh`. The base image digests and complete APK
lock are versioned in `tests/acceptance/client/`; native Ubuntu client installation
and the advanced strace workflow have been removed. See the acceptance guide for
rebuilding, package availability limits and Docker Desktop routing. The public
OpenSSH/rsync image is built first from `clients/openssh-client/`; the test image
derives from it and verifies all inherited package versions. The production
server image never copies the client tools or tests.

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
