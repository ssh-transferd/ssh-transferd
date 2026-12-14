# Security model and limitations

This is an initial implementation, not an audited security product. Test all paths on real Alpine/OpenSSH before exposing it beyond localhost. Use an up-to-date host, restricted firewall/VPN access, backups and isolated storage. Prefer keys. Native OpenSSH prevents password guessing only to a limited extent; MaxAuthTries/MaxStartups are not account lockout or IP reputation systems. Add external rate limiting if necessary.

Threat model: a transfer user must not obtain an interactive shell, forwarding privileges, other users' separate data or server secrets, and a read-only user must not write via any supported protocol. The operator, Docker host, mounted config and backing storage are trusted. Shared mounts/hard links are intentional exceptions to data separation. Avoid exposing host devices, sockets, nested mounts or writable system trees. A compromised kernel, Docker host, OpenSSH or rsync process is outside this guarantee. Chroot is defense in depth, not VM-level isolation; for mutually distrustful tenants, use separate containers/hosts.

The container starts as root for account creation, chroot and privileged port binding. Session processes run as configured non-root IDs. Do not use privileged mode. Compose sets no-new-privileges. Docker's default security profiles remain enabled. Do not grant CAP_SYS_ADMIN. A read-only root filesystem is not supported in v0.1 because generated account and jail state needs writing.

Use separate, root-owned operator configuration and a securely backed-up persistent host-key volume. Never store private user keys in the project. Password hashes are sensitive, despite being hashes; protect host secret files and the Docker control plane. File-based Compose secrets are not encryption. A `key-and-password` configuration is not necessarily MFA. Changing credentials requires a restart; existing sessions are terminated by restart rather than by a file edit.

The runtime explicitly enables no shell, no forwarding, no PTY, no root login and no client-controlled SSH environment. The dispatcher compares exact command strings; there is no eval. Chroot files are root-owned and not remotely writable. Native `ro` flags are backed by a Docker `ro` mount. No upload-only modes, immutability, antivirus, quotas or mandatory per-file logging. A writable account can overwrite and delete files; use external snapshots if needed.

Build floors for Alpine 3.24: OpenSSH `10.3_p1-r2`, rsync `3.5.2-r1`. These are minimum versions, not a guarantee of absence of vulnerabilities. Rebuild regularly, review the scan and test updates. References:

- https://alpinelinux.org/posts/2026-11-05-openssh-password-authentication-bypass/
- https://pkgs.alpinelinux.org/package/v3.24/main/x86_64/openssh-server
- https://pkgs.alpinelinux.org/package/v3.24/main/x86_64/rsync
- https://man.openbsd.org/sshd_config
- https://rsync.samba.org/ftp/rsync/rsyncd.conf.5.html
