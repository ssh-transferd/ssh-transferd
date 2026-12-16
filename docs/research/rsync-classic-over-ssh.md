# Classic rsync over SSH — recorded NO-GO decision

Decision date: 2026-12-16. Baseline studied: v0.2.8.

## 1. Decision and rationale

**NO-GO: do not add classic rsync over SSH.** The maintainer has closed this
exploration. No evaluated solution has demonstrated sufficient security,
compatibility and performance under the project's runtime and maintenance
constraints. Keep SFTP, modern SCP and rsync daemon over SSH unchanged.

`rrsync` and a Python runtime are excluded. Their experimental images,
dispatchers, build recipes and dependent test drivers have been removed.
Historical measurements and test results remain below as evidence, not as
instructions or approval to adopt those components. Python and rrsync were never
added to production.

A custom shell parser is rejected. The retained compiled parsing probe cannot
execute commands and is not an rsync authorization implementation. Its small
size and successful syntax tests do not establish safe classic-rsync support.

Reasons include options received after SSH dispatch, unproven path/link-race
policy, client compatibility gaps, changed path/symlink semantics, and the
measured cost of the Python reference. This is a project-specific decision based
on insufficient assurance and unacceptable tradeoffs, not a claim that Python,
rrsync or classic rsync are universally insecure or slow.

The durable project policy is also recorded in [the roadmap](../../ROADMAP.md).
Do not implement the feature, resume research or introduce a fallback dependency
without an explicit maintainer decision to reopen this topic. There is no
planned production implementation or release associated with this research.

Sections 2–10 describe historical experiments. References to a prototype or
supported operation there do not describe the released ssh-transferd product.

## 2. Current implementation and enforced boundaries

Reviewed the production Dockerfile, all scripts,
architecture/security/configuration and usage docs, roadmap/notices, test result
records, unit/chroot/integration tests, acceptance harness and CI architecture
matrix. The working tree initially contained only the preceding research
additions. Production sources remain untouched.

| Guarantee                    | Actual enforcement                                                      | Qualification                                                        |
| ---------------------------- | ----------------------------------------------------------------------- | -------------------------------------------------------------------- |
| Authentication               | OpenSSH Match rules; four native auth modes                             | Before chroot; no rsync identity database                            |
| Same key on several accounts | Per-user authorized-key files                                           | Distinct UID/GID and storage remain independent                      |
| Filesystem boundary          | OpenSSH `/jails/%u`, non-root sessions                                  | Jail boundary, not universal `/data` boundary                        |
| Customer-data RO             | Startup verifies Docker RO mount; SFTP `-R`; daemon RO config           | Classic must retain mount protection and add protocol policy         |
| Runtime integrity            | Root-owned jail/runtime, no user write bits                             | `/dev/null` is intentionally writable; not customer storage          |
| Secret isolation             | Host private keys, hashes, authorization and global config outside jail | Jail passwd/group and runtime libraries are public synthetic content |
| No commands/shell            | Exact forced dispatcher branches                                        | Classic necessarily enlarges this authorization surface              |
| No forwarding/PTY/root       | Native SSH configuration                                                | No changes made by the experiment                                    |
| Storage ownership            | Startup checks mounts; never initializes customer data                  | Test fixture setup deliberately initializes only disposable storage  |
| No exposed rsync daemon      | Per-session daemon over SSH only                                        | No port 873 or extra port needed                                     |

SFTP starts at `/data`, but reads elsewhere inside the jail are possible. Daemon
module access is narrower: `/data` plus daemon path validation/munging. A
classic process does not inherit daemon settings merely because it is rsync.
Separate user mounts are isolated; intentional shared backing data/hard links
are operator-trusted exceptions, not bugs to “repair.”

## 3. Exact versions and sources

The server is actually rsync **3.5.2-r1**, OpenSSH from the baseline image. The
Alpine rrsync package is **3.5.2-r1**, depending on `rsync` and `python3`; the
installed Python is **3.14.11-r0**. Its original script SHA-256 is recorded in
`experiments/rsync-classic/results/metadata/rrsync.txt`.

Authoritative inspected source: the official 3.5.2 tarball. Its SHA-512 matches
Alpine’s APKBUILD and is recorded in `source-sha512.txt`. The installed rrsync
script was byte-for-byte identical to `support/rrsync` extracted from that
archive before the experimental shebang adjustment. Do not rely on line numbers
in a generic latest manual or GitHub tag as a substitute for this verified
archive: the fetched GitHub-tag text differed from the archive during this
investigation.

References:

- [Official 3.5.2 source archive](https://download.samba.org/pub/rsync/rsync-3.5.2.tar.gz)
- [Alpine 3.24 rsync build recipe](https://github.com/alpinelinux/aports/blob/3.24-stable/main/rsync/APKBUILD)
- [rsync manual](https://rsync.samba.org/ftp/rsync/rsync.1.html)
- [rrsync manual](https://rsync.samba.org/ftp/rsync/rrsync.1.html)
- [rsyncd.conf manual](https://rsync.samba.org/ftp/rsync/rsyncd.conf.5.html)

Alpine builds ACL/xattr support, links external popt and disables OpenSSL. Its
recipe lists account-default, test portability and symlink-chmod patches, rather
than an alternative restricted-command parser. The source NEWS documents recent
security fixes, including restricted-rsync and path-resolution changes; use
exact package provenance when updating rather than assuming old rrsync behavior
remains.

## 4. Classic protocol and actual commands

The client builds a remote server command. The receiver uses `--server`; a
remote source additionally uses `--sender`. Short bundles contain user settings
and internal protocol flags. They are not a safe list of the original user
switches.

Real 3.5.2 transport captures for archive upload/download include:

```text
rsync --server -vlogDtpre.iLsfxCIvu . /data/
rsync --server --sender -vlogDtpre.iLsfxCIvu . /data/
```

Separate real SSH sessions captured these original commands for a destination
containing a space, using the harness’s default `-rt`:

```text
normal:   rsync --server -tre.iLsfxCIvu . /data/a\ b
-s:       rsync --server -stre.iLsfxCIvu
old-args: rsync --server -tre.iLsfxCIvu . /data/a b
```

Transport argv and `SSH_ORIGINAL_COMMAND` are different observations. The first
capture script never connects, exits deliberately and is not a transfer test.
The second capture image prints the original SSH command then aborts
deliberately; its three PASS results mean capture assertions passed, not
transfers succeeded.

In the verified archive, `main.c` calls `server_options`, spawns the transport
and calls `send_protected_args`. Server startup reads protected arguments from
stdin and parses them again. Thus a wrapper cannot authorize all `-s` behavior
from the SSH command. Filter rules and file-list contents can also influence
later opens. The installed rrsync adds native `--confine-root` to bound
auxiliary paths and merge-file reads; argv validation alone is insufficient even
when `-s` is refused.

Client-side `RSYNC_RSH`, `RSYNC_PROTECT_ARGS`, `RSYNC_OLD_ARGS` and
`RSYNC_ICONV` can change command construction. A future validator must
handle/refuse the resulting wire requests, not trust the client’s claimed
configuration. SSH user environment remains disabled. Server executable and
environment must remain operator-selected.

No captured command is evaluated, run through a client-text shell or used to
select an executable. The reference uses upstream rrsync’s fixed
`/usr/bin/rsync` execution.

## 5. Alternatives and weighted decision matrix

Scores are evidence-informed engineering judgments, not security certification.
Weights: security 35%, client compatibility 25%, maintenance/upstream alignment
15%, runtime simplicity 10%, footprint 5%, portability 5%, implementation
simplicity 5%. Weighted totals are on a 0–5 scale. Mandatory invariants are a
separate hard gate.

| Candidate                       | Security | Compatibility | Maintenance | Runtime | Footprint | Portability | Simplicity | Total | Gate                                                 |
| ------------------------------- | -------: | ------------: | ----------: | ------: | --------: | ----------: | ---------: | ----: | ---------------------------------------------------- |
| A: upstream rrsync              |        3 |             3 |           4 |       1 |         1 |           4 |          3 |  2.90 | Reject under unchanged no-Python constraint          |
| B: custom POSIX parser          |        1 |             1 |           1 |       5 |         5 |           5 |          1 |  1.80 | No demonstrated safe compatible implementation       |
| C: compiled validator           |        2 |             3 |           2 |       4 |         4 |           4 |          1 |  2.60 | Unproven; no production GO                           |
| D: minimal validation plus jail |        2 |             4 |           3 |       5 |         5 |           5 |          3 |  3.30 | Unproven option/protocol authorization               |
| E: native mechanisms alone      |        0 |             0 |           0 |       0 |         0 |           0 |          0 |  0.00 | No standalone command-admission mechanism identified |

A has the strongest reusable reference implementation, but Python, argument
restrictions and locking depart from the desired transparent minimal runtime. It
validates paths and option tables, forces RO by refusing receiver requests and
delete/removal options, supports munging, and executes a fixed binary without a
shell. `-absolute` supports absolute paths under the restricted directory. No
separate per-key credential policy is needed: dispatch after OpenSSH can use the
existing per-user marker. It is not a drop-in transparent directory mapping.

B is not mathematically impossible in POSIX shell; it is rejected as the project
approach because safe tokenization, glob semantics, versioned option tables,
auxiliary paths and protocol policy would be a substantial custom security
parser. BusyBox provides no ready-made rsync-aware validator. Shell evaluation,
uncontrolled splitting/globbing or prefix authorization would violate
requirements outright.

For C, Rust offers memory safety and small musl/static deployment without a GC;
Go offers memory safety and straightforward static cross-compilation, with a
larger runtime; C integrates naturally with musl but adds manual memory-safety
risk. The Go direction now has a measured **parsing-only** prototype. It imports
the maintained `mvdan.cc/sh/v3/syntax` AST parser at v3.14.1 (BSD-3-Clause), but
neither its interpreter nor a process-execution package. It rejects active shell
syntax and expansions, bounds input to 16 KiB, and prints shell words without
decoding them into executable argv. It does not authorize rsync options, process
the wire protocol or enforce paths. Even `-s` can pass this grammar probe: never
deploy it as a forced command. C and Rust remain qualitative alternatives, not
measured implementations.

Tests passed on macOS and in the Docker build stage, with 65.0% statement
coverage (including the untested CLI paths in the denominator). A 30-second fuzz
run completed 15,614 executions without a reported failure; that is not a
security audit. Both Linux binaries ran in Alpine under UID/GID 10001, read-only
rootfs and no capabilities: ARM64 native and AMD64 under emulation. Native AMD64
remains open.

Reusable parser leads:
[shell-words](https://docs.rs/shell-words/latest/shell_words/fn.split.html)
limits expansion to quote removal but treats operators differently from a full
shell; [mvdan syntax](https://pkg.go.dev/mvdan.cc/sh/v3/syntax) parses shell
syntax as an AST. Neither supplies rsync option security policy. No general
interpreter or expansion evaluator should be linked into the dispatch path.
Verify exact versions, licenses and maintenance before production adoption. The
Go module pins the experimental dependency and checksums; no upstream source is
vendored here.

D correctly recognizes that most jail files are nonsecret and root-owned.
However, permission confinement does not authorize arbitrary modes, auxiliary
opens, protocol-supplied arguments, device operations or RO sender-side
deletion. Chroot alone is not proof of equivalent restrictions. No
client-controlled command may run merely because its prefix looks like rsync.

In particular, rsync daemon configuration supports transfer-exec hooks. A
generic fixed-binary launcher must not let clients select daemon mode and upload
their own configuration: executing a fixed binary does not prove that the binary
cannot execute commands. This is a source-derived risk, not an exploited
baseline flaw; the existing exact daemon branch fixes its config path and
remains unchanged.

E includes rsync 3.5.2’s `--confine-root` and `--drop-D`. The former bounds
option and file-list-derived paths but does not replace validation of explicit
source roots; `/` confinement is a no-op. The latter avoids device/special
creation while preserving file-list framing for `-a`. They complement a wrapper,
not replace one. A daemon already has its module boundary. No supported
classic-to-daemon command rewrite was demonstrated; the different initialization
exchanges forbid assuming string rewriting is sufficient. No rsync fork or patch
is proposed.

## 6. Paths and cross-protocol semantics

Baseline account home remains `/`; nothing has been changed in production. The
reference rrsync changes into its restricted `/data` and rebases paths.

| Destination     | Reference outcome | Source-derived target meaning |
| --------------- | ----------------- | ----------------------------- |
| `/data/`        | Upload exit 0     | `/data/`                      |
| `/data/subdir/` | Upload exit 0     | `/data/subdir/`               |
| `data/`         | Upload exit 0     | `/data/data/`                 |
| `data/subdir/`  | Upload exit 0     | `/data/data/subdir/`          |
| `.`             | Upload exit 0     | `/data/`                      |
| empty           | Upload exit 0     | `/data/`                      |
| `/`             | Upload exit 0     | Restricted root `/data/`      |

The path cases are observations, not declarations of desirable policy. A natural
classic session at existing home `/` would instead resolve `data/` to `/data/`
and `.` to `/`. The reference therefore silently changes meanings if adopted
as-is. Future implementation should preserve existing home-relative semantics by
default; any deliberate `/data`-only policy or compatibility alias needs
explicit approval. A stricter classic policy can be safe but must not be
presented as identical to SFTP.

Plain bytes interoperate in all six requested directions. Hard-link
relationships survived an explicit `-H` tree round trip. Archive/ACL/xattr
switch acceptance on a plain file does not prove complete ownership, ACL or
extended-attribute preservation. Unprivileged `-a` also cannot promise arbitrary
owners, groups or device creation. A subsequent metadata test used a real named
ACL entry (`user:12034:r--`) and a `user.experimental` xattr. Both were asserted
on the server and after a classic `-AX --numeric-ids` round trip. This is Linux
filesystem evidence, not proof of cross-filesystem or macOS ACL portability.

With forced munging, a classic-created relative symlink is stored with
`/rsyncd-munged/` prefix. Daemon download unmunges it correctly; SFTP
dereferencing fails, as expected. Thus byte interoperability does not imply link
transparency. Removing munging globally is outside scope and would change
current safety policy. SFTP-created relative and absolute links were
subsequently downloaded as link values through classic rsync; `-L` dereference
was rejected by the reference. Malicious link races and every direction of link
transformation still need a larger dedicated matrix before approval.

A differential protocol-filter experiment used two distinct synthetic exclusion
files: one inside `/data`, one in its jail-root parent. The inside rule applied.
The outside rule did not affect the data-restricted reference, but did affect a
separate jail-root reference, causing that variant to fail the data-only
assertion as intended. This is a controlled observation of protocol-supplied
policy, not a server-secret leak or a baseline vulnerability. The variants
change both wrapper restriction and native confinement, so this is not an
isolated proof of every native syscall defense. An earlier `/etc` test was
inconclusive because that directory was not an ancestor searched by the
per-directory merge mechanism.

## 7. Methodology and actual results

All server tests used disposable local containers, generated accounts, random
passwords/hashes, fresh keys and storage, unique localhost ports and strict
host-key verification. The real acceptance harness supplies authenticated
controls, checksum comparison, snapshots, timeouts, process-group cancellation
and cleanup. Production test code was read and copied at runtime, never edited.
Experimental cases are inserted in that private copy. Fixture initialization is
not production behavior.

Selected expurgated JSON reports and metadata are retained under
`experiments/rsync-classic/results/`. Full private run directories are not
copied. Image IDs, exact client source hashes and package versions are recorded.
The base image ID begins `4ade823c`; the measured reference ID begins
`cf05ee74`. Later routing-only image changes have distinct IDs in their own
result reports. All transfer/server executions here are native ARM64. The
parsing-only probe also ran under AMD64 emulation, clearly separated from native
server validation.

| Run                                  | Actual total    | Interpretation                                                                       |
| ------------------------------------ | --------------- | ------------------------------------------------------------------------------------ |
| 3.5.2 reference selection            | 47 PASS, 3 FAIL | New partial dir incompatible; two assertions needed triage                           |
| Additional state/security selection  | 11 PASS, 3 FAIL | Default concurrent lock plus two test assumptions                                    |
| Corrected focused security selection | 8 PASS          | Traversal, runtime integrity, command policy, independent RO mount                   |
| Lifecycle/resume                     | 7 PASS          | Real interrupted transfer/delta reuse, revocation, restart, identity                 |
| Original-command capture             | 8 PASS          | Three captures plus setup/cleanup; no successful transfer claim                      |
| No-lock concurrent variant           | 6 PASS          | Five overlapping 1 MiB uploads                                                       |
| Source-built Linux rsync 3.4.1       | 39 PASS, 1 FAIL | Same new-partial-dir limitation                                                      |
| Source-built Linux rsync 3.2.7       | 39 PASS, 1 FAIL | Same new-partial-dir limitation                                                      |
| macOS native openrsync               | 8 PASS, 1 FAIL  | Remote filename containing space failed                                              |
| macOS native Homebrew 3.5.2          | 12 PASS         | Auth, archive, tree/filter/delete/dry-run, six cross-protocol directions, space name |

The existing smoke selection passed on the final experimental gate: 19 PASS,
including both mount backends, SFTP/SCP/daemon and shell denial. The additional
transfer/memory observation selection finished with 6 PASS.

Additional focused runs completed:

- Multiple sources, wildcard listing/pull and SFTP-origin links: 7 PASS.
- Nontrivial ACL and user-xattr state: 6 PASS using a separate tools-only
  client.
- RO sender-side removal and native password rotation: 7 PASS.
- Inplace inode preservation and append-verify repair of a different prefix: 6
  PASS; resulting bytes matched the new source.
- Parent merge-file confinement: 6 PASS in the data reference; 5 PASS/1 FAIL in
  the deliberately wider jail-root control, where the data-only expectation is
  intentionally not met.
- Immutable GHCR baseline preflight: 4 PASS using digest
  `sha256:966106f8060917ff55d20cf32e28dff48cfac27fb9304ee47070307e762cf52f`.
  This verifies registry selection and image resolution only. That published
  baseline has no classic feature; no unpublished candidate is claimed tested in
  GHCR, and no experimental image was published.

Totals include prerequisites and cleanup. A negative/security PASS is not
feature support; a path-observation PASS only means a valid observation was
collected. The Linux legacy clients were built from upstream releases with
optional compression libraries disabled; these are representative versions, not
exact Ubuntu/Debian vendor builds. macOS openrsync identifies as protocol
29/2.6.9-compatible, not an upstream 2.6.9 binary. NAS, backup and GUI products
remain untested.

Failure triage is preserved rather than hidden:

- An initial image lacked execute permission on its new gate; that setup run was
  invalid and is excluded from successful evidence.
- The first traversal assertion did not recognize rrsync’s explicit `..`
  diagnostic. A subsequent fixture check mistakenly used host-root runtime paths
  rather than `/jails/<user>/...`; corrected paths and a rerun passed.
- A log-file test assumed every absolute path was refused; rrsync instead
  rebased it under `/data`. An escaping `../../` path was used for the corrected
  test.
- Metacharacters can be literal filename text, not rejected shell operators.
  Revised tests verify no injected command effect and unchanged storage instead
  of assuming every semicolon must produce a parser error.
- One RO-mount test used a missing fixture GID field. It was corrected to the
  fixture’s UID=GID and rerun successfully with a read-only-filesystem
  diagnostic.
- The untouched smoke suite initially rejected a different error-message
  contract when arbitrary commands were delegated to rrsync. The final
  experimental route preserves the existing literal denial for non-rsync
  requests. This is dispatch routing, not prefix authorization; upstream rrsync
  still validates every request.

## 8. Operation compatibility classification

These classifications describe the reference prototype, not a released feature.

| Operation                                     | Classification                             | Evidence/limit                                                 |
| --------------------------------------------- | ------------------------------------------ | -------------------------------------------------------------- |
| Upload, download                              | Supported in tested cases                  | RW transfer and RO reads                                       |
| Recursive/incremental/filter/delete           | Supported in tested tree                   | File state checked                                             |
| Archive, compression, checksum                | Supported in tested cases                  | Plain file/tree; no privileged metadata promise                |
| Dry run                                       | Supported                                  | Storage snapshot unchanged                                     |
| Partial                                       | Supported in tested cases                  | Flag accepted                                                  |
| Partial directory                             | Safely restricted/incompatible when absent | Pre-created directory and real resumed transfer pass           |
| Stats, itemize, bandwidth limit               | Supported in tested cases                  | Byte integrity and flags; not every output field asserted      |
| Inplace, append-verify                        | Supported in tested cases                  | Inode preservation and mismatching-prefix repair verified      |
| Hard links                                    | Supported in tested tree                   | Inode relationship checked after round trip                    |
| ACLs, xattrs                                  | Supported in tested case                   | Named ACL and user xattr verified on server and after download |
| Symlink transfer                              | Safely restricted                          | Forced munging; SFTP dereference not transparent               |
| Secluded/protected args                       | Intentionally unsupported by rrsync        | Explicit rejection; original command lacks path                |
| Old args                                      | Supported in tested 3.x cases              | No universal old-client escaping guarantee                     |
| Multiple source paths, remote wildcards       | Supported in tested cases                  | Two remote sources, wildcard pull and listing verified         |
| Spaces, quotes, UTF-8, semicolon, dollar text | Supported in tested 3.x cases              | Corrected UTF-8 case uses encoded argv bytes                   |
| macOS openrsync space name                    | Incompatible in tested case                | Plain transfers work, special path failed                      |
| Concurrent writers                            | Incompatible with default lock             | Five jobs pass in separate no-lock variant                     |

## 9. Footprint and performance

These are one-pass local measurements, not statistically stable performance
claims. The Python image copies all `/usr/lib/*.so*` conservatively;
optimization could reduce it. Neither the prototype nor its footprint represents
a minimal C/Rust/Go candidate. The original source shebang alone is adjusted
inside the image.

| Metric                                            |   Baseline | Python reference |
| ------------------------------------------------- | ---------: | ---------------: |
| Docker image bytes                                | 27,956,139 |      129,772,046 |
| Sum of independently gzip-compressed local layers | 12,756,252 |       49,518,047 |
| Base jail KiB                                     |      5,552 |           58,408 |

Compressed-layer increase: 36,761,795 bytes. These are local gzip encodings of
saved OCI layers, not a claim about a registry’s compression choice. Shared base
layers are included once per image total. The files retain layer identifiers and
sizes.

| Jail copies | Baseline allocated KiB | Reference allocated KiB | Baseline wall seconds | Reference wall seconds |
| ----------- | ---------------------: | ----------------------: | --------------------: | ---------------------: |
| 1           |                  5,556 |                  58,380 |                 0.377 |                  0.502 |
| 10          |                 55,524 |                 583,764 |                 0.430 |                  1.414 |
| 100         |                555,204 |               5,837,604 |                 1.020 |                 11.327 |

Wall time includes starting a helper container, copying and measuring, then
removing it. It is **not** account initialization or sshd startup time. Warm
caches and filesystem allocation affect results. No extrapolation is presented
as a measured 100-user service startup. Measured copy storage is roughly linear;
estimating an additional 100-user footprint from the single-jail delta gives
about 5 GiB.

Additional runtime packages include Python and dependencies; the exact installed
inventory is retained in image metadata. Legacy-client compiler/build
dependencies remain in an experimental build stage. No additional production
package is proposed. Separate real service-start measurements used fresh
key-only accounts, host keys and per-user bind mounts. Wall time runs from
`docker run` through observation of the SSH pidfile, including container
creation and account/jail initialization.

| Accounts | Baseline startup seconds | Reference startup seconds |
| -------- | -----------------------: | ------------------------: |
| 1        |                    0.589 |                     0.579 |
| 10       |                    0.576 |                     1.422 |
| 100      |                    3.089 |                    13.649 |

These are single observations, not distributions; the 1/10-user baseline
ordering illustrates noise and cache effects. They do not measure first
successful SSH login. `startup.json` retains the full values. Fixture ownership
changes were explicitly limited to newly generated test data before startup,
never performed by production initialization.

Three 8 MiB random-file uploads took 0.780/0.826/0.832 seconds through classic
rrsync versus 0.620/0.636/0.619 seconds through daemon mode in the same
container. These imply approximately 9.6–10.3 versus 12.6–12.9 MiB/s end-to-end,
including SSH startup, Python startup and Docker Desktop proxying. They are not
bulk/network capacity benchmarks or isolated CPU-overhead estimates.

During a separate bandwidth-limited upload, Docker top reported the rrsync
parent at 14,904 KiB RSS and the two rsync processes at 1,860 and 1,672 KiB. RSS
is not incremental physical memory and can include shared pages. This is the
default locking variant; the no-lock exec path has different process lifetime.
Docker stats reported 59.16 MiB container usage and 0.56% CPU at that throttled
sampling point. Those values must not be interpreted as a controlled CPU
comparison. Raw process and container observations are in
`transfer-metrics.json`.

The stripped static Go parsing probe is 3,014,816 bytes for Linux ARM64 and
3,170,464 for Linux AMD64. Its standalone Alpine runtime image is 11,671,993
bytes; the compiler is confined to the build stage. An individual parsing
process peaked at 4,884 KiB RSS in BusyBox time; its short runtime was below
that timer’s useful CPU resolution. These measurements do not represent a full
rsync validator. Copying the same ARM64 binary into 100 jails would add about
287.5 MiB of file content, an estimate excluding filesystem allocation and
future policy code. Controlled steady-state CPU/throughput comparisons remain
unmeasured.

## 10. Licensing and maintenance

The repository’s own code remains MIT. Rsync’s verified source headers identify
GPL-3.0-or-later; its COPYING includes library-linking exceptions. Rrsync is
part of that upstream distribution and is not relicensed MIT by putting it in an
image. Alpine records GPL-3.0-or-later for the rsync package. Python and its
dependencies have their own notices. BusyBox GPL obligations, OpenSSH notices
and musl licensing already exist independently of this proposed feature.

Distributing a combined image is not the same as relicensing every independent
script. Nevertheless, copying/adapting rrsync into project code requires
preserving its applicable license and notices, marking modifications and
satisfying relevant source obligations. Provide exact corresponding source,
Alpine patches and build instructions through a compliant release mechanism;
upstream links or an SBOM alone are not proof of compliance. This report is an
engineering checklist, not a legal opinion. No upstream implementation is
vendored into the MIT source tree.

Use the Alpine package as the upstream-reference update unit; record hashes and
rerun command/security matrices on changes. A custom compiled validator adds
responsibility for rsync option evolution and security patches, not just
tokenizer updates. Current rrsync’s large path-race defenses demonstrate that
maintenance burden. No production dependency, toolchain installation or global
config changed.

## 11. Architecture disposition

The exploration is closed with **NO-GO**, superseding the earlier recommendation
for further investigation and its proposed implementation plan.

- A: `rrsync`/Python is excluded; its runnable experiments are removed.
- B: ad-hoc POSIX shell argument authorization is rejected.
- C: only a non-executing syntax probe was demonstrated; no production validator
  was approved and no continuation is scheduled.
- D: chroot alone does not demonstrate equivalence of protocol/path
  restrictions.
- E: native rsync controls do not replace safe command and option authorization.

No weighted score overrides mandatory security invariants. No candidate passed
all the required acceptance gates. Existing single-colon command rejection
remains in force. The supported rsync interface remains daemon mode over SSH.

## 12. Historical acceptance criteria and remaining uncertainty

All mandatory invariants in the task remain hard gates: no shell/commands,
forwarding, PTY, root login, extra port/listener, privileged mode or new
capability; no separate user-data/secret access, runtime modification, RO
mutation or protocol bypass; no initialization changes to customer ownership; no
authentication/key association regression; no unnecessary runtime dependencies.
Shared storage and trusted host/operator remain intentional assumptions.

Approval additionally requires real metadata and symlink-race coverage, complete
option/path matrix, malformed/protocol inputs, simultaneous clients without
unsafe policy relaxation, all four auth modes and revocation, persisted host
identity, existing SFTP/SCP/daemon regressions, local and immutable-registry
targets, and native execution on both architectures. Authentication/transport
failures must never masquerade as authorization success. Verify bytes and
filesystem state.

Missing evidence is explicit: a complete compiled authorization prototype and
its policy/protocol fuzzing, native AMD64, exact Ubuntu/Debian vendor clients,
actual upstream 2.6.9, NAS/GUI clients, exhaustive wildcard and multiple-source
behavior, cross-filesystem metadata portability, cross-protocol symlink race
matrix, controlled shared-storage races and statistically repeated performance
data. The current tests cannot certify the feature or guarantee all mandatory
invariants.

## 13. Retained artifacts and change boundary

No production files are expected to change for classic-rsync support: the
decision is not to implement it. Production scripts, authentication, user
configuration, customer storage handling, version and supported protocols remain
unchanged.

The experiment directory retains command captures, historical result JSON and
metadata, and the independent non-executing parser probe. Runnable rrsync/Python
server prototypes and their dependent drivers were removed. The retained raw
reports may mention removed files and local image IDs; they are historical
records, not reproducible instructions for a currently supported prototype.

No commit, tag, image publication or remote modification is part of this
decision.
