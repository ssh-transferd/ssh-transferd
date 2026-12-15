#!/bin/sh
set -eu
. "$(dirname "$0")/registry.sh"
version=$1
jq -n --arg v "$version" '$v' | jq -e -f tools/release/validate.jq >/dev/null
exact=$(manifest_digest "$version")
# Follow registry pagination without following a foreign host with credentials.
tags='[]'; resource='tags/list?n=100'
while :; do
    if registry_get "$resource" "$RELEASE_DIR/tags.json"; then :; else result=$?; [ "$result" = 4 ] && [ "$resource" = "tags/list?n=100" ] || exit 1; break; fi
    tags=$(jq -cn --argjson old "$tags" --slurpfile page "$RELEASE_DIR/tags.json" '$old + ($page[0].tags // [])')
    next=$(sed -n 's/^[Ll]ink: *<\([^>]*\)>; *rel="next".*/\1/p' "$RELEASE_DIR/tags.json.headers" | tr -d '\r')
    [ -n "$next" ] || break
    case "$next" in
        /v2/ssh-transferd/ssh-transferd/tags/list\?*) resource=${next#/v2/ssh-transferd/ssh-transferd/};;
        https://ghcr.io/v2/ssh-transferd/ssh-transferd/tags/list\?*) resource=${next#https://ghcr.io/v2/ssh-transferd/ssh-transferd/};;
        *) echo 'Untrusted pagination link' >&2; exit 1;;
    esac
done
aliases='{}'
series=$(printf '%s' "$version" | cut -d. -f1,2)
# Capture every existing stable series alias, not just this release's series.
names=$(printf '%s' "$tags" | jq -r '.[] | select(test("^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$"))')
for alias in latest dev "$series" $names; do
    digest=$(manifest_digest "$alias")
    alias_version=''
    if [ "$digest" != null ]; then
        alias_version=$(jq -r '.annotations["org.opencontainers.image.version"] // ""' "$RELEASE_DIR/manifest.json")
        # Bind the claimed version to its immutable exact tag.
        if [ -n "$alias_version" ]; then
            jq -n --arg v "$alias_version" '$v' | jq -e -f tools/release/validate.jq >/dev/null
            claimed=$(manifest_digest "$alias_version")
            [ "$claimed" = "$digest" ] || { echo "Unverifiable alias $alias" >&2; exit 1; }
        fi
    fi
    aliases=$(jq -cn --argjson a "$aliases" --arg n "$alias" --arg d "$digest" --arg v "$alias_version" '$a + {($n):{digest:(if $d=="null" then null else $d end),version:$v}}')
done
jq -n --arg version "$version" --arg exact "$exact" --argjson tags "$tags" --argjson aliases "$aliases" \
    '{version:$version,exact:(if $exact=="null" then null else $exact end),tags:$tags,aliases:$aliases}'
