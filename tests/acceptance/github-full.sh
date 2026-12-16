#!/bin/sh
set -eu
# GitHub runners may supply Docker Hub credentials; public pulls need none.
umask 077
private_config=$(mktemp -d "${RUNNER_TEMP:?}/acceptance-docker.XXXXXXXX")
trap 'rm -rf "$private_config"' EXIT
export DOCKER_CONFIG=$private_config
printf '%s\n' '{"auths":{}}' > "$DOCKER_CONFIG/config.json"
if [ "$IMAGE" = local ]; then
    docker build --pull --no-cache -t ssh-transferd:acceptance .
    set -- --local-image ssh-transferd:acceptance
else
    set -- --image "$IMAGE"
fi
if [ -n "$FILTER" ]; then set -- "$@" --filter "$FILTER"; fi
if [ "$DEBUG" = true ]; then set -- "$@" --debug --archive-log; fi
tests/acceptance/run.sh "$@" --suite full --storage "$STORAGE"
