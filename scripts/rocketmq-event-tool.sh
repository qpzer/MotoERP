#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${SMOKE_ENV_FILE:-$ROOT_DIR/deploy/compose/.env}"
COMPOSE_FILE="${SMOKE_COMPOSE_FILE:-$ROOT_DIR/deploy/compose/docker-compose.yml}"
PROJECT="${SMOKE_PROJECT:-moto-erp}"
TMP_DIR="$(mktemp -d)"
CONTAINER_DIR="/tmp/moto-erp-event-tool-$$"

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

cleanup() {
    rm -rf "$TMP_DIR"
    compose exec -T rocketmq-broker rm -rf "$CONTAINER_DIR" >/dev/null 2>&1 || true
}
trap cleanup EXIT

query() {
    compose exec -T mysql sh -c \
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot --default-character-set=utf8mb4 -N -B --raw -e "$1"' sh "$1"
}

prepare() {
    compose exec -T rocketmq-broker mkdir -p "$CONTAINER_DIR"
    compose cp "$ROOT_DIR/scripts/rocketmq/RocketMqEventTool.java" \
        "rocketmq-broker:$CONTAINER_DIR/RocketMqEventTool.java" >/dev/null
    compose exec -T rocketmq-broker sh -c \
        'cd "$1" && javac -J-Xmx96m -cp "$ROCKETMQ_HOME/lib/*" RocketMqEventTool.java' \
        sh "$CONTAINER_DIR"
}

run_tool() {
    compose exec -T rocketmq-broker sh -c \
        'cd "$1" && shift && java -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -Xshare:auto \
          -Drmq.logback.configurationFile=${ROCKETMQ_HOME}/conf/rmq.logback.xml \
          -Xms32m -Xmx96m -XX:MaxMetaspaceSize=64m \
          -cp ".:${ROCKETMQ_HOME}/conf:${ROCKETMQ_HOME}/lib/*" RocketMqEventTool "$@"' \
        sh "$CONTAINER_DIR" "$@"
}

case "${1:-}" in
    replay)
        [ "$#" -eq 3 ] || { printf 'usage: %s replay <outbox-schema> <eventId>\n' "$0" >&2; exit 2; }
        case "$2" in
            erp_sales|erp_purchase|erp_inventory) schema="$2" ;;
            *) printf 'unsupported outbox schema\n' >&2; exit 2 ;;
        esac
        event_id="$3"
        [[ "$event_id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
            || { printf 'eventId must be a lowercase UUID\n' >&2; exit 2; }
        if [ "${ERP_REPLAY_OFFLINE:-false}" = "true" ]; then
            topic="${ERP_REPLAY_TOPIC:?ERP_REPLAY_TOPIC is required offline}"
            message_key="${ERP_REPLAY_KEY:?ERP_REPLAY_KEY is required offline}"
            traceparent="${ERP_REPLAY_TRACEPARENT:?ERP_REPLAY_TRACEPARENT is required offline}"
        else
            row="$(query "SELECT event_id, topic, message_key, traceparent, REPLACE(TO_BASE64(CAST(payload AS CHAR)), '\\n', '') FROM $schema.outbox_event WHERE event_id='$event_id'")"
            IFS=$'\t' read -r stored_id topic message_key traceparent body_base64 <<<"$row"
            [ "$stored_id" = "$event_id" ] || { printf 'outbox event not found\n' >&2; exit 1; }
        fi
        if [ -n "${ERP_REPLAY_BODY_FILE:-}" ]; then
            cp "$ERP_REPLAY_BODY_FILE" "$TMP_DIR/body.json"
        else
            printf '%s' "$body_base64" | base64 -d >"$TMP_DIR/body.json"
        fi
        wire_event_id="${ERP_REPLAY_EVENT_ID:-$event_id}"
        [[ "$wire_event_id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
            || { printf 'replay eventId must be a lowercase UUID\n' >&2; exit 2; }
        prepare
        compose cp "$TMP_DIR/body.json" "rocketmq-broker:$CONTAINER_DIR/body.json" >/dev/null
        compose exec -T --user root rocketmq-broker chmod 644 "$CONTAINER_DIR/body.json"
        run_tool send "$topic" "$message_key" "$wire_event_id" "$traceparent" "$CONTAINER_DIR/body.json"
        ;;
    redrive)
        [ "$#" -eq 3 ] || { printf 'usage: %s redrive <originalConsumerGroup> <eventId>\n' "$0" >&2; exit 2; }
        [[ "$2" =~ ^[A-Za-z0-9_-]{3,128}$ ]] || { printf 'invalid consumer group\n' >&2; exit 2; }
        prepare
        run_tool redrive "$2" "$3"
        ;;
    *)
        printf 'usage: %s replay <outbox-schema> <eventId> | redrive <originalConsumerGroup> <eventId>\n' "$0" >&2
        exit 2
        ;;
esac
