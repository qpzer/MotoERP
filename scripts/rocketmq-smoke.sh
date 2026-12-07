#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="${COMPOSE_FILE:-$ROOT_DIR/deploy/compose/middleware.compose.yml}"
PROJECT="${COMPOSE_PROJECT_NAME:-moto-erp}"
TOPIC="${ROCKETMQ_SMOKE_TOPIC:-MOTO_ERP_INFRA_SMOKE}"
GROUP="${ROCKETMQ_SMOKE_GROUP:-MOTO_ERP_INFRA_SMOKE_GROUP}"
PROXY_GROUP="${ROCKETMQ_PROXY_SMOKE_GROUP:-MOTO_ERP_INFRA_PROXY_SMOKE_GROUP}"
RUN_ID="$(date +%s)-$$"
PAYLOAD="moto-erp-rocketmq-smoke-$RUN_ID"
PROXY_PAYLOAD="moto-erp-rocketmq-proxy-smoke-$RUN_ID"
KEY="moto-erp-smoke-$RUN_ID"

log() { printf '[rocketmq-smoke] %s\n' "$*"; }
fail() { printf '[rocketmq-smoke] ERROR: %s\n' "$*" >&2; exit 1; }

compose() {
    docker compose -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

# Run the real admin client with a small heap. The packaged tools.sh forces
# -Xmx1g, which is too large for the container budget; MQAdminStartup is the
# same entry point with the same classpath.
mqadmin() {
    compose exec -T rocketmq-broker sh -c '
        exec java -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -Xshare:auto \
          -Drmq.logback.configurationFile=${ROCKETMQ_HOME}/conf/rmq.logback.xml \
          -Xms32m -Xmx96m -XX:MaxMetaspaceSize=64m \
          -cp ".:${ROCKETMQ_HOME}/conf:${ROCKETMQ_HOME}/lib/*" \
          org.apache.rocketmq.tools.command.MQAdminStartup "$@"' sh "$@"
}

[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
docker compose -p "$PROJECT" -f "$COMPOSE_FILE" version >/dev/null 2>&1 \
    || fail "docker compose is not available"

for service in rocketmq-nameserver rocketmq-broker rocketmq-proxy; do
    compose ps --status running --services | grep -qx "$service" \
        || fail "service $service is not running; start the middleware stack first"
done

log "checking NameServer cluster registration"
cluster_list="$(mqadmin clusterList -n rocketmq-nameserver:9876)"
printf '%s\n' "$cluster_list"
printf '%s\n' "$cluster_list" | grep -q 'rocketmq-broker' \
    || fail "broker name rocketmq-broker is absent from clusterList"
printf '%s\n' "$cluster_list" | grep -q 'rocketmq-broker:10911' \
    || fail "broker address rocketmq-broker:10911 is absent from clusterList"

log "checking live broker runtime stats"
broker_status="$(mqadmin brokerStatus -n rocketmq-nameserver:9876 -b rocketmq-broker:10911)"
printf '%s\n' "$broker_status" | grep -q 'brokerVersion' \
    || { printf '%s\n' "$broker_status"; fail "brokerStatus did not return brokerVersion"; }

log "creating or updating topic $TOPIC"
mqadmin updateTopic -n rocketmq-nameserver:9876 -c MotoErpCluster -t "$TOPIC" -r 4 -w 4

log "checking topic route and queue status"
topic_route="$(mqadmin topicRoute -n rocketmq-nameserver:9876 -t "$TOPIC")"
printf '%s\n' "$topic_route" | grep -q 'rocketmq-broker' \
    || { printf '%s\n' "$topic_route"; fail "topic route does not point at rocketmq-broker"; }
printf '%s\n' "$topic_route" | grep -q '10911' \
    || { printf '%s\n' "$topic_route"; fail "topic route does not contain port 10911"; }
topic_status="$(mqadmin topicStatus -n rocketmq-nameserver:9876 -t "$TOPIC")"
printf '%s\n' "$topic_status" | grep -q 'rocketmq-broker' \
    || { printf '%s\n' "$topic_status"; fail "topicStatus does not show rocketmq-broker"; }

log "sending one real message to $TOPIC"
send_result="$(mqadmin sendMessage -n rocketmq-nameserver:9876 -t "$TOPIC" -p "$PAYLOAD" -k "$KEY")"
printf '%s\n' "$send_result"
printf '%s\n' "$send_result" | grep -q 'SEND_OK' \
    || fail "message was not accepted by the broker (no SEND_OK)"

log "consuming the message back with the remoting client"
consume_result="$(mqadmin consumeMessage -n rocketmq-nameserver:9876 -t "$TOPIC" -g "$GROUP" -c 256)"
if ! printf '%s\n' "$consume_result" | grep -qF "$PAYLOAD"; then
    printf '%s\n' "$consume_result"
    fail "consumed messages did not contain expected payload $PAYLOAD"
fi

log "checking the RocketMQ 5.x Proxy endpoints"
compose exec -T rocketmq-broker bash -c \
    'exec 3<>/dev/tcp/rocketmq-proxy/8081 && exec 4<>/dev/tcp/rocketmq-proxy/8080' \
    || fail "proxy gRPC 8081 or remoting 8080 is not reachable on rocketmq-proxy"
proxy_logs="$(compose logs --no-color rocketmq-proxy 2>&1)" \
    || fail "could not read rocketmq-proxy logs"
[[ "$proxy_logs" == *"rocketmq-proxy startup successfully"* ]] \
    || fail "proxy startup marker is absent from rocketmq-proxy logs"

log "sending one real message through the Proxy remoting endpoint"
proxy_send_result="$(mqadmin sendMessage -n rocketmq-proxy:8080 -t "$TOPIC" -p "$PROXY_PAYLOAD")"
printf '%s\n' "$proxy_send_result"
printf '%s\n' "$proxy_send_result" | grep -q 'SEND_OK' \
    || fail "proxy send did not return SEND_OK"
proxy_consume_result="$(mqadmin consumeMessage -n rocketmq-nameserver:9876 -t "$TOPIC" -g "$PROXY_GROUP" -c 512)"
if ! printf '%s\n' "$proxy_consume_result" | grep -qF "$PROXY_PAYLOAD"; then
    printf '%s\n' "$proxy_consume_result"
    fail "proxy-sent message was not retrievable through the nameserver"
fi

log "checking that no RocketMQ port is published on the VM"
for service in rocketmq-nameserver rocketmq-broker rocketmq-proxy; do
    cid="$(compose ps -q "$service")"
    published="$(docker inspect --format '{{range $p, $b := .NetworkSettings.Ports}}{{if $b}}{{$p}} {{end}}{{end}}' "$cid")"
    [ -z "$published" ] || fail "$service publishes host ports: $published"
done
log "RocketMQ ports are container-network only"

cat <<EOF
RocketMQ infrastructure smoke passed:
  broker        rocketmq-broker:10911 (cluster MotoErpCluster)
  nameserver    rocketmq-nameserver:9876 (internal only)
  proxy         rocketmq-proxy:8081 gRPC, rocketmq-proxy:8080 remoting (internal only)
  topic         $TOPIC
  payload       $PAYLOAD
  proxy payload $PROXY_PAYLOAD
  message key   $KEY
EOF
