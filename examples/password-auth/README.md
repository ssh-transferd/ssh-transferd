# Password-only account

```sh
cd examples/password-auth
mkdir -p secrets data/charlie
umask 077
openssl passwd -6 > secrets/charlie.hash
# Linux, for a NEW directory:
sudo chown 10003:10003 data/charlie
sudo chmod 0700 data/charlie
docker compose up --build -d
sftp -P 2222 charlie@127.0.0.1
```

Use a current OpenSSL build (macOS system LibreSSL may not implement `passwd -6`). The Compose secret appears as `/run/secrets/charlie.hash`; no plaintext password is passed to the container. Local Compose secrets are file mounts, not encrypted storage. Protect the file and backups. For `key-or-password` or `key-and-password`, also add one or more public keys to `config/keys/charlie/` and change the auth field. Both methods must be configured for either of these modes. Noninteractive jobs generally use key-only authentication.
