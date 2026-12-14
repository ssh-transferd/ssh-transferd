# Architecture

```text
SFTP / modern SCP / rsync daemon over SSH
                    |
          OpenSSH (single TCP port)
                    |
      authenticated user, native auth rules
                    |
      ChrootDirectory /jails/%u + UID/GID drop
                    |
          forced literal command dispatcher
            /                         \\
    external sftp-server          rsync --daemon
            \                         /
                     /data
                 rw or ro mount
```

The image builds a minimal runtime tree by copying the installed BusyBox shell, rsync, external SFTP server and dynamic library dependencies. At startup each account receives a root-owned copy and its own rsync config, synthetic passwd/group and read-only marker. No host SSH keys, passwords, user authorization data or global configuration is copied into these jails. `/data` is a separate mount. SSH authentication occurs before chroot. The launcher accepts only the external SFTP subsystem command and the standard `rsync --server --daemon .` request; no arbitrary commands or arguments are passed to a shell. `use chroot = no` in rsync is deliberate because OpenSSH has already performed the chroot and dropped privileges.

In `ro`, the SFTP server runs with `-R`, rsync has `read only = yes`, and the mount must be read-only. In `rw`, both protocols have full normal write rights within the backing filesystem permissions. No protocol-specific upload-only or deposit profiles. No rsync listener on 873.

The SSH shell itself is `/bin/sh` because OpenSSH needs a valid shell to execute the forced command; there is no user-accessible shell session. Runtime libraries inside the jail are intentionally public nonsecret content. `munge symlinks = yes` restricts the interpretation of rsync-created symlinks; SFTP-created symlinks may point elsewhere inside the same jail. The filesystem boundary is the chroot, not an imaginary `/data`-only boundary.

The runtime depends on Linux container semantics; Docker Desktop supplies the Linux VM on macOS/Windows. Native AMD64 and ARM64 are first targets. No Debian build or emulation-dependent release promise.
