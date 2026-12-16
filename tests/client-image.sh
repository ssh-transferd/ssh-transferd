#!/bin/sh
# Docker-only checks of the distributable client, without host credentials.
set -eu
image=${TEST_CLIENT_IMAGE:-ssh-transferd-openssh-client:local}
[ "$(docker run --rm "$image" id -u)" = 1000 ]
[ "$(docker run --rm -e CLIENT_UID=13741 -e CLIENT_GID=15329 "$image" id -u)" = 13741 ]
[ "$(docker run --rm -e CLIENT_UID=13741 -e CLIENT_GID=15329 "$image" id -g)" = 15329 ]
docker run --rm "$image" sh -ec 'ssh -V; rsync --version; command -v scp; command -v sftp; test ! -x /usr/sbin/sshd; test ! -x /usr/bin/perl; test ! -x /usr/bin/python3; test ! -x /usr/local/bin/docker; test -w "$HOME"' >/dev/null
for value in 0 -1 bad '1;id' 2147483648 65534; do
    if docker run --rm -e "CLIENT_UID=$value" "$image" true >/dev/null 2>&1; then
        echo 'Accepted invalid client UID' >&2; exit 1
    fi
done
if docker run --rm -e CLIENT_GID=0 "$image" true >/dev/null 2>&1; then exit 1; fi
if docker run --rm --user 13741:15329 "$image" true >/dev/null 2>&1; then exit 1; fi
[ "$(printf 'synthetic input\n' | docker run --rm -i "$image" cat)" = 'synthetic input' ]
[ "$(docker run --rm "$image" printf '%s' 'argument with spaces')" = 'argument with spaces' ]
if docker run --rm "$image" sh -c 'exit 17'; then exit 1; else [ "$?" = 17 ]; fi
echo 'PASS client tools, non-root execution, UID/GID, home, stdin, argv and exit status'
