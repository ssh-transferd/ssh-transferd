#!/bin/sh
# Only generated account/home state is changed; never chown a mounted work tree.
set -eu
fail() { printf 'Client: %s\n' "$*" >&2; exit 2; }
if [ "$(id -u)" != 0 ]; then
    id -un >/dev/null 2>&1 || fail 'Use CLIENT_UID and CLIENT_GID instead of an unknown --user UID'
    exec "$@"
fi
uid=${CLIENT_UID:-1000}
gid=${CLIENT_GID:-1000}
for value in "$uid" "$gid"; do
    case "$value" in ''|*[!0-9]*) fail 'UID and GID must be positive integers';; esac
    [ "${#value}" -le 10 ] && [ "$value" -gt 0 ] && [ "$value" -le 2147483647 ] || fail 'UID or GID out of range'
done
name=$(awk -F: -v uid="$uid" '$3==uid {print $1; exit}' /etc/passwd)
if [ -n "$name" ]; then
    [ "$name" = transfer ] || fail 'Requested UID is already reserved in the image'
    [ "$(id -g transfer)" = "$gid" ] || fail 'Use a new container when changing UID or GID'
    home=$(awk -F: '$1=="transfer" {print $6}' /etc/passwd)
else
    ! id transfer >/dev/null 2>&1 || fail 'Use a new container when changing UID'
    group=$(awk -F: -v gid="$gid" '$3==gid {print $1; exit}' /etc/group)
    if [ -z "$group" ]; then group=transfer; addgroup -g "$gid" "$group"; fi
    home=$(mktemp -d /tmp/openssh-client-home-XXXXXXXX)
    adduser -D -H -u "$uid" -G "$group" -h "$home" -s /bin/sh transfer
    chown "$uid:$gid" "$home"
    chmod 0700 "$home"
fi
export HOME="$home" USER=transfer LOGNAME=transfer
exec /sbin/su-exec "$uid:$gid" "$@"
