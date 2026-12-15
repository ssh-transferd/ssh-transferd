#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
deny() { if "$@" >/dev/null 2>&1; then fail "unexpected success: $*"; fi; }
for f in scripts/*.sh tests/*.sh; do sh -n "$f"; done
printf 'alice:10001:10001:rw\nbob:10002:10002:ro:password\r\n' > "$t/users"
scripts/validate-users.sh "$t/users" > "$t/validated"
grep -qx 'alice:10001:10001:rw:key' "$t/validated"
grep -qx 'bob:10002:10002:ro:password' "$t/validated"
printf 'alice:10001:10001:rw\nbob:10001:10002:ro\n' > "$t/bad"
deny scripts/validate-users.sh "$t/bad"
printf 'root:0:0:rw:key\n' > "$t/bad"; deny scripts/validate-users.sh "$t/bad"
printf 'alice:10001:10001:rsync-wo\n' > "$t/bad"; deny scripts/validate-users.sh "$t/bad"
mkdir -p "$t/keys/alice" "$t/keys/bob"
# Synthetic public-key-shaped lines test assembly only, not cryptographic validity.
printf 'ssh-ed25519 AAAA same comment\n' > "$t/keys/alice/macbook.pub"
cp "$t/keys/alice/macbook.pub" "$t/keys/alice/other.pub"
cp "$t/keys/alice/macbook.pub" "$t/keys/bob/macbook.pub"
cp -R "$t/keys" "$t/original"
scripts/assemble-keys.sh "$t/keys/alice" > "$t/alice"
scripts/assemble-keys.sh "$t/keys/bob" > "$t/bob"
[ "$(wc -l < "$t/alice" | tr -d ' ')" = 2 ]; [ "$(wc -l < "$t/bob" | tr -d ' ')" = 1 ]
diff -r "$t/keys" "$t/original"
rm "$t/keys/alice/other.pub"
scripts/assemble-keys.sh "$t/keys/alice" > "$t/alice"
cmp "$t/alice" "$t/bob"
printf '%s\n' '-----BEGIN OPENSSH PRIVATE KEY-----' > "$t/keys/alice/bad.pub"
deny scripts/assemble-keys.sh "$t/keys/alice"
for auth in key password key-or-password key-and-password; do scripts/auth-config.sh "$auth" > "$t/$auth"; done
grep -q 'AuthenticationMethods publickey,password' "$t/key-and-password"
grep -q 'AuthenticationMethods publickey password' "$t/key-or-password"
grep -q 'PasswordAuthentication no' "$t/key"
grep -q 'PubkeyAuthentication no' "$t/password"
scripts/render-rsync-config.sh ro | grep -q 'read only = yes'
scripts/render-rsync-config.sh rw | grep -q 'read only = no'
for access in ro rw; do
    scripts/render-rsync-config.sh "$access" > "$t/rsync-$access"
    awk '
        /^\[/ { section=1 }
        /^reverse lookup = no$/ { count++; if (section) bad=1 }
        END { exit bad || count!=1 }
    ' "$t/rsync-$access" || fail "missing global reverse lookup setting for $access"
done
deny env SSH_ORIGINAL_COMMAND='rsync --server --daemon .; id' scripts/transfer-gate.sh
printf 'PASS syntax, user parsing, key association, duplicate preservation, revocation, auth configuration and command rejection\n'
