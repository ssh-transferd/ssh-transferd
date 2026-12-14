#!/bin/sh
# Build once from the exact binaries/libraries installed in the image.
set -eu
jail=${1:?jail destination required}
mkdir -p "$jail/bin" "$jail/usr/bin" "$jail/usr/lib/ssh" "$jail/etc" "$jail/dev"
mknod -m 0666 "$jail/dev/null" c 1 3
printf 'root:x:0:0:root:/:/bin/sh\n' > "$jail/etc/passwd"
printf 'root:x:0:\n' > "$jail/etc/group"
copy_binary() {
    src=$1; dst=$2
    cp -L "$src" "$jail$dst"
    chmod 0755 "$jail$dst"
    deps=$(ldd "$src" 2>&1) || { printf '%s\n' "$deps" >&2; exit 1; }
    printf '%s\n' "$deps" | awk '{for(i=1;i<=NF;i++) if($i ~ /^\//) print $i}' | sort -u | while IFS= read -r lib; do
        [ -f "$lib" ] || exit 1
        mkdir -p "$jail$(dirname "$lib")"
        cp -L "$lib" "$jail$lib"
    done
}
copy_binary /bin/busybox /bin/sh
copy_binary /usr/bin/rsync /usr/bin/rsync
copy_binary /usr/lib/ssh/sftp-server /usr/lib/ssh/sftp-server
cp "$(dirname "$0")/transfer-gate.sh" "$jail/usr/bin/transfer-gate"
chmod 0755 "$jail/usr/bin/transfer-gate"
chown -R 0:0 "$jail"
chmod -R go-w "$jail"
chmod 0666 "$jail/dev/null"
