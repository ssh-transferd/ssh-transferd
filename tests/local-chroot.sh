#!/bin/sh
# Optional Linux/GNU root test, without Docker or SSH. Uses the host rsync.
set -eu
[ "$(id -u)" = 0 ] || { echo 'Requires root on Linux' >&2; exit 1; }
cd "$(dirname "$0")/.."
root=$(mktemp -d); trap 'rm -rf "$root"' EXIT
export TEST_ROOT=$root
mkdir "$root/src" "$root/out"
printf 'hello from client\n' > "$root/src/sample.txt"
for spec in alice:10001:rw bob:10002:ro; do
    name=${spec%%:*}; rest=${spec#*:}; uid=${rest%%:*}; mode=${rest#*:}
    jail=$root/$name
    mkdir -p "$jail/bin" "$jail/usr/bin" "$jail/etc" "$jail/data"
    for bin in /bin/sh /usr/bin/rsync; do
        cp -L "$bin" "$jail$bin"
        ldd "$bin" | awk '{for(i=1;i<=NF;i++) if($i ~ /^\//) print $i}' | sort -u | while IFS= read -r lib; do
            mkdir -p "$jail$(dirname "$lib")"; cp -L "$lib" "$jail$lib"
        done
    done
    cp scripts/transfer-gate.sh "$jail/usr/bin/transfer-gate"
    printf 'root:x:0:0:root:/:/bin/sh\n%s:x:%s:%s::/:/bin/sh\n' "$name" "$uid" "$uid" > "$jail/etc/passwd"
    printf 'root:x:0:\n%s:x:%s:\n' "$name" "$uid" > "$jail/etc/group"
    scripts/render-rsync-config.sh "$mode" > "$jail/etc/rsyncd.conf"
    printf 'private %s\n' "$name" > "$jail/data/private.txt"
    chown -R "$uid:$uid" "$jail/data"; chmod 0700 "$jail/data"
done
cat > "$root/rsh" <<'RSH'
#!/bin/sh
set -eu
[ "$1" = -l ]; name=$2; shift 3
case "$name" in alice) uid=10001;; bob) uid=10002;; *) exit 1;; esac
export SSH_ORIGINAL_COMMAND="$*"
exec chroot --userspec="$uid:$uid" --groups="$uid" "$TEST_ROOT/$name" /usr/bin/transfer-gate
RSH
chmod +x "$root/rsh"
negative() { if "$@" >"$root/negative.log" 2>&1; then echo "UNEXPECTED SUCCESS: $*" >&2; exit 1; fi; }
rsync -a -e "$root/rsh" "$root/src/" alice@local::data/
rsync -a -e "$root/rsh" alice@local::data/sample.txt "$root/out/"
cmp "$root/src/sample.txt" "$root/out/sample.txt"
rsync -rt -e "$root/rsh" bob@local::data/private.txt "$root/out/bob.txt"
grep -q 'private bob' "$root/out/bob.txt"
negative rsync -rt -e "$root/rsh" "$root/src/" bob@local::data/
negative rsync -rt -e "$root/rsh" alice@local::bob/ "$root/out/"
negative rsync -rt -e "$root/rsh" alice@local::data/../../bob/data/private.txt "$root/out/leak.txt"
[ ! -e "$root/bob/data/sample.txt" ]
ln -s /etc/passwd "$root/src/link"
rsync -rtl -e "$root/rsh" "$root/src/" alice@local::data/
[ "$(readlink "$root/alice/data/link")" = /rsyncd-munged//etc/passwd ]
negative env SSH_ORIGINAL_COMMAND=id chroot --userspec=10001:10001 --groups=10001 "$root/alice" /usr/bin/transfer-gate
# Resume using an already existing partial basis file, not a simulated disconnect.
dd if=/dev/urandom of="$root/src/large" bs=1024 count=1024 status=none
mkdir "$root/alice/data/.rsync-partial"
dd if="$root/src/large" of="$root/alice/data/.rsync-partial/large" bs=1024 count=512 status=none
chown -R 10001:10001 "$root/alice/data/.rsync-partial"
LC_ALL=C rsync -rt --stats --partial-dir=.rsync-partial -e "$root/rsh" "$root/src/large" alice@local::data/ > "$root/stats"
cmp "$root/src/large" "$root/alice/data/large"
awk '/^Matched data:/ {gsub(/,/,"",$3); if($3>0) ok=1} END{exit !ok}' "$root/stats"
echo 'PASS actual rsync protocol in non-root Linux chroots: rw, ro, isolation, symlink munging, command rejection, partial-file delta reuse'
