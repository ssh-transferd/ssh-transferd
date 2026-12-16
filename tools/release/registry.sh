#!/bin/sh
# Registry transport used only by the explicitly approved publication job.
set -eu
. tools/release/package.sh
umask 077
: "${REGISTRY_TOKEN:?authenticated GHCR bearer token required}"
: "${RELEASE_DIR:?private state directory required}"
registry_get() {
    resource=$1; destination=$2
    # Keep the bearer out of command arguments and diagnostics.
    status=$(printf 'header = "Authorization: Bearer %s"\n' "$REGISTRY_TOKEN" |
        curl --config - --silent --show-error --connect-timeout 15 --max-time 120 --proto '=https' \
        --header 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json' \
        --dump-header "$destination.headers" --output "$destination" --write-out '%{http_code}' \
        "https://ghcr.io/v2/$GHCR_PACKAGE/$resource") || return 1
    case "$status" in
        200) return 0;;
        404) jq -e 'any(.errors[]?; .code=="MANIFEST_UNKNOWN" or .code=="NAME_UNKNOWN")' "$destination" >/dev/null || return 1; return 4;;
        *) printf 'Registry read failed: HTTP %s (%s)\n' "$status" "$resource" >&2; return 1;;
    esac
}
manifest_digest() {
    reference=$1; file="$RELEASE_DIR/manifest.json"
    if registry_get "manifests/$reference" "$file"; then
        digest=$(awk 'tolower($1)=="docker-content-digest:" {gsub("\r", "", $2); print $2}' "$file.headers")
        printf '%s\n' "$digest" | grep -Eq '^sha256:[a-f0-9]{64}$' || return 1
        printf '%s\n' "$digest"
    else
        result=$?; [ "$result" = 4 ] || return 1
        printf 'null\n'
    fi
}
