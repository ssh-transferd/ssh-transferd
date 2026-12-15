#!/bin/sh
set -eu
case "${1-}" in ro) ro=yes;; rw) ro=no;; *) exit 1;; esac
cat <<CONFIG
use chroot = no
numeric ids = yes
timeout = 600
reverse lookup = no
[data]
    path = /data
    list = yes
    read only = $ro
    munge symlinks = yes
CONFIG
