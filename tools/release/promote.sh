#!/bin/sh
set -eu
. "$(dirname "$0")/registry.sh"
: "${CANDIDATE_DIGEST:?candidate required}"
version=$1
image=ghcr.io/ssh-transferd/ssh-transferd
"$(dirname "$0")/verify-index.sh" "$CANDIDATE_DIGEST"
jq --arg d "$CANDIDATE_DIGEST" '. + {candidate:$d}' "$RELEASE_DIR/before.json" |
    jq -e -f tools/release/policy.jq > "$RELEASE_DIR/plan.json"
# Recheck the exact tag immediately before writing any versioned reference.
now=$(manifest_digest "$version")
expected=$(jq -r '.exact // "null"' "$RELEASE_DIR/before.json")
[ "$now" = "$expected" ] || { echo 'Exact tag changed during build' >&2; exit 1; }
if jq -e '.write_exact' "$RELEASE_DIR/plan.json" >/dev/null; then
    docker buildx imagetools create --tag "$image:$version" "$image@$CANDIDATE_DIGEST"
fi
[ "$(manifest_digest "$version")" = "$CANDIDATE_DIGEST" ] || { echo 'Exact digest mismatch' >&2; exit 1; }
for alias in $(jq -r '.promote[]' "$RELEASE_DIR/plan.json"); do
    docker buildx imagetools create --tag "$image:$alias" "$image@$CANDIDATE_DIGEST"
    [ "$(manifest_digest "$alias")" = "$CANDIDATE_DIGEST" ] || { echo "Alias digest mismatch: $alias" >&2; exit 1; }
done
# Includes ineligible aliases and aliases outside the stable/prerelease scope.
for alias in $(jq -r '.preserve|keys[]' "$RELEASE_DIR/plan.json"); do
    expected=$(jq -r --arg a "$alias" '.preserve[$a].digest // "null"' "$RELEASE_DIR/plan.json")
    [ "$(manifest_digest "$alias")" = "$expected" ] || { echo "Protected alias changed: $alias" >&2; exit 1; }
done
jq . "$RELEASE_DIR/plan.json"
