#!/bin/sh
# Executed after OpenSSH chroot and privilege drop. Never evaluate client text.
set -eu
umask 022
case "${SSH_ORIGINAL_COMMAND-}" in
    '/usr/lib/ssh/sftp-server')
        if [ -f /etc/read-only ]; then
            exec /usr/lib/ssh/sftp-server -R -d /data -u 022
        fi
        exec /usr/lib/ssh/sftp-server -d /data -u 022
        ;;
    'rsync --server --daemon .')
        exec /usr/bin/rsync --server --daemon --config=/etc/rsyncd.conf .
        ;;
    *) printf '%s\n' 'Only SFTP, modern SCP and rsync daemon over SSH are allowed.' >&2; exit 126 ;;
esac
