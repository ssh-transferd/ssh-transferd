#!/bin/sh
# Keep registry credentials and writes confined to the two project packages.
GHCR_PACKAGE=${GHCR_PACKAGE:-ssh-transferd/ssh-transferd}
case "$GHCR_PACKAGE" in
    ssh-transferd/ssh-transferd|ssh-transferd/openssh-client) ;;
    *) echo 'Unauthorized release package' >&2; exit 1;;
esac
GHCR_IMAGE=ghcr.io/$GHCR_PACKAGE
export GHCR_PACKAGE GHCR_IMAGE
