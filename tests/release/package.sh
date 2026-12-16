#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
for package in ssh-transferd/ssh-transferd ssh-transferd/openssh-client; do
    actual=$(GHCR_PACKAGE="$package" sh -c '. tools/release/package.sh; printf "%s" "$GHCR_IMAGE"')
    [ "$actual" = "ghcr.io/$package" ]
done
for package in bad 'ssh-transferd/openssh-client/../other' 'other/openssh-client'; do
    if GHCR_PACKAGE="$package" sh -c '. tools/release/package.sh' >/dev/null 2>&1; then
        echo 'Accepted unauthorized package' >&2; exit 1
    fi
done
# Authentication must request a bearer for the selected package, never its peer.
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
mkdir "$temp/bin"
cat > "$temp/bin/curl" <<'CURL'
#!/bin/sh
cat >/dev/null
printf '%s\n' "$@" > "$AUTH_ARGS"
printf '{"token":"disposable-package-fixture"}'
CURL
chmod +x "$temp/bin/curl"
PATH="$temp/bin:$PATH" AUTH_ARGS="$temp/args" GITHUB_ENV="$temp/env" \
    GHCR_PACKAGE=ssh-transferd/openssh-client RELEASE_DIR="$temp" \
    GHCR_USER=fixture GHCR_PASSWORD=fixture sh tools/release/auth.sh >/dev/null
grep -F 'scope=repository:ssh-transferd/openssh-client:pull,push' "$temp/args" >/dev/null
[ "$(cat "$temp/env")" = REGISTRY_TOKEN=disposable-package-fixture ]
echo 'PASS release package selection allowlist'
