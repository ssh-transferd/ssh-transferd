# Deliberate shared storage

A common backing directory can be mounted into two different chroots, for example Alice read-write and Bob read-only:

```yaml
volumes:
  - ./shared:/jails/alice/data:rw
  - ./shared:/jails/bob/data:ro
```

This intentionally shares data. The users still have separate authentication and chroot environments, but no confidentiality between them for these files. Set ownership and file permissions on the backing filesystem to allow Bob to read Alice's files (e.g. 0755 directories and 0644 files, or host-managed ACLs). The `ro` mount prevents Bob from writing through this service. If confidentiality is required, use disjoint backing storage; avoid nested mounts, shared hard links and externally writable runtime directories. Never mount host system directories or the Docker socket.
