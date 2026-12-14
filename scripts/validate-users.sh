#!/bin/sh
set -eu
# Canonicalize defaults; reject account collisions, not key collisions.
awk -F: '
    /^[[:space:]]*($|#)/ {next}
    {sub(/\r$/, "")}
    NF==4 { $0=$0 ":key" }
    NF!=5 || $1 !~ /^[a-z][a-z0-9_-]*$/ || length($1)>32 || $2 !~ /^[1-9][0-9]*$/ || $3 !~ /^[1-9][0-9]*$/ || $2<1000 || $2>60000 || $3<1000 || $3>60000 || $4 !~ /^(ro|rw)$/ || $5 !~ /^(key|password|key-or-password|key-and-password)$/ { print "Invalid users.conf line " NR > "/dev/stderr"; bad=1; next }
    seenname[$1]++ || seenuid[$2]++ || seengid[$3]++ {print "Duplicate account name/UID/GID at line " NR > "/dev/stderr"; bad=1; next}
    {print; count++}
    END {if(bad || !count) exit 1}
' "${1:?users.conf required}"
