# Sentinel Dashboard 1.8.9

## Image

- Runtime image: `moto-erp/sentinel-dashboard:1.8.9` (built locally; the local
  image ID changes with BuildKit attestations). Reproducibility is anchored by
  the base image digest and the verified jar SHA-256 below.
- Base image: `eclipse-temurin:8-jre-jammy`, recorded index digest
  `sha256:06a8d63a1eadcea9d40af631e1a1ae98a89610d1c077f768f80a39fd37a9db12`
  (linux/amd64 manifest `sha256:04a26ffa34449c047579bc6e7caedeb523ba06209f4af06f62de25eba126d2b7`).
- Dashboard jar: `sentinel-dashboard-1.8.9.jar`, SHA-256
  `7b5ddee69f9e0593088995db22043de234a3bc60739d772d5fb5bf8447670cab`;
  the Dockerfile verifies the checksum during build. This jar is a required
  build input and must stay tracked by Git, not only listed as a `.gitignore`
  exception: verify with
  `git ls-files --error-unmatch deploy/sentinel/sentinel-dashboard-1.8.9.jar`.
  The file is not excluded by the current ignore rules.
- The dashboard runs on Java 8 on purpose. Sentinel 1.8.9 is built for Java 8
  bytecode; the application services remain on JDK 25.
- `docker-entrypoint.sh` requires both `SENTINEL_DASHBOARD_USERNAME` and
  `SENTINEL_DASHBOARD_PASSWORD`, rejects the upstream `sentinel` password and
  `.env.example` placeholders, and passes the credentials as
  `-Dauth.username` / `-Dauth.password`.

## Runtime

- Container port `8858` is published only as `127.0.0.1:8858`; do not add an
  `ens160` or `wg0` mapping. Use an SSH tunnel for remote access.
- Heap: `-Xms96m -Xmx128m`, metaspace 64 MiB, direct memory 8 MiB,
  code cache 16 MiB, serial GC, one active processor.
- Compose limit: 288 MiB memory/swap, 0.5 CPU, 256 PIDs.
  Measured idle usage after startup: about 150 MiB.
- Logs: named volume `moto-erp-sentinel-logs` at `/opt/sentinel/logs`, plus
  Compose json-file rotation at 10 MiB × 3.
- Health check: `GET /version` must return HTTP 200; the smoke script also
  checks the real login/session/app-list APIs.

## Client configuration

Business services on `moto-erp-net` should use:

```properties
spring.cloud.sentinel.transport.dashboard=sentinel:8858
spring.cloud.sentinel.transport.port=8719
spring.cloud.sentinel.eager=true
```

The application Compose fragment already passes `SENTINEL_DASHBOARD=sentinel:8858`.
Do not publish 8719; the dashboard reaches each service container directly on
the Compose network.

## Dashboard authentication

`SENTINEL_DASHBOARD_USERNAME` and `SENTINEL_DASHBOARD_PASSWORD` are mandatory.
The Compose fragment uses required variable interpolation (`${VAR:?}`), so
`docker compose config` fails when either value is missing. The entrypoint
also exits non-zero when either value is unset or empty, when the password is
the upstream `sentinel` default, or when the password still starts with
`replace-with`. There is no fallback to the upstream `sentinel` / `sentinel`
default. Real values belong only in the untracked `.env`; do not hard-code
them in the image or Compose file.

`scripts/sentinel-smoke.sh` reads and uses the credentials inside the running
`sentinel` container, so they are never printed or passed on the host command
line. It also verifies that the upstream `sentinel` / `sentinel` login is
rejected. The console stays bound to `127.0.0.1:8858` only, regardless of the
credentials. Rules edited in the dashboard are not automatically persisted in
Nacos; versioned rules remain a later deliverable.

## Smoke check

```bash
./scripts/sentinel-smoke.sh
```

The script requires the `moto-erp` Compose project and the dashboard to be
running. It fails if the console is reachable through `192.168.1.20` or
`10.13.13.5`. `scripts/smoke.sh` calls it with the six expected application
names to verify that the dashboard sees the whole stack.
