#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"

log() { printf '[stop] %s\n' "$*"; }
warn() { printf '[stop] WARN: %s\n' "$*" >&2; }

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

project_containers() {
    docker ps -q --filter "label=com.docker.compose.project=$PROJECT"
}

stop_by_label() {
    local ids
    ids="$(project_containers)"
    if [ -n "$ids" ]; then
        # shellcheck disable=SC2086
        docker stop --time 30 $ids >/dev/null
    fi
}

[ -f "$COMPOSE_FILE" ] || {
    printf '[stop] ERROR: missing %s\n' "$COMPOSE_FILE" >&2
    exit 1
}

log "stopping project containers for $PROJECT (named volumes are preserved)"
if [ -f "$ENV_FILE" ]; then
    if ! timeout 180 docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" \
        stop --timeout 30; then
        warn "compose stop failed; falling back to project-label container stop"
        stop_by_label
    fi
else
    warn "deploy/compose/.env is missing; stopping by Compose project label"
    stop_by_label
fi

# A leftover container (for example after an interrupted start) must not keep
# published ports bound. This still targets only the moto-erp Compose project.
if [ -n "$(project_containers)" ]; then
    warn "some project containers are still running; stopping them by label"
    stop_by_label
fi

if [ -n "$(project_containers)" ]; then
    printf '[stop] ERROR: project containers are still running\n' >&2
    docker ps --filter "label=com.docker.compose.project=$PROJECT" \
        --format '  {{.Names}} {{.Status}}' >&2
    exit 1
fi

log "all project containers are stopped"
log "data kept: moto-erp-mysql-data, moto-erp-redis-data, RocketMQ and Seata named volumes"
log "the unrelated pre-existing mysql container was not touched"
