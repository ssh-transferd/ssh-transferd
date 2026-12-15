# Acceptance integration results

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
