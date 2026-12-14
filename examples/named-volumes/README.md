# Named volumes (Docker Desktop or Linux)

From the repository root, copy your public keys into `config/keys/alice/` and `config/keys/bob/`, then:

```sh
cd examples/named-volumes
docker compose build
docker compose --profile init run --rm init-data
docker compose up -d
```

The initialization step is explicit and intended for new volumes. It only changes the top-level directory ownership and mode, not the contents. Do not run it blindly on preexisting data. The service never performs these changes itself. Never remove the hostkeys volume during upgrades. To put files in Bob's read-only data directory, use a separate administrative process that mounts the Bob volume writable.
