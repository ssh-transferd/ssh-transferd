#!/bin/sh
# Capture rsync transport argv without connecting to any remote host.
set -eu
if [ "${1-}" = --transport ]; then
    shift
    printf "ARG <%s>\n" "$@" >> "$CAPTURE_LOG"
    exit 93
fi
client=${1:-rsync}
output=${2:?output directory required}
mkdir -p "$output"
output=$(cd "$output" && pwd -P)
script=$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
printf "synthetic payload\n" > "$work/payload"
"$client" --version > "$output/version.txt" 2>&1
export CAPTURE_LOG="$output/commands.txt"
: > "$CAPTURE_LOG"
for path in /data/ data/ . / "" "/data/a b" "/data/a'b" "/data/é" "/data/*"; do
    for opts in "-av" "-avz" "-avn" "-av --delete" "-av -s" "-av --old-args"; do
        printf "CASE options=%s path=<%s>\n" "$opts" "$path" >> "$CAPTURE_LOG"
        # Options are a fixed local test corpus, never client-supplied command text.
        set -- $opts
        "$client" "$@" -e "$script --transport" "$work/payload" "alice@capture:$path" >> "$output/client.txt" 2>&1 || :
        "$client" "$@" -e "$script --transport" "alice@capture:$path" "$work/out" >> "$output/client.txt" 2>&1 || :
    done
done
