#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
d=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
state() { jq -n --arg v "$1" --arg d "$d" --argjson tags "$2" '{version:$v,candidate:$d,exact:null,tags:$tags,aliases:{}}'; }
check() { state "$1" "$2" | jq -f tools/release/policy.jq | jq -e --argjson want "$3" '.promote==$want' >/dev/null; }
check 0.1.3 '[]' '["0.1","latest"]'
check 0.1.4-alpha.1 '[]' '["dev"]'
check 0.1.4-beta.1 '[]' '["dev"]'
check 0.1.4-rc.10 '["0.1.4-rc.2"]' '["dev"]'
check 0.1.4-rc.2 '["0.1.4-rc.10"]' '[]'
check 0.1.2 '["0.1.3"]' '[]'
check 0.1.4 '["0.2.0"]' '["0.1"]'
for bad in 01.2.3 1.2 1.2.3+build 1.2.3-01 1.2.3- ''; do
    if printf '%s\n' "$bad" | jq -R -e -f tools/release/validate.jq >/dev/null 2>&1; then echo "Accepted invalid version: $bad" >&2; exit 1; fi
done
state 0.1.3 '[]' | jq --arg d "$d" '.exact=$d' | jq -f tools/release/policy.jq | jq -e '.write_exact==false' >/dev/null
if state 0.1.3 '[]' | jq '.exact="sha256:bbbb"' | jq -e -f tools/release/policy.jq >/dev/null 2>&1; then exit 1; fi
if state 0.1.3 '[]' | jq '.aliases.latest={digest:"sha256:bbbb",version:""}' | jq -e -f tools/release/policy.jq >/dev/null 2>&1; then exit 1; fi
echo 'PASS release version and alias policy'
