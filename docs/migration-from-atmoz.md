# Migration from atmoz/sftp

This project is independent, not a drop-in replacement. Do not point it at production volumes until tested with a backup.

1. Inventory usernames, numeric UID/GID, public keys, data directories, and host identity. Keep existing UID/GID when they fit the supported range and uniqueness rules.
2. Define accounts in `config/users.conf` using `name:uid:gid:rw:key` (or `ro`, or an explicit optional password mode). Do not copy atmoz plaintext password arguments. Generate a new password hash where required.
3. Copy each account's public keys into `config/keys/<name>/`. The same key can be used by multiple accounts. Source files are never modified by ssh-transferd.
4. Mount existing data at `/jails/<name>/data` using the matching access mode. No automatic ownership or permission changes. SFTP now starts in `/data`; update paths if necessary.
5. Import the old Ed25519 host key into `/hostkeys` if you intend to preserve that server identity and can do so securely. Verify fingerprint. RSA-only host identity migration requires planned rotation to Ed25519 in this version.
6. Run on a separate local port, validate transfer and read-only behavior, then switch clients. Keep the old deployment available for rollback.

Modern SCP works through SFTP; rsync requires `-e ssh` and the double-colon module syntax. Legacy SCP and plain single-colon rsync are not supported.
