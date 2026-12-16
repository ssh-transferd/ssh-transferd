# Security model and limitations

This is a constrained transfer service, not an audited security product. Test all paths on real Alpine/OpenSSH before exposing it beyond localhost. Use an up-to-date host, restricted firewall/VPN access, backups and isolated storage. Prefer keys. Native OpenSSH prevents password guessing only to a limited extent; MaxAuthTries/MaxStartups are not account lockout or IP reputation systems. Add external rate limiting if necessary.

Threat model: a transfer user must not obtain an interactive shell, forwarding privileges, other users' separate data or server secrets, and a read-only user must not write via any supported protocol. The operator, Docker host, mounted config and backing storage are trusted. Shared mounts/hard links are intentional exceptions to data separation. Avoid exposing host devices, sockets, nested mounts or writable system trees. A compromised kernel, Docker host, OpenSSH or rsync process is outside this guarantee. Chroot is defense in depth, not VM-level isolation; for mutually distrustful tenants, use separate containers/hosts.

The container starts as root for account creation, chroot and privileged port binding. Session processes run as configured non-root IDs. Do not use privileged mode. Compose sets no-new-privileges. Docker's default security profiles remain enabled. Do not grant CAP_SYS_ADMIN. A read-only root filesystem is not supported in v0.1 because generated account and jail state needs writing.

Use separate, root-owned operator configuration and a securely backed-up persistent host-key volume. Never store private user keys in the project. Password hashes are sensitive, despite being hashes; protect host secret files and the Docker control plane. File-based Compose secrets are not encryption. A `key-and-password` configuration is not necessarily MFA. Changing credentials requires a restart; existing sessions are terminated by restart rather than by a file edit.

The runtime explicitly enables no shell, no forwarding, no PTY, no root login and no client-controlled SSH environment. The dispatcher compares exact command strings; there is no eval. Chroot files are root-owned and not remotely writable. Native `ro` flags are backed by a Docker `ro` mount. No upload-only modes, immutability, antivirus, quotas or mandatory per-file logging. A writable account can overwrite and delete files; use external snapshots if needed.

Server build minimums on Alpine 3.25: OpenSSH `10.3_p1-r2`, rsync `3.5.2-r1`. These are minimum versions, not a guarantee of absence of vulnerabilities. Rebuild regularly, review the scan and test updates. References:

- <https://alpinelinux.org/posts/2026-11-05-openssh-password-authentication-bypass/>
- <https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/openssh-server>
- <https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/rsync>
- <https://man.openbsd.org/sshd_config>
- <https://rsync.samba.org/ftp/rsync/rsyncd.conf.5.html>

## Local pre-v1 review — 2026-12-16

Scope: `entrypoint.sh`, `validate-users.sh`, `auth-config.sh`, `hostkeys.sh`,
`build-jail.sh`, `transfer-gate.sh`, `render-rsync-config.sh`, the server Dockerfile
and the public client entrypoint at the v0.3.0 source revision. This was a local
source review, not an independent audit, penetration-test certification or review
of OpenSSH/rsync internals.

The reviewed server dispatcher accepts only two exact commands and never evaluates
client command text. OpenSSH performs the chroot and UID/GID transition before the
dispatcher. Its generated configuration disables root login, forwarding, PTYs,
user RC files and user environment injection. Account names, IDs and authentication
modes are validated before account generation. Credentials remain outside the
jails. Runtime files are copied as root and stripped of group/other write bits;
the intentionally writable `/dev/null` is a device, not a runtime executable.

RO enforcement combines protocol restrictions with a required read-only data
mount, checked during initialization. Customer data is not recursively traversed,
chowned or chmodded by initialization. Host-key initialization rejects symlink
state and mismatched keys; the public client drops privileges using `su-exec` and
modifies only its generated account/home state. No new runtime interpreter or
client-controlled executable selection was introduced.

These observations support the existing design; they do not prove absence of
vulnerabilities. Important retained limitations are the jail-wide readable runtime,
trusted operator/storage boundary, intentional shared mounts/hard links, writable
container initialization state, dependency vulnerabilities and powerful Docker
control-plane access. Keep the mandatory behavior checks in acceptance, including
valid authenticated control transfers around refusal tests.

For stable release approval, review the security-suite results against the exact
published digest and retain native architecture results. A separate review supplied by the maintainer is assessed below; neither review
is represented as external audit certification. Release evidence is tracked in the
[release process](release.md#v1-readiness-review--2026-12-16).

## Disposition of the maintainer-supplied v0.3.0 review

Received on 2026-12-16. The review's authorship, independence and methodology were
not supplied, so its receipt is not evidence of audit certification. Its findings
were checked against the source, upstream documentation and the published ARM64
image. The existing published security suite passed 191 checks with zero failures;
this is complementary evidence, not proof of absence of vulnerabilities.

| Finding                                                 | Assessment and disposition                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| ------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Unbounded SHA-512 crypt rounds                          | Real operator-controlled authentication cost. Hash files are trusted configuration; transfer users cannot supply or alter them. `chpasswd -e` stores an already computed hash and does not perform its rounds. This was verified with `rounds=999999999` in an isolated container using a three-second timeout, without attempting an expensive authentication. Password checks can still consume CPU for excessive configured rounds. Retain the native hash format; document choosing and benchmarking a reasonable cost. No arbitrary new limit or remote bypass is introduced. |
| `ssh-rsa` public-key format                             | Does not imply RSA/SHA-1 signatures. OpenSSH supports RSA/SHA-256 and RSA/SHA-512 with those keys. The published image's native accepted-algorithm defaults include `rsa-sha2-256/512`, exclude `ssh-rsa` signatures, and are not overridden by our configuration. Keep RSA/ECDSA compatibility; recommend Ed25519 for new keys.                                                                                                                                                                                                                                                   |
| Root startup, capabilities and writable root filesystem | Documented architecture constraints, not evidence that transfer sessions run as root. Account/jail initialization and OpenSSH chroot require privileged operations; sessions are unprivileged. Keep Docker default capability/security profiles and no-new-privileges. A reduced capability profile needs separate AMD64/ARM64 integration work. `read_only: true` cannot simply be added while generated `/etc`, `/jails` and other runtime state need writes. No untested hardening change is adopted.                                                                           |
| BusyBox shell in jails                                  | Required for OpenSSH's native command execution path through the account shell. ForceCommand selects the root-owned dispatcher; client text is not evaluated. Removing the shell breaks this architecture. Shell, arbitrary command, PTY and forwarding refusals passed the security suite.                                                                                                                                                                                                                                                                                        |
| Modern SCP                                              | Modern OpenSSH SCP uses SFTP, which is exactly why the dispatcher accepts the SFTP subsystem. Legacy `scp -O` is intentionally rejected. This is documented behavior and tested interoperability, not a missing SCP command authorization.                                                                                                                                                                                                                                                                                                                                         |
| Transfer umask 022 vs initialization umask 077          | Distinct policies: generated secret/account state is private; ordinary newly created transfer objects use a 022 mask. Client-selected permissions and metadata operations may produce other modes. Account separation also depends on directory traversal permissions, UID/GID and mounts, not just file mode. Shared storage and host access remain operator decisions. Retain behavior and make its limits explicit.                                                                                                                                                             |

No supplied finding demonstrates an authentication bypass, chroot escape or RO
write bypass. This assessment does not certify the underlying OpenSSH, rsync,
BusyBox, musl, Docker or kernel implementations. Reopen any finding if a concrete
reproducer contradicts the stated assumptions.

References: [OpenSSH RSA signature policy](https://www.openssh.org/txt/release-8.8),
[sshd command execution](https://man.openbsd.org/sshd.8),
[modern SCP transport](https://man.openbsd.org/scp.1),
[BusyBox chpasswd source](https://git.busybox.net/busybox/tree/loginutils/chpasswd.c).
