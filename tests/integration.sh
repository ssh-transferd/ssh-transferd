#!/bin/sh
# Full test on Docker; isolated container, volumes, config, keys and random local port.
set -eu
for cmd in docker rsync ssh ssh-keygen scp sftp; do command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 1; }; done
src=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
root=$(mktemp -d); project=ssh-transferd-test-$$; image=${TEST_IMAGE:-$project:local}; built=no
names='alice bob charlie either both'; container=$project
cleanup() { rc=$?; trap - EXIT; if [ "$rc" -ne 0 ]; then docker logs "$container" 2>/dev/null || :; fi; docker rm -f "$container" >/dev/null 2>&1 || :; for n in $names hostkeys; do docker volume rm "$project-$n" >/dev/null 2>&1 || :; done; if [ "$built" = yes ]; then docker image rm "$image" >/dev/null 2>&1 || :; fi; rm -rf "$root"; exit "$rc"; }
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
if [ -z "${TEST_IMAGE:-}" ]; then docker build --pull -t "$image" "$src"; built=yes; fi
mkdir -p "$root/config/keys" "$root/keys" "$root/out" "$root/secrets"
cat > "$root/config/users.conf" <<'USERS'
alice:10001:10001:rw:key
bob:10002:10002:ro:key
charlie:10003:10003:rw:password
either:10004:10004:rw:key-or-password
both:10005:10005:rw:key-and-password
USERS
for n in alice bob extra either both; do ssh-keygen -q -t ed25519 -N '' -f "$root/keys/$n"; done
for n in alice bob either both; do mkdir "$root/config/keys/$n"; cp "$root/keys/$n.pub" "$root/config/keys/$n/workstation.pub"; done
cp "$root/keys/extra.pub" "$root/config/keys/alice/extra.pub"
cp "$root/keys/alice.pub" "$root/config/keys/bob/shared.pub"
# Deliberate duplicate within a user too; no special processing expected.
cp "$root/keys/alice.pub" "$root/config/keys/alice/duplicate.pub"
for n in charlie either both; do
    # Public disposable fixture ONLY: test-only-password, not a production credential.
    printf '%s\n' '$6$sshtransferdtest$By6BFUz0eDfAsai9t76rfaMiJIAtOYYymZ0peTO2CXoPq1NFFq.8h3xhp0U7vWBUoHnFDZaG8Hw6h.0WHRRzk.' > "$root/secrets/$n.hash"
done
chmod 0700 "$root/secrets"; chmod 0600 "$root/secrets/"*.hash
printf 'payload\n' > "$root/payload"
uid=10000
for n in $names; do
    uid=$((uid+1)); docker volume create "$project-$n" >/dev/null
    docker run --rm --entrypoint /bin/sh -v "$project-$n:/init" "$image" -c 'printf "private %s\n" "$1" > /init/private.txt; chown "$2:$2" /init /init/private.txt; chmod 0700 /init; chmod 0600 /init/private.txt' sh "$n" "$uid"
done
docker volume create "$project-hostkeys" >/dev/null
docker run -d --name "$container" --security-opt no-new-privileges:true -p 127.0.0.1::22 \
    -v "$root/config:/config:ro" -v "$root/secrets:/run/secrets:ro" -v "$project-hostkeys:/hostkeys" \
    -v "$project-alice:/jails/alice/data:rw" -v "$project-bob:/jails/bob/data:ro" \
    -v "$project-charlie:/jails/charlie/data:rw" -v "$project-either:/jails/either/data:rw" -v "$project-both:/jails/both/data:rw" "$image" >/dev/null
port=$(docker port "$container" 22/tcp | head -1 | sed 's/.*://')
n=0; until docker exec "$container" test -s /run/sshd/sshd.pid; do n=$((n+1)); [ "$n" -lt 30 ]; sleep 1; done
hostkey=$(docker exec "$container" cat /hostkeys/ssh_host_ed25519_key.pub)
printf '[127.0.0.1]:%s %s\n' "$port" "$hostkey" > "$root/known_hosts"
cat > "$root/ssh_config" <<CONFIG
Host *
  HostName 127.0.0.1
  Port $port
  StrictHostKeyChecking yes
  UserKnownHostsFile $root/known_hosts
  GlobalKnownHostsFile /dev/null
  IdentitiesOnly yes
  IdentityAgent none
  ConnectTimeout 5
  NumberOfPasswordPrompts 1
CONFIG
export SSH_ASKPASS="$root/askpass" SSH_ASKPASS_REQUIRE=force DISPLAY=ssh-transferd-test
cat > "$root/askpass" <<'ASK'
#!/bin/sh
printf '%s\n' "${TEST_PASSWORD:-test-only-password}"
ASK
chmod 0700 "$root/askpass"
negative() { if "$@" >"$root/negative.log" 2>&1; then echo "UNEXPECTED SUCCESS: $*" >&2; exit 1; fi; }
# All clients share one source IP. Let OpenSSH's default five-second authfail
# and invaliduser penalties expire so expected failures cannot accumulate and
# block later tests (or make another negative test pass for the wrong reason).
negative_auth() { negative "$@"; sleep 6; }
remote() { key=$1; shift; rsync -e "ssh -F $root/ssh_config -o BatchMode=yes -i $root/keys/$key" "$@"; }
password_remote() { rsync -e "ssh -F $root/ssh_config -o PreferredAuthentications=password -o PubkeyAuthentication=no" "$@"; }
both_remote() { rsync -e "ssh -F $root/ssh_config -i $root/keys/both" "$@"; }
sftp_cmd() { key=$1; user=$2; shift 2; printf '%s\n' "$@" | sftp -F "$root/ssh_config" -o BatchMode=yes -i "$root/keys/$key" -b - "$user@127.0.0.1"; }
scp_cmd() { key=$1; shift; scp -F "$root/ssh_config" -o BatchMode=yes -i "$root/keys/$key" "$@"; }
remote alice -a "$root/payload" alice@127.0.0.1::data/from-rsync
sftp_cmd alice alice "get /data/from-rsync $root/out/sftp-get" "put $root/payload /data/from-sftp"
scp_cmd alice "$root/payload" alice@127.0.0.1:/data/from-scp
remote extra -rt alice@127.0.0.1::data/from-sftp "$root/out/rsync-get"
scp_cmd alice alice@127.0.0.1:/data/from-scp "$root/out/scp-get"
for f in sftp-get rsync-get scp-get; do cmp "$root/payload" "$root/out/$f"; done
remote alice -rt bob@127.0.0.1::data/private.txt "$root/out/shared-key"
grep -q 'private bob' "$root/out/shared-key"
remote bob -rt bob@127.0.0.1::data/private.txt "$root/out/bob"
sftp_cmd bob bob "get /data/private.txt $root/out/bob-sftp"
scp_cmd bob bob@127.0.0.1:/data/private.txt "$root/out/bob-scp"
negative_auth remote extra -rt bob@127.0.0.1::data/private.txt "$root/out/wrong-key"
negative remote bob -rt "$root/payload" bob@127.0.0.1::data/no
negative sftp_cmd bob bob "put $root/payload /data/no"
negative sftp_cmd bob bob 'rm /data/private.txt'
negative scp_cmd bob "$root/payload" bob@127.0.0.1:/data/no
negative remote alice -rt alice@127.0.0.1::bob/ "$root/out/no"
negative remote alice -rt alice@127.0.0.1::data/../../bob/data/private.txt "$root/out/no"
negative sftp_cmd alice alice "get /../bob/data/private.txt $root/out/no"
negative ssh -F "$root/ssh_config" -o BatchMode=yes -i "$root/keys/alice" alice@127.0.0.1 id
negative ssh -F "$root/ssh_config" -o BatchMode=yes -i "$root/keys/alice" -W 127.0.0.1:22 alice@127.0.0.1
negative_auth remote alice -rt root@127.0.0.1::data/private.txt "$root/out/no"
password_remote -rt "$root/payload" charlie@127.0.0.1::data/from-password
negative_auth remote alice -rt charlie@127.0.0.1::data/private.txt "$root/out/no"
TEST_PASSWORD=wrong; export TEST_PASSWORD
negative_auth password_remote -rt charlie@127.0.0.1::data/private.txt "$root/out/no"
unset TEST_PASSWORD
negative_auth password_remote -rt alice@127.0.0.1::data/private.txt "$root/out/no"
remote either -rt "$root/payload" either@127.0.0.1::data/key
password_remote -rt "$root/payload" either@127.0.0.1::data/password
negative_auth remote both -rt both@127.0.0.1::data/private.txt "$root/out/no"
negative_auth password_remote -rt both@127.0.0.1::data/private.txt "$root/out/no"
both_remote -rt "$root/payload" both@127.0.0.1::data/both
# Interrupted upload: send part of an 8 MiB file and resume with the same options.
dd if=/dev/urandom of="$root/large" bs=1024 count=8192 2>/dev/null
rsync -e "ssh -F $root/ssh_config -o BatchMode=yes -i $root/keys/alice" -rt --partial-dir=.rsync-partial --bwlimit=256 "$root/large" alice@127.0.0.1::data/ &
pid=$!
# Wait for received data rather than assuming SSH connected within five seconds.
n=0
until docker exec "$container" sh -c 'for f in /jails/alice/data/.large.*; do [ ! -s "$f" ] || exit 0; done; exit 1'; do
    n=$((n+1)); [ "$n" -lt 30 ] || { kill -TERM "$pid"; wait "$pid" || :; echo 'Upload did not start' >&2; exit 1; }; sleep 1
done
kill -TERM "$pid"; if wait "$pid"; then echo "Expected interrupted transfer" >&2; exit 1; fi
# Confirm actual partial data survived, and that rsync reuses it.
n=0
until docker exec "$container" test -s /jails/alice/data/.rsync-partial/large; do
    n=$((n+1)); [ "$n" -lt 30 ] || { echo 'Partial upload was not preserved' >&2; exit 1; }; sleep 1
done
LC_ALL=C remote alice -rt --stats --partial-dir=.rsync-partial "$root/large" alice@127.0.0.1::data/ > "$root/resume-stats"
awk '/^Matched data:/ {gsub(/,/,"",$3); if($3>0) ok=1} END{exit !ok}' "$root/resume-stats"
remote alice -rt alice@127.0.0.1::data/large "$root/out/large"; cmp "$root/large" "$root/out/large"
# Revocation and same host identity on restart; source duplicate never rewritten.
rm "$root/config/keys/alice/extra.pub"
docker restart "$container" >/dev/null
# Docker may assign a different ephemeral host port after a restart.
port=$(docker port "$container" 22/tcp | head -1 | sed 's/.*://')
sed "s/^  Port .*/  Port $port/" "$root/ssh_config" > "$root/ssh_config.new"
mv "$root/ssh_config.new" "$root/ssh_config"
printf '[127.0.0.1]:%s %s\n' "$port" "$hostkey" > "$root/known_hosts"
n=0; until remote alice -rt alice@127.0.0.1::data/from-rsync "$root/out/restart"; do n=$((n+1)); [ "$n" -lt 30 ]; sleep 1; done
cmp "$root/payload" "$root/out/restart"
negative remote extra -rt alice@127.0.0.1::data/private.txt "$root/out/no"
[ "$(docker exec "$container" cat /hostkeys/ssh_host_ed25519_key.pub)" = "$hostkey" ]
cmp "$root/config/keys/alice/workstation.pub" "$root/config/keys/alice/duplicate.pub"
echo 'PASS full Docker/OpenSSH/SFTP/SCP/rsync integration'
