#!/bin/sh
# One Ed25519 host identity. Explicit operator action required for rotation.
set -eu
umask 077
dir=${1:?host key directory required}
fail() { echo "ERROR: $*" >&2; exit 1; }
[ -d "$dir" ] && [ ! -L "$dir" ] || fail 'Invalid hostkeys directory'
chmod 0700 "$dir"
key=$dir/ssh_host_ed25519_key
marker=$dir/.initialized
[ ! -L "$key" ] && [ ! -L "$key.pub" ] && [ ! -L "$marker" ] || fail 'Symlink in host key state'
if [ ! -f "$key" ]; then
    [ ! -e "$key" ] && [ ! -e "$key.pub" ] && [ ! -e "$marker" ] || fail 'Host private key missing; restore it or explicitly reset the host identity'
    ssh-keygen -q -t ed25519 -N '' -f "$key"
fi
[ -f "$key" ] || fail 'Invalid private host key'
chown 0:0 "$key"; chmod 0600 "$key"
tmp=$(mktemp "$dir/.public.XXXXXX")
trap 'rm -f "$tmp"' EXIT
ssh-keygen -y -P '' -f "$key" > "$tmp" || fail 'Invalid or encrypted host private key'
[ "$(awk '{print $1}' "$tmp")" = ssh-ed25519 ] || fail 'Host key must be Ed25519'
if [ -e "$key.pub" ]; then
    [ -f "$key.pub" ] || fail 'Invalid public host key'
    [ "$(awk 'NF{print $1, $2}' "$key.pub")" = "$(awk 'NF{print $1, $2}' "$tmp")" ] || fail 'Host key pair mismatch'
else
    chmod 0644 "$tmp"; mv "$tmp" "$key.pub"
fi
[ ! -e "$marker" ] || [ -f "$marker" ] || fail 'Invalid initialization marker'
: > "$marker"
