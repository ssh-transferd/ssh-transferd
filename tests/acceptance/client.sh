#!/bin/sh
# Shared Alpine client on macOS and Linux; Docker socket access is privileged.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd -P)
output=${ACCEPTANCE_OUTPUT_DIR:-$repo/.acceptance-runs}
umask 077
mkdir -p "$output"
output=$(CDPATH= cd -- "$output" && pwd -P)
run=$(mktemp -d "$output/client-XXXXXXXX")
case "$repo$output" in *,*) echo 'Comma in mount path is unsupported' >&2; exit 2;; esac
if [ -n "${DOCKER_CONTEXT:-}" ] || [ -z "${DOCKER_HOST:-}" ]; then
    endpoint=$(docker context inspect --format '{{.Endpoints.docker.Host}}')
else
    endpoint=$DOCKER_HOST
fi
case "$endpoint" in unix://*) ;; *) echo 'A local Docker Unix socket is required' >&2; exit 2;; esac
socket=${endpoint#unix://}
if [ -S /var/run/docker.sock ]; then socket=/var/run/docker.sock; fi
[ -S "$socket" ] || { echo 'Docker socket not found' >&2; exit 2; }
transfer=${ACCEPTANCE_TRANSFER_IMAGE:-}
local_transfer=''
if [ -z "$transfer" ]; then
    transfer=ssh-transferd-openssh-client:acceptance-$(basename "$run")
    local_transfer=$transfer
    docker build --no-cache --iidfile "$run/transfer-image.id" -t "$transfer" "$repo/clients/openssh-client"
else
    printf '%s\n' "$transfer" | grep -Eq '^ghcr\.io/ssh-transferd/openssh-client@sha256:[a-f0-9]{64}$' || { echo 'An immutable project client digest is required' >&2; exit 2; }
    docker pull "$transfer"
    docker image inspect --format '{{.Id}}' "$transfer" > "$run/transfer-image.id"
fi
trap '[ -z "$local_transfer" ] || docker image rm "$local_transfer" >/dev/null 2>&1 || :' EXIT
docker build --no-cache --build-arg "TRANSFER_CLIENT=$transfer" --iidfile "$run/client-image.id" -t ssh-transferd-acceptance:client "$repo/tests/acceptance/client"
[ -z "$local_transfer" ] || docker image rm "$local_transfer" >/dev/null
trap - EXIT
image=$(cat "$run/client-image.id")
transfer_id=$(cat "$run/transfer-image.id")
case "$(uname -s)" in
    Darwin) connect=host.docker.internal; network=bridge;;
    Linux) connect=''; network=host;;
    *) echo 'Only macOS and Linux hosts are supported' >&2; exit 2;;
esac
revision=$(git -C "$repo" rev-parse HEAD 2>/dev/null || :)
printf 'Client output directory: %s\n' "$run"
exec docker run --rm --network "$network" \
    --mount "type=bind,src=$socket,dst=/var/run/docker.sock" \
    --mount "type=bind,src=$repo,dst=$repo,readonly" \
    --mount "type=bind,src=$output,dst=$output" \
    --workdir "$repo" \
    --env "TMPDIR=$run" --env "ACCEPTANCE_RUN_DIR=$run" \
    --env "ACCEPTANCE_HOST_UID=$(id -u)" --env "ACCEPTANCE_HOST_GID=$(id -g)" \
    --env "SSH_TRANSFERD_CONNECT_HOST=$connect" \
    --env "SSH_TRANSFERD_ACCEPTANCE_CLIENT_IMAGE=$image" \
    --env "TEST_IMAGE=${TEST_IMAGE:-}" \
    --env "TEST_CLIENT_IMAGE=${TEST_CLIENT_IMAGE:-$transfer_id}" \
    --env "SSH_TRANSFERD_SOURCE_REVISION=$revision" \
    --env ACCEPTANCE_GHCR_USER --env ACCEPTANCE_GHCR_PASSWORD \
    "$image" "$@"
