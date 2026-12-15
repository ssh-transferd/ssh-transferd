#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/bin"
cat > "$t/bin/curl" <<'CURL'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in --output) body=$2; shift;; --dump-header) headers=$2; shift;; esac
    shift
done
cat >/dev/null
printf '%s\n' 'Docker-Content-Digest: sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' > "$headers"
printf '%s' "$BODY" > "$body"
printf '%s' "$STATUS"
CURL
chmod +x "$t/bin/curl"
export PATH="$t/bin:$PATH" RELEASE_DIR="$t" REGISTRY_TOKEN=disposable-test-token
. tools/release/registry.sh
export STATUS=200 BODY='{}'
[ "$(manifest_digest test)" = sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ]
STATUS=404; BODY='{"errors":[{"code":"MANIFEST_UNKNOWN"}]}'
[ "$(manifest_digest absent)" = null ]
for STATUS in 401 403 429 500; do
    export STATUS
    if manifest_digest test >/dev/null 2>&1; then echo "Accepted HTTP $STATUS" >&2; exit 1; fi
done
STATUS=404; BODY='<html>proxy failure</html>'
if manifest_digest test >/dev/null 2>&1; then echo 'Accepted ambiguous 404' >&2; exit 1; fi
echo 'PASS registry transport status classification'
