#!/bin/sh
# Real public-client transfers using only fresh, disposable fixtures.
set -eu
: "${TEST_IMAGE:?server image required}"
: "${TEST_CLIENT_IMAGE:?client image required}"
root=$(mktemp -d)
project=client-transfer-$(basename "$root" | tr '[:upper:]_' '[:lower:]-')
cleanup() {
    result=$?
    trap - EXIT
    docker rm -f "$project" >/dev/null 2>&1 || :
    for role in alice bob hostkeys; do docker volume rm "$project-$role" >/dev/null 2>&1 || :; done
    rm -rf "$root"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$root/config/keys/alice" "$root/config/keys/bob" "$root/identity" "$root/work"
printf 'alice:10001:10001:rw:key\nbob:10002:10002:ro:key\n' > "$root/config/users.conf"
ssh-keygen -q -t ed25519 -N '' -f "$root/identity/key"
cp "$root/identity/key.pub" "$root/config/keys/alice/test.pub"
cp "$root/identity/key.pub" "$root/config/keys/bob/test.pub"
printf 'client interoperability bytes\n' > "$root/work/payload"
chown -R 13741:15329 "$root/identity" "$root/work"
chmod 0755 "$root"
for role in alice bob hostkeys; do docker volume create "$project-$role" >/dev/null; done
for spec in alice:10001 bob:10002; do
    role=${spec%:*}; uid=${spec#*:}
    docker run --pull=never --rm --entrypoint sh -v "$project-$role:/data" "$TEST_IMAGE" -ec \
        'printf "private fixture\n" > /data/private; chown -R "$1:$1" /data; chmod 0700 /data; chmod 0600 /data/private' sh "$uid"
done
docker run --pull=never -d --name "$project" --security-opt no-new-privileges:true -p 127.0.0.1::22 \
    -v "$root/config:/config:ro" -v "$project-hostkeys:/hostkeys" \
    -v "$project-alice:/jails/alice/data:rw" -v "$project-bob:/jails/bob/data:ro" "$TEST_IMAGE" >/dev/null
attempt=0
until docker exec "$project" test -s /run/sshd/sshd.pid; do
    attempt=$((attempt+1)); [ "$attempt" -lt 40 ] || exit 1; sleep .25
done
port=$(docker port "$project" 22/tcp | head -1 | sed 's/.*://')
host=127.0.0.1; network=host
if [ "${SSH_TRANSFERD_CONNECT_HOST:-}" = host.docker.internal ]; then host=host.docker.internal; network=bridge; fi
hostkey=$(docker exec "$project" cat /hostkeys/ssh_host_ed25519_key.pub)
printf '[%s]:%s %s\n' "$host" "$port" "$hostkey" > "$root/identity/known_hosts"
cat > "$root/identity/config" <<CONFIG
Host *
    Port $port
    IdentityFile /identity/key
    IdentitiesOnly yes
    IdentityAgent none
    UserKnownHostsFile /identity/known_hosts
    GlobalKnownHostsFile /dev/null
    StrictHostKeyChecking yes
    BatchMode yes
    ConnectTimeout 5
CONFIG
chmod 0644 "$root/identity/config" "$root/identity/known_hosts"
client() {
    docker run --pull=never --rm -i --network "$network" \
        -e CLIENT_UID=13741 -e CLIENT_GID=15329 \
        --mount "type=bind,src=$root/identity,dst=/identity,readonly" \
        --mount "type=bind,src=$root/work,dst=/work" \
        "$TEST_CLIENT_IMAGE" "$@"
}
client scp -F /identity/config payload "alice@$host:/data/from-scp"
printf 'get /data/from-scp /work/from-sftp\n' | client sftp -F /identity/config -b - "alice@$host"
client rsync -rt -e 'ssh -F /identity/config' "alice@$host::data/from-scp" from-rsync
client rsync -rt -e 'ssh -F /identity/config' payload "alice@$host::data/from-rsync"
client scp -F /identity/config "alice@$host:/data/from-rsync" from-scp
client scp -F /identity/config "bob@$host:/data/private" ro-read
for file in from-sftp from-rsync from-scp; do cmp "$root/work/payload" "$root/work/$file"; done
[ "$(client id -u)" = 13741 ]
[ "$(client stat -c '%u:%g' from-scp)" = 13741:15329 ]
actual=$(stat -c '%u:%g' "$root/work/from-scp")
if [ "$actual" != 13741:15329 ]; then
    # Docker Desktop can present caller-relative ownership to separate containers.
    docker info --format '{{.OperatingSystem}}' | grep -q 'Docker Desktop'
    client sh -ec 'umask 077; printf witness > owner-witness'
    [ "$(stat -c '%u:%g' "$root/work/owner-witness")" = "$actual" ]
    [ "$(stat -c '%a' "$root/work/owner-witness")" = 600 ]
fi
before=$(docker exec "$project" sha256sum /jails/bob/data/private)
if client scp -F /identity/config payload "bob@$host:/data/private" > "$root/refusal" 2>&1; then exit 1; fi
grep -Ei 'Permission denied|read.only' "$root/refusal" >/dev/null
[ "$(docker exec "$project" sha256sum /jails/bob/data/private)" = "$before" ]
echo 'PASS public non-root SCP/SFTP/rsync interoperability, shared key, output ownership and RO refusal'
