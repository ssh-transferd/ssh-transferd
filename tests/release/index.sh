#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/bin"
cat > "$t/bin/curl" <<'CURL'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in --output) body=$2; shift;; --dump-header) headers=$2; shift;; https:*) url=$1;; esac
    shift
done
cat >/dev/null
case "$url" in */manifests/sha256:index) source=$FIXTURES/index;; */manifests/sha256:att*) source=$FIXTURES/attestation;; *) exit 1;; esac
cp "$source" "$body"
printf 'Docker-Content-Digest: sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$headers"
printf 200
CURL
chmod +x "$t/bin/curl"
export PATH="$t/bin:$PATH" FIXTURES="$t" RELEASE_DIR="$t" REGISTRY_TOKEN=fixture-token
cat > "$t/index" <<'JSON'
{"schemaVersion":2,"manifests":[{"digest":"sha256:amd","platform":{"os":"linux","architecture":"amd64"}},{"digest":"sha256:arm","platform":{"os":"linux","architecture":"arm64"}},{"digest":"sha256:attamd","platform":{"os":"unknown","architecture":"unknown"},"annotations":{"vnd.docker.reference.type":"attestation-manifest","vnd.docker.reference.digest":"sha256:amd"}},{"digest":"sha256:attarm","platform":{"os":"unknown","architecture":"unknown"},"annotations":{"vnd.docker.reference.type":"attestation-manifest","vnd.docker.reference.digest":"sha256:arm"}}]}
JSON
cat > "$t/attestation" <<'JSON'
{"layers":[{"annotations":{"in-toto.io/predicate-type":"https://spdx.dev/Document"}},{"annotations":{"in-toto.io/predicate-type":"https://slsa.dev/provenance/v0.2"}}]}
JSON
tools/release/verify-index.sh sha256:index
cp "$t/index" "$t/complete"
jq 'del(.manifests[1])' "$t/complete" > "$t/index"
if tools/release/verify-index.sh sha256:index; then echo 'Accepted incomplete runtime index' >&2; exit 1; fi
cp "$t/complete" "$t/index"
printf '{"layers":[]}' > "$t/attestation"
if tools/release/verify-index.sh sha256:index; then echo 'Accepted missing attestations' >&2; exit 1; fi
echo 'PASS index runtime-platform and attestation checks'
