# Configuration reference

## Users

`/config/users.conf` is a colon-separated text file, UTF-8/ASCII, with optional comments and empty lines. No passwords or inline comments. Format: `username:uid:gid:access[:auth]`. The default auth is `key`. Names start with a lowercase ASCII letter and may contain lowercase letters, digits, `_` and `-`. IDs must be unique and within 1000–60000; IDs or names already used by the image are rejected. This is a conservative v0.1 choice; shared backing data can use host ACLs instead of shared GIDs.

| Auth | OpenSSH AuthenticationMethods | Required inputs |
|---|---|---|
| key | publickey | public keys |
| password | password | hash |
| key-or-password | publickey password | keys and hash |
| key-and-password | publickey,password | keys and hash |

Keyboard-interactive, root login, empty passwords and user-provided SSH environment are disabled. The key-only account has a non-password shadow marker, plus explicit native password authentication denial. Password hashes use SHA-512 crypt (`$6$`), optionally with rounds. No cleartext password import. Prefer high-entropy passwords and a trusted VPN; only expose password auth where required.

## Keys

`/config/keys/<username>/*.pub` accepts plain OpenSSH ED25519, RSA, ECDSA and supported security-key formats. Comments and blank lines ignored. Key contents are validated using OpenSSH; unsupported formats or private-key files are rejected. Authorized_keys options and CA/certificate configuration are outside v0.1 scope. Duplicate key lines are preserved; keys shared across users are valid. The operator owns the config directory; do not make it writable by remote users. A file with the same name in another user's directory is independent. Within one directory filenames are normal filesystem names; choose different names when adding a file (e.g. `cp -n`). The service reads sources, never writes them. Generated authorization files are root-owned and readable by OpenSSH; not accessible inside chroots.

## Storage

Every account has exactly one `data` module. Bind or named volumes both supported. Actual mount mode must match `access`. Startup refuses missing volumes; does not initialize or recursively change ownership of data. If a volume contains nested mounts or another process can modify it, isolation guarantees depend on those host choices. Use local filesystems and trusted storage administrators. The server does not enforce quotas or immutable snapshots. `ro` prevents remote writes; the administrator can still change backing data elsewhere.

## Host identity

`/hostkeys/ssh_host_ed25519_key` is the server identity; `.pub` is the matching public key. An initialization marker distinguishes first startup from accidental deletion. An empty new volume is a new host identity; no automatic recovery from loss of the entire volume is possible. Import existing unencrypted Ed25519 host key files before first start. To rotate, stop the service, back up old keys and deliberately replace the entire key state; distribute the new verified fingerprint. No automatic rotation or overwrite of existing private keys.
