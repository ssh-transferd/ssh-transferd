#!/bin/sh
# Copy only plain public keys. Filenames/comments and duplicate keys are irrelevant.
# Emit a complete authorized_keys file; caller writes to a trusted destination.
set -eu
src=${1:?key directory required}
[ -d "$src" ] || exit 1
found=0
for pub in "$src"/*.pub; do
    [ -e "$pub" ] || [ -L "$pub" ] || continue
    [ -f "$pub" ] && [ ! -L "$pub" ] || { echo "Invalid key file: $pub" >&2; exit 1; }
    # Validate each non-comment line, then copy it exactly (no fingerprint registry).
    awk ' /^[[:space:]]*($|#)/ {next} {sub(/\r$/, ""); if ($1 !~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com)$/ || NF<2) exit 1; print; n++} END{if(!n) exit 1}' "$pub" || { echo "Expected plain public keys: $pub" >&2; exit 1; }
    found=1
done
[ "$found" = 1 ]
