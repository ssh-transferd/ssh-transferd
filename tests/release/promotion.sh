#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/bin" "$t/manifests"
export RELEASE_DIR="$t" FIXTURES="$t" REGISTRY_TOKEN=fixture-token
d=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export CANDIDATE_DIGEST="$d"
jq -n '{schemaVersion:2,manifests:[
 {digest:"sha256:amd",platform:{os:"linux",architecture:"amd64"}},
 {digest:"sha256:arm",platform:{os:"linux",architecture:"arm64"}},
 {digest:"sha256:att",annotations:{"vnd.docker.reference.type":"attestation-manifest","vnd.docker.reference.digest":"sha256:amd"}},
 {digest:"sha256:att",annotations:{"vnd.docker.reference.type":"attestation-manifest","vnd.docker.reference.digest":"sha256:arm"}}]}' > "$t/manifests/$d"
printf '{"layers":[{"annotations":{"in-toto.io/predicate-type":"https://spdx.dev/Document"}},{"annotations":{"in-toto.io/predicate-type":"https://slsa.dev/provenance/v0.2"}}]}' > "$t/manifests/sha256:att"
cat > "$t/bin/curl" <<'CURL'
#!/bin/sh
while [ "$#" -gt 0 ]; do
 case "$1" in --output) body=$2; shift;; --dump-header) headers=$2; shift;; https:*) url=$1;; esac; shift
done
cat >/dev/null
ref=${url##*/}
if [ -f "$FIXTURES/manifests/$ref" ]; then
 cp "$FIXTURES/manifests/$ref" "$body"
 printf 'Docker-Content-Digest: %s\n' "${READ_DIGEST:-$CANDIDATE_DIGEST}" > "$headers"
 printf 200
else
 printf '{"errors":[{"code":"MANIFEST_UNKNOWN"}]}' > "$body"; : > "$headers"; printf 404
fi
CURL
cat > "$t/bin/docker" <<'DOCKER'
#!/bin/sh
printf '%s\n' "$*" >> "$FIXTURES/writes"
while [ "$1" != --tag ]; do shift; done
ref=${2##*:}
cp "$FIXTURES/manifests/$CANDIDATE_DIGEST" "$FIXTURES/manifests/$ref"
DOCKER
chmod +x "$t/bin/curl" "$t/bin/docker"
export PATH="$t/bin:$PATH"
jq -n '{version:"0.1.3",exact:null,tags:[],aliases:{}}' > "$t/before.json"
tools/release/promote.sh 0.1.3 >/dev/null
[ "$(wc -l < "$t/writes" | tr -d ' ')" = 3 ]
grep -F -- "--tag ghcr.io/${GHCR_PACKAGE:-ssh-transferd/ssh-transferd}:0.1.3" "$t/writes" >/dev/null
# Identical exact tags are not rewritten; only eligible aliases are repaired.
jq --arg d "$d" '.exact=$d' "$t/before.json" > "$t/new"; mv "$t/new" "$t/before.json"
: > "$t/writes"
tools/release/promote.sh 0.1.3 >/dev/null
[ "$(wc -l < "$t/writes" | tr -d ' ')" = 2 ]
# A changed registry digest must stop before any tag write.
export READ_DIGEST=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
: > "$t/writes"
if tools/release/promote.sh 0.1.3 >/dev/null 2>&1; then echo 'Accepted digest divergence' >&2; exit 1; fi
[ ! -s "$t/writes" ]
echo 'PASS publication simulation, idempotent exact tag and digest divergence'
