#!/bin/sh
# Emit only a GitHub-masked bearer token assignment for subsequent steps.
set -eu
. tools/release/package.sh
umask 077
: "${GHCR_USER:?}"
: "${GHCR_PASSWORD:?}"
: "${RELEASE_DIR:?}"
mkdir -p "$RELEASE_DIR"
printf 'user = "%s:%s"\n' "$GHCR_USER" "$GHCR_PASSWORD" |
    curl --config - --fail --silent --show-error \
    "https://ghcr.io/token?service=ghcr.io&scope=repository:$GHCR_PACKAGE:pull,push" > "$RELEASE_DIR/token.json"
token=$(jq -er '.token | select(type=="string" and length>0)' "$RELEASE_DIR/token.json")
printf '::add-mask::%s\n' "$token"
printf 'REGISTRY_TOKEN=%s\n' "$token" >> "$GITHUB_ENV"
rm -f "$RELEASE_DIR/token.json"
