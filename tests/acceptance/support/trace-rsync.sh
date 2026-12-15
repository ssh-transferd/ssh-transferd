#!/bin/sh
# Test-client instrumentation only. Do not trace reads of generated private keys.
set -eu
umask 077
: "${TRACE_ROOT:?private trace output directory required}"
: "${TRACE_MODE:?processes or full required}"
case "$TRACE_MODE" in processes|full) ;; *) echo 'Invalid TRACE_MODE' >&2; exit 2;; esac
mkdir -p "$TRACE_ROOT"
trace=$(mktemp -d "$TRACE_ROOT/rsync-XXXXXXXX")
if [ "$TRACE_MODE" = full ]; then
    exec strace -ff -ttt -s 256 -o "$trace/process" \
        -e trace=%process,%signal,write,close,poll,ppoll,select,pselect6 /usr/bin/rsync "$@"
fi
# Leave SSH untraced to reduce scheduling changes; record rsync's child signals.
exec strace -ttt -s 256 -o "$trace/rsync" \
    -e trace=%process,%signal /usr/bin/rsync "$@"
