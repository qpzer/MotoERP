#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"
SQL_FILE="$ROOT_DIR/deploy/mysql/checks/integrity.sql"
TMP_DIR="$(mktemp -d)"
LIST_CHECKS=no

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

log() { printf '[p6-integrity] %s\n' "$*"; }
fail() {
    printf '[p6-integrity] ERROR: %s\n' "$1" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: scripts/p6-integrity-smoke.sh [--list-checks|--help]

Runs the read-only MotoERP integrity audit in
deploy/mysql/checks/integrity.sql as the local MySQL root account inside the
mysql container.

The audit only reads data. A clean result prints PASS and exits 0; any anomaly
row prints the check name and detail and exits 1. No row is repaired or deleted.

--list-checks prints the check names without touching the database.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --list-checks) LIST_CHECKS=yes ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; fail "unknown argument: $1" ;;
    esac
    shift
done

[ -f "$SQL_FILE" ] || fail "missing $SQL_FILE"

check_count="$(awk '/^-- check:/ {count++} END {print count + 0}' "$SQL_FILE")"
[ "$check_count" -gt 0 ] || fail "no checks found in $SQL_FILE"

if [ "$LIST_CHECKS" = "yes" ]; then
    awk '/^-- check:/ {sub(/^-- check: /, ""); print}' "$SQL_FILE"
    log "$check_count checks"
    exit 0
fi

if ! grep -q '^START TRANSACTION READ ONLY;$' "$SQL_FILE"; then
    fail "$SQL_FILE is not wrapped in a READ ONLY transaction"
fi
if sed 's/--.*$//' "$SQL_FILE" | grep -qiE '\b(insert|update|delete|drop|alter|create|truncate|replace|grant|revoke)\b'; then
    fail "$SQL_FILE contains a write statement; the audit must stay read-only"
fi

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE; start the stack with ./scripts/start.sh"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
command -v docker >/dev/null || fail "docker is not available"
docker compose version >/dev/null 2>&1 || fail "docker compose is not available"

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

mysql_root() {
    compose exec -T mysql sh -c \
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot --default-character-set=utf8mb4 -N -B'
}

mysql_id="$(compose ps -q mysql 2>/dev/null || true)"
[ -n "$mysql_id" ] || fail "mysql container is not present; start the stack with ./scripts/start.sh"
mysql_health="$(docker inspect --format \
    '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$mysql_id" 2>/dev/null || true)"
[ "$mysql_health" = "healthy" ] \
    || fail "mysql is $mysql_health; start the stack with ./scripts/start.sh"

required_tables=(
    erp_system:sys_user
    erp_system:sys_role
    erp_system:sys_permission
    erp_system:sys_user_role
    erp_system:sys_role_permission
    erp_sales:crm_customer
    erp_sales:crm_contact
    erp_sales:crm_opportunity
    erp_sales:crm_follow_up
    erp_sales:sales_order
    erp_sales:sales_order_line
    erp_sales:shipment_instruction
    erp_sales:outbox_event
    erp_sales:inbox_message
    erp_sales:idempotency_record
    erp_sales:undo_log
    erp_purchase:pur_supplier
    erp_purchase:purchase_order
    erp_purchase:purchase_order_line
    erp_purchase:receipt_instruction
    erp_purchase:outbox_event
    erp_purchase:inbox_message
    erp_purchase:idempotency_record
    erp_inventory:inv_item
    erp_inventory:inv_warehouse
    erp_inventory:inv_stock
    erp_inventory:inv_stock_reservation
    erp_inventory:inv_stock_ledger
    erp_inventory:mes_bom
    erp_inventory:mes_bom_line
    erp_inventory:mes_production_order
    erp_inventory:mes_production_material
    erp_inventory:outbox_event
    erp_inventory:inbox_message
    erp_inventory:idempotency_record
    erp_inventory:undo_log
    erp_accounting:fin_receivable
    erp_accounting:fin_payable
    erp_accounting:fin_settlement
    erp_accounting:inbox_message
    erp_accounting:idempotency_record
)

{
    first=yes
    for entry in "${required_tables[@]}"; do
        schema="${entry%%:*}"
        table="${entry#*:}"
        if [ "$first" = "yes" ]; then
            first=no
        else
            printf 'UNION ALL\n'
        fi
        printf "SELECT '%s.%s'\n" "$schema" "$table"
        printf "WHERE NOT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='%s' AND table_name='%s')\n" \
            "$schema" "$table"
    done
} | mysql_root > "$TMP_DIR/missing-tables"

if [ -s "$TMP_DIR/missing-tables" ]; then
    printf '[p6-integrity] ERROR: required business tables are missing:\n' >&2
    sed 's/^/  /' "$TMP_DIR/missing-tables" >&2
    exit 1
fi
log "all $(( ${#required_tables[@]} )) required business tables exist"

count_targets=(
    erp_system.sys_user
    erp_system.sys_role
    erp_system.sys_permission
    erp_system.sys_user_role
    erp_system.sys_role_permission
    erp_sales.crm_customer
    erp_sales.sales_order
    erp_sales.sales_order_line
    erp_sales.shipment_instruction
    erp_sales.outbox_event
    erp_sales.inbox_message
    erp_purchase.pur_supplier
    erp_purchase.purchase_order
    erp_purchase.purchase_order_line
    erp_purchase.receipt_instruction
    erp_purchase.outbox_event
    erp_purchase.inbox_message
    erp_inventory.inv_stock
    erp_inventory.inv_stock_reservation
    erp_inventory.inv_stock_ledger
    erp_inventory.mes_production_order
    erp_inventory.mes_production_material
    erp_inventory.outbox_event
    erp_inventory.inbox_message
    erp_accounting.fin_receivable
    erp_accounting.fin_payable
    erp_accounting.fin_settlement
    erp_accounting.inbox_message
)

{
    first=yes
    for target in "${count_targets[@]}"; do
        if [ "$first" = "yes" ]; then
            first=no
        else
            printf 'UNION ALL\n'
        fi
        printf "SELECT '%s', COUNT(*) FROM %s\n" "$target" "$target"
    done
} | mysql_root > "$TMP_DIR/row-counts"

log "current data scope (exact row counts):"
sed 's/^/  /' "$TMP_DIR/row-counts"
log "empty tables are valid input; the audit only fails when an invariant is violated"

if ! mysql_root < "$SQL_FILE" > "$TMP_DIR/anomalies" 2> "$TMP_DIR/mysql-error"; then
    printf '[p6-integrity] ERROR: integrity SQL failed:\n' >&2
    tail -n 8 "$TMP_DIR/mysql-error" | sed 's/^/  /' >&2
    exit 1
fi

malformed="$(awk -F'\t' 'NF > 0 && NF != 2 {print NR": "$0}' "$TMP_DIR/anomalies")"
if [ -n "$malformed" ]; then
    printf '[p6-integrity] ERROR: audit returned a malformed row:\n' >&2
    printf '%s\n' "$malformed" | sed 's/^/  /' >&2
    exit 1
fi

anomaly_count="$(awk 'NF > 0 {count++} END {print count + 0}' "$TMP_DIR/anomalies")"
if [ "$anomaly_count" -gt 0 ]; then
    printf '[p6-integrity] ERROR: %d anomaly row(s) across %d checks; no data was changed\n' \
        "$anomaly_count" "$check_count" >&2
    awk -F'\t' 'NR <= 50 {printf "  %s | %s\n", $1, $2}
                NR == 51 {print "  ... more anomaly rows omitted ..."}' \
        "$TMP_DIR/anomalies" >&2
    exit 1
fi

log "PASS: 5 business schemas, $check_count checks, 0 anomalies; READ ONLY, no data changed"
