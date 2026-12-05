# RocketMQ 5.3.1 runtime

## Topology

```
erp services --(remoting 9876)--> rocketmq-nameserver
                                      ^
                                      | register / route
erp services --(remoting 10911)--> rocketmq-broker
                                      ^
5.x gRPC clients --(8081)-------> rocketmq-proxy --(cluster mode)--> broker
```

All three services join `moto-erp-net`. No RocketMQ port is published to the
VM host or to `ens160`/`wg0`.

## Images

- Base image: `apache/rocketmq:5.3.1`
  - index digest `sha256:d2b231c1b9204129e4f4dd65ec1521c81b8d6826e5f1fe8daa521dab0db5bf16`
  - linux/amd64 manifest `sha256:6ad88a43aece60f4974238fa6ac7be50e6a7347d6ac223f4182534ff12b67a91`
  - image ID `sha256:b9a5ebc0d8e08f42eba2fc1a130cc898bd63b87659d10b670df39d8f1da377a1`
- Runtime image: `moto-erp/rocketmq:5.3.1`, built locally. Its local image ID
  changes with BuildKit attestations; reproducibility is anchored by the base
  image digest above and `deploy/rocketmq/Dockerfile`. The two-line Dockerfile
  only creates the store/log directories with `rocketmq:rocketmq` ownership so
  fresh named volumes are writable by uid 3000.

## Memory and limits

| Service | Heap / direct | Container limit | Reservation |
| --- | --- | ---: | ---: |
| `rocketmq-nameserver` | `-Xms96m -Xmx96m`, direct 64m | 256 MiB | 128 MiB |
| `rocketmq-broker` | `-Xms256m -Xmx256m`, direct 128m | 640 MiB | 384 MiB |
| `rocketmq-proxy` | `-Xms128m -Xmx160m`, direct 64m | 384 MiB | 192 MiB |

Measured idle usage: nameserver ~119 MiB, broker ~433 MiB, proxy ~170 MiB.
The broker uses `ASYNC_FLUSH`, a 128 MiB commitlog file and a 48-hour retention.

## Health checks

- NameServer: real admin RPC `MQAdminStartup getNamesrvConfig -n 127.0.0.1:9876`
  and a check that the response contains `listenPort = 9876`. The response check
  matters: `MQAdminStartup` exits 0 even when the RPC fails and only prints the
  exception to stderr.
- Broker: real admin RPC `MQAdminStartup brokerStatus -b rocketmq-broker:10911`
  and checks the returned `brokerVersion`.
- Proxy: TCP readiness for gRPC 8081 and remoting 8080 plus the
  `rocketmq-proxy startup successfully` log marker; the smoke script also sends
  a real message through the proxy remoting endpoint and reads it back via the
  nameserver.
- Admin calls run with a small `-Xmx96m` JVM, serial GC, C1-only JIT and
  `-Xshare:auto`, plus the quiet `conf/rmq.logback.xml`; the image's
  `tools.sh` would otherwise force `-Xmx1g`. Measured cold start is about
  8-15s, and the previous 20s timeout was too tight under load. NameServer
  health now uses `interval: 60s`, `timeout: 45s`, `start_period: 90s`,
  `start_interval: 15s`, `retries: 3`; Broker uses `interval: 60s`,
  `timeout: 60s`, `start_period: 120s`, `start_interval: 15s`, `retries: 3`.
  The short start interval keeps first-start readiness responsive, while the
  wide steady-state interval keeps the health JVM from competing with the
  0.3 CPU NameServer budget.

## Volumes and logs

| Volume | Mount |
| --- | --- |
| `moto-erp-rocketmq-nameserver-logs` | `/home/rocketmq/logs` |
| `moto-erp-rocketmq-broker-store` | `/home/rocketmq/store` |
| `moto-erp-rocketmq-broker-logs` | `/home/rocketmq/logs` |
| `moto-erp-rocketmq-proxy-logs` | `/home/rocketmq/logs` |

`broker.store` survived the infrastructure restart checks. RocketMQ
file logs use the upstream logback configs, capped by the project copies at
20 MiB × 5 backups. Compose json-file logs are capped at 10 MiB × 3.

## Client configuration

The SCA 2025.1.0.0 RocketMQ Binder uses `rocketmq-client` 5.3.1 and connects
to the NameServer:

```properties
spring.cloud.stream.rocketmq.binder.name-server=rocketmq-nameserver:9876
```

The application Compose fragment passes `ROCKETMQ_NAMESERVER=rocketmq-nameserver:9876`.
The broker registers `brokerIP1=rocketmq-broker`, so route responses never
contain a VM, host or container IP. The proxy is available for 5.x gRPC clients
at `rocketmq-proxy:8081`; its remoting facades listen on `rocketmq-proxy:8080`.
The SCA Binder does not require the proxy.

## Smoke check

```bash
./scripts/rocketmq-smoke.sh
```

It creates/updates `MOTO_ERP_INFRA_SMOKE`, checks the broker route and queue
status, sends and consumes a real message, sends a second message through the
proxy, and verifies no host port is published. It requires the `moto-erp`
Compose project.

## Deliberate limits

- Single master, no slave, no DLedger/controller quorum.
- ACL is not enabled; isolation relies on the Compose network.
- Topic and subscription-group auto-creation are enabled for the local demo.
  Business topics should still be declared explicitly by the owning service.
