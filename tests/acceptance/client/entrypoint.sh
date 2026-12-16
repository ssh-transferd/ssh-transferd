#!/bin/sh
set -eu
umask 077
: "${ACCEPTANCE_RUN_DIR:?}"
: "${ACCEPTANCE_HOST_UID:?}"
: "${ACCEPTANCE_HOST_GID:?}"
# Only this invocation's new private directory is made readable by its creator.
cleanup() {
    result=$?
    trap - EXIT
    if [ -n "${private_config:-}" ]; then rm -rf "$private_config"; fi
    chown -hR -P "$ACCEPTANCE_HOST_UID:$ACCEPTANCE_HOST_GID" "$ACCEPTANCE_RUN_DIR" || result=1
    exit "$result"
}
trap cleanup EXIT
if [ -n "${ACCEPTANCE_GHCR_PASSWORD:-}" ]; then
    : "${ACCEPTANCE_GHCR_USER:?registry username required}"
    private_config=$(mktemp -d /tmp/acceptance-docker-config.XXXXXXXX)
    export DOCKER_CONFIG=$private_config
    printf '%s' "$ACCEPTANCE_GHCR_PASSWORD" |
        docker login ghcr.io --username "$ACCEPTANCE_GHCR_USER" --password-stdin >/dev/null
    unset ACCEPTANCE_GHCR_PASSWORD
fi
cp /opt/acceptance-client/versions.txt "$ACCEPTANCE_RUN_DIR/client-versions.txt"
printf 'Acceptance client: %s\n' "$SSH_TRANSFERD_ACCEPTANCE_CLIENT_IMAGE"
cat /opt/acceptance-client/versions.txt
"$@" &
child=$!
trap 'kill -TERM "$child" 2>/dev/null || :; wait "$child" || :; exit 143' TERM
trap 'kill -INT "$child" 2>/dev/null || :; wait "$child" || :; exit 130' INT
wait "$child"
