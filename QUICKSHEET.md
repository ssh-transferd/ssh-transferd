# Quick sheet — published server and client

Requires Docker Engine or Docker Desktop and a local `ssh-keygen`. Run from a
new, empty directory as a non-root host user. This example creates an RW account
and fresh named volumes; it works on Linux AMD64 and ARM64, including Docker
Desktop. No repository checkout or local build is required.

## Start a server

`latest` selects the latest stable image published by the maintainer. For
reproducible deployments, replace both references with published exact versions
or immutable digests; server and client versions can be selected independently.

```sh
export SERVER_IMAGE=ghcr.io/ssh-transferd/ssh-transferd:latest
export CLIENT_IMAGE=ghcr.io/ssh-transferd/openssh-client:latest
docker pull "$SERVER_IMAGE"
docker pull "$CLIENT_IMAGE"

mkdir -p config/keys/alice credentials work
chmod 700 credentials
ssh-keygen -t ed25519 -N '' -f credentials/key
cp credentials/key.pub config/keys/alice/client.pub
printf '%s\n' 'alice:10001:10001:rw:key' > config/users.conf

# Unique names prevent accidental reuse of existing storage.
export DEMO="transfer-$(date +%s)-$$"
docker network create "$DEMO"
docker volume create "$DEMO-data"
docker volume create "$DEMO-hostkeys"

# Explicit operator initialization of this NEW volume only.
docker run --rm --entrypoint /bin/sh \
  --mount "type=volume,src=$DEMO-data,dst=/init" \
  "$SERVER_IMAGE" -ec 'chown 10001:10001 /init; chmod 0700 /init'

docker run -d --name "$DEMO" --network "$DEMO" --network-alias server \
  --restart unless-stopped --security-opt no-new-privileges:true \
  -p 127.0.0.1:2222:22 \
  --mount "type=bind,src=$PWD/config,dst=/config,readonly" \
  --mount "type=volume,src=$DEMO-hostkeys,dst=/hostkeys" \
  --mount "type=volume,src=$DEMO-data,dst=/jails/alice/data" \
  "$SERVER_IMAGE"
docker logs "$DEMO"
```

Wait for the startup log to report readiness before transferring. The host can
connect on `127.0.0.1:2222`; the client below connects to `server:22` on the private
Docker network. To expose the server remotely, choose an appropriate host bind
address and firewall policy; see the [security model](docs/security.md).

## Trust the server and launch a client

Obtain the public host key through the trusted Docker control plane, rather than
accepting an unverified network key. Keep the host-key volume across upgrades.

```sh
docker exec "$DEMO" ssh-keygen -lf /hostkeys/ssh_host_ed25519_key.pub
docker exec "$DEMO" cat /hostkeys/ssh_host_ed25519_key.pub \
  | awk '{print "server " $1 " " $2}' > credentials/known_hosts

transfer_client() {
  docker run --rm -i --network "$DEMO" \
    --env "CLIENT_UID=$(id -u)" --env "CLIENT_GID=$(id -g)" \
    --mount "type=bind,src=$PWD/work,dst=/work" \
    --mount "type=bind,src=$PWD/credentials/key,dst=/ssh/key,readonly" \
    --mount "type=bind,src=$PWD/credentials/known_hosts,dst=/ssh/known_hosts,readonly" \
    "$CLIENT_IMAGE" "$@"
}

printf 'Hello from the Docker client\n' > work/hello.txt

# Modern SCP upload and download (SFTP transport).
transfer_client scp -i /ssh/key \
  -o UserKnownHostsFile=/ssh/known_hosts -o StrictHostKeyChecking=yes \
  hello.txt alice@server:/data/
transfer_client scp -i /ssh/key \
  -o UserKnownHostsFile=/ssh/known_hosts -o StrictHostKeyChecking=yes \
  alice@server:/data/hello.txt downloaded.txt
cmp work/hello.txt work/downloaded.txt

# SFTP listing.
printf 'ls /data\n' | transfer_client sftp -b - -i /ssh/key \
  -o UserKnownHostsFile=/ssh/known_hosts -o StrictHostKeyChecking=yes alice@server

# Rsync daemon OVER SSH: keep both -e and the double colon.
mkdir -p work/upload work/download
cp work/hello.txt work/upload/
transfer_client rsync -rtv --partial-dir=.rsync-partial \
  -e 'ssh -i /ssh/key -o UserKnownHostsFile=/ssh/known_hosts -o StrictHostKeyChecking=yes' \
  upload/ alice@server::data/rsync/
transfer_client rsync -rtv \
  -e 'ssh -i /ssh/key -o UserKnownHostsFile=/ssh/known_hosts -o StrictHostKeyChecking=yes' \
  alice@server::data/rsync/ download/
cmp work/upload/hello.txt work/download/hello.txt
```

The demonstration key has no passphrase for noninteractive use: protect it and
use a dedicated credential according to your operational policy. Do not commit
`credentials/`. No interactive SSH shell, legacy `scp -O` or classic single-colon
rsync is supported. RO accounts additionally require a Docker read-only data
mount; see [configuration](docs/configuration.md).

## Stop or update

```sh
docker stop "$DEMO"
docker start "$DEMO"
```

For an update, pull the selected server reference, remove the stopped container
and recreate it with the same configuration, data and host-key volumes. Never
reinitialize existing customer storage or delete the host-key volume during an
upgrade. Keep the value of `DEMO` to identify these resources in later shells.

See the [client guide](docs/client-container.md) for connecting to an external
server, UID/GID details and immutable client references; see the
[release process](docs/release.md) for publishing images.
