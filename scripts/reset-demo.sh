#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"

CONFIRM_PHRASE="RESET MOTO-ERP BUSINESS DATA"

BUSINESS_SERVICES=(
    erp-gateway
    erp-system
    erp-crm-sales
    erp-purchase
    erp-inventory-mes
    erp-accounting
)
SCOPED_SCHEMAS=(
    erp_system
    erp_sales
    erp_purchase
    erp_inventory
    erp_accounting
)
PRESERVED_SCHEMAS=(
    erp_nacos
    erp_seata
)
PROJECT_VOLUMES=(
    moto-erp-mysql-data
    moto-erp-redis-data
    moto-erp-rocketmq-broker-store
    moto-erp-rocketmq-nameserver-logs
    moto-erp-rocketmq-broker-logs
    moto-erp-rocketmq-proxy-logs
    moto-erp-seata-logs
    moto-erp-seata-console-logs
    moto-erp-sentinel-logs
)

DRY_RUN=no
RESET_STARTED=no
SERVICES_STOPPED=no
SCHEMAS_DROPPED=no
RESET_COMPLETE=no

log() { printf '[reset] %s\n' "$*"; }

fail() {
    printf '[reset] ERROR: %s\n' "$1" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: scripts/reset-demo.sh [--dry-run|--help]

Recreates only the five MotoERP business schemas:
  erp_system, erp_sales, erp_purchase, erp_inventory, erp_accounting

The script stops the six business application containers, pauses Seata TC,
drops and recreates those five schemas, restarts Seata TC and the applications,
then runs scripts/init-demo.sh and the read-only integrity audit.

It does not stop MySQL, Redis, Nacos, RocketMQ or the frontend. It does not
drop erp_nacos or erp_seata, and never removes Docker named volumes or other
projects' containers/data.

Interactive use requires typing the confirmation phrase. Non-interactive use
requires the same phrase in ERP_RESET_CONFIRM, for example:
  ERP_RESET_CONFIRM="RESET MOTO-ERP BUSINESS DATA" ./scripts/reset-demo.sh

--dry-run prints the current data scope and exits without changing anything.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=yes ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; fail "unknown argument: $1" ;;
    esac
    shift
done

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

mysql_root() {
    compose exec -T mysql sh -c \
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot --default-character-set=utf8mb4 -N -B'
}

container_id() {
    compose ps -q "$1" 2>/dev/null || true
}

container_running() {
    local id
    id="$(container_id "$1")"
    [ -n "$id" ] && [ "$(docker inspect --format '{{.State.Running}}' "$id" 2>/dev/null || true)" = "true" ]
}

wait_healthy() {
    local service="$1"
    local timeout_seconds="${2:-420}"
    local deadline=$((SECONDS + timeout_seconds))
    local id status
    while [ "$SECONDS" -lt "$deadline" ]; do
        id="$(container_id "$service")"
        if [ -n "$id" ]; then
            status="$(docker inspect --format \
                '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' \
                "$id" 2>/dev/null || true)"
            case "$status" in
                healthy) return 0 ;;
                unhealthy|exited|dead)
                    compose logs --tail=120 "$service" >&2 || true
                    fail "$service became $status"
                    ;;
            esac
        fi
        sleep 2
    done
    compose logs --tail=120 "$service" >&2 || true
    fail "$service did not become healthy within ${timeout_seconds}s"
}

on_exit() {
    local code=$?
    if [ "$RESET_STARTED" = "yes" ] && [ "$RESET_COMPLETE" != "yes" ]; then
        printf '[reset] ERROR: reset did not finish; the stack is not guaranteed to be complete.\n' >&2
        if [ "$SCHEMAS_DROPPED" = "yes" ]; then
            printf '[reset] The five business schemas were dropped/recreated and may be empty or partially migrated.\n' >&2
            printf '[reset] erp_nacos, erp_seata and all Docker named volumes were not modified by this script.\n' >&2
        elif [ "$SERVICES_STOPPED" = "yes" ]; then
            printf '[reset] No business schema was dropped, but some business containers are stopped.\n' >&2
        else
            printf '[reset] No business schema was dropped, but business containers may be partially stopped.\n' >&2
        fi
        printf '[reset] This script did not remove Docker named volumes or other projects.\n' >&2
        compose ps -a --format '  {{.Service}} {{.State}} {{.Health}}' 2>/dev/null || true
        printf '[reset] Recovery: fix the reported problem and rerun ./scripts/reset-demo.sh, or run ./scripts/start.sh for the full startup path.\n' >&2
    fi
    exit "$code"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
[ -x "$ROOT_DIR/scripts/init-demo.sh" ] || fail "scripts/init-demo.sh is missing or not executable"
[ -x "$ROOT_DIR/scripts/p6-integrity-smoke.sh" ] \
    || fail "scripts/p6-integrity-smoke.sh is missing or not executable"
[ -f "$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem" ] \
    && [ -f "$ROOT_DIR/deploy/security/keys/erp-jwt-public.pem" ] \
    || fail "JWT key pair is missing; run ./scripts/prepare-security.sh before resetting"
command -v docker >/dev/null || fail "docker is not available"
docker compose version >/dev/null 2>&1 || fail "docker compose is not available"
command -v flock >/dev/null || fail "flock is required to serialize reset/start"

for image in moto-erp/erp-gateway:local moto-erp/erp-system:local moto-erp/erp-crm-sales:local \
    moto-erp/erp-purchase:local moto-erp/erp-inventory-mes:local moto-erp/erp-accounting:local; do
    docker image inspect "$image" >/dev/null 2>&1 \
        || fail "image $image is missing; run ./scripts/start.sh to build the application images first"
done

mysql_id="$(container_id mysql)"
[ -n "$mysql_id" ] || fail "mysql container is not present; run ./scripts/start.sh first"
mysql_health="$(docker inspect --format \
    '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$mysql_id" 2>/dev/null || true)"
[ "$mysql_health" = "healthy" ] \
    || fail "mysql is $mysql_health; start the infrastructure before resetting demo data"

log "scope: only ${SCOPED_SCHEMAS[*]}"
log "preserved: ${PRESERVED_SCHEMAS[*]}, all Docker named volumes, and other projects"
log "current business data (row counts are InnoDB estimates from information_schema):"
for schema in "${SCOPED_SCHEMAS[@]}"; do
    info="$(mysql_root <<SQL
SELECT COUNT(*), COALESCE(SUM(table_rows), 0), COALESCE(GROUP_CONCAT(table_name ORDER BY table_name SEPARATOR ','), '-')
FROM information_schema.tables
WHERE table_schema = '$schema';
SQL
)"
    IFS=$'\t' read -r table_count approx_rows table_names <<<"$info"
    if [ "${table_count:-0}" = "0" ]; then
        log "  $schema: schema is missing or has no tables"
    else
        log "  $schema: $table_count tables, ~$approx_rows rows"
        log "    $table_names"
    fi
done

for volume in "${PROJECT_VOLUMES[@]}"; do
    docker volume inspect "$volume" >/dev/null 2>&1 \
        || fail "required named volume $volume is missing; refusing to continue"
done
log "all ${#PROJECT_VOLUMES[@]} project named volumes are present and will be preserved"

if [ "$DRY_RUN" = "yes" ]; then
    log "dry-run: no containers stopped, no schemas dropped, no volumes removed"
    exit 0
fi

log "the following will be deleted: all rows and tables in ${SCOPED_SCHEMAS[*]}"
log "the following will be rebuilt by the standard services: Flyway migrations, demo accounts, demo master data and opening stock"
log "demo account passwords will be recreated from the local ERP_DEMO_* variables (values are not printed)"
log "the following will NOT be changed: erp_nacos, erp_seata, Redis, RocketMQ, Docker volumes, other projects"
log "RocketMQ broker storage is preserved; already-published but unconsumed messages are not purged and may be redelivered after startup"

if [ -t 0 ]; then
    printf '[reset] Type exactly "%s" to continue: ' "$CONFIRM_PHRASE"
    IFS= read -r answer || answer=""
else
    answer="${ERP_RESET_CONFIRM:-}"
    if [ -z "$answer" ]; then
        fail "non-interactive reset requires ERP_RESET_CONFIRM=\"$CONFIRM_PHRASE\"; nothing was changed"
    fi
fi
if [ "$answer" != "$CONFIRM_PHRASE" ]; then
    fail "confirmation phrase did not match; nothing was changed"
fi

LOCK_FILE="${TMPDIR:-/tmp}/moto-erp-start.lock"
exec 9>"$LOCK_FILE"
flock -n 9 || fail "another scripts/start.sh or scripts/reset-demo.sh is running; nothing was changed"

RESET_STARTED=yes

log "stopping business containers: ${BUSINESS_SERVICES[*]}"
if ! compose stop --timeout 30 "${BUSINESS_SERVICES[@]}"; then
    fail "could not stop all business containers"
fi
for service in "${BUSINESS_SERVICES[@]}"; do
    if container_running "$service"; then
        fail "$service is still running after compose stop"
    fi
done
SERVICES_STOPPED=yes
log "business containers are stopped"

seata_was_running=no
if container_running seata; then
    seata_was_running=yes
    log "pausing Seata TC while business schemas are recreated (erp_seata data is preserved)"
    compose stop --timeout 30 seata || fail "could not pause Seata TC"
    if container_running seata; then
        fail "Seata TC is still running after compose stop"
    fi
else
    log "Seata TC was not running; it will be started before the applications"
fi

nacos_tables_before="$(mysql_root <<'SQL'
SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'erp_nacos';
SQL
)"
seata_tables_before="$(mysql_root <<'SQL'
SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'erp_seata';
SQL
)"

for schema in "${SCOPED_SCHEMAS[@]}"; do
    case "$schema" in
        erp_system|erp_sales|erp_purchase|erp_inventory|erp_accounting) ;;
        *) fail "refusing to drop unexpected schema: $schema" ;;
    esac
    log "dropping and recreating $schema"
    SCHEMAS_DROPPED=yes
    mysql_root <<SQL
DROP DATABASE IF EXISTS \`$schema\`;
CREATE DATABASE \`$schema\` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
SQL
    state="$(mysql_root <<SQL
SELECT (SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = '$schema'),
       (SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$schema');
SQL
)"
    IFS=$'\t' read -r schema_exists schema_tables <<<"$state"
    [ "$schema_exists" = "1" ] || fail "schema $schema was not recreated"
    [ "$schema_tables" = "0" ] || fail "schema $schema is not empty after recreation"
done
log "five business schemas recreated empty; erp_nacos and erp_seata were not touched"

check_schema_account() {
    local user="$1"
    local schema="$2"
    local password_var="$3"
    compose exec -T mysql sh -c \
        "MYSQL_PWD=\"\$$password_var\" mysql --protocol=tcp -h 127.0.0.1 -u \"$user\" -D \"$schema\" -N -B -e 'SELECT 1'" \
        >/dev/null 2>&1 \
        || fail "schema account $user cannot use $schema after recreation"
}
check_schema_account erp_system erp_system MYSQL_SYSTEM_PASSWORD
check_schema_account erp_sales erp_sales MYSQL_SALES_PASSWORD
check_schema_account erp_purchase erp_purchase MYSQL_PURCHASE_PASSWORD
check_schema_account erp_inventory erp_inventory MYSQL_INVENTORY_PASSWORD
check_schema_account erp_accounting erp_accounting MYSQL_ACCOUNTING_PASSWORD
log "all five schema-scoped accounts can still access only their recreated schema"

nacos_tables_after="$(mysql_root <<'SQL'
SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'erp_nacos';
SQL
)"
seata_tables_after="$(mysql_root <<'SQL'
SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'erp_seata';
SQL
)"
[ "$nacos_tables_after" = "$nacos_tables_before" ] \
    || fail "erp_nacos table count changed unexpectedly ($nacos_tables_before -> $nacos_tables_after)"
[ "$seata_tables_after" = "$seata_tables_before" ] \
    || fail "erp_seata table count changed unexpectedly ($seata_tables_before -> $seata_tables_after)"
for volume in "${PROJECT_VOLUMES[@]}"; do
    docker volume inspect "$volume" >/dev/null 2>&1 \
        || fail "named volume $volume disappeared during reset"
done
log "erp_nacos/erp_seata table counts and all project named volumes are unchanged"

if [ "$seata_was_running" = "yes" ] || ! container_running seata; then
    log "starting Seata TC"
    compose up -d --no-deps --no-build seata || fail "Seata TC could not be started"
fi
wait_healthy seata 240
log "Seata TC is healthy"

for service in "${BUSINESS_SERVICES[@]}"; do
    log "starting $service (Flyway migrations run during startup)"
    compose up -d --no-deps --no-build "$service" \
        || fail "$service could not be started; inspect its logs"
    wait_healthy "$service" 420
    log "$service is healthy"
done

log "initializing demo master data and opening stock through authenticated Gateway APIs"
"$ROOT_DIR/scripts/init-demo.sh" \
    || fail "demo initialization failed; application containers are running but demo data is incomplete"

log "running the read-only integrity audit"
"$ROOT_DIR/scripts/p6-integrity-smoke.sh" \
    || fail "post-reset integrity audit reported anomalies; no automatic repair was attempted"

RESET_COMPLETE=yes
cat <<EOF
[reset] PASS: five business schemas recreated and services healthy.
[reset] Rebuilt: erp_system, erp_sales, erp_purchase, erp_inventory, erp_accounting
[reset] Preserved: erp_nacos, erp_seata, all Docker named volumes, other projects
[reset] Demo data: 6 accounts, CU-001, SU-001, 3 products, 2 warehouses, 1 BOM, 6 opening balances
[reset] Next: ./scripts/smoke.sh for the full acceptance smoke
EOF
