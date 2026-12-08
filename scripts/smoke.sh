#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"
TMP_DIR="$(mktemp -d)"
ADDRESSES=(192.168.1.20 10.13.13.5)
PRIMARY_ADDRESS=192.168.1.20
SECONDARY_ADDRESS=10.13.13.5
GATEWAY_PRIMARY="http://$PRIMARY_ADDRESS:8080"

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

log() { printf '[smoke] %s\n' "$*"; }
warn() { printf '[smoke] WARN: %s\n' "$*" >&2; }

fail() {
    local service="${2:-}"
    printf '[smoke] ERROR: %s\n' "$1" >&2
    if [ -n "$service" ]; then
        printf '[smoke] inspect: docker compose --env-file %s -p %s -f %s logs --tail=200 %s\n' \
            "$ENV_FILE" "$PROJECT" "$COMPOSE_FILE" "$service" >&2
    fi
    exit 1
}

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

http_get() {
    local url="$1"
    local body="$2"
    curl --noproxy '*' -sS --connect-timeout 5 --max-time 60 \
        -o "$body" -w '%{http_code}' "$url"
}

assert_http_200() {
    local code="$1"
    local label="$2"
    local body="$3"
    [ "$code" = "200" ] || fail "$label returned HTTP $code"
}

assert_status_up() {
    local body="$1"
    local label="$2"
    python3 - "$body" "$label" <<'PY' || fail "$label is not UP"
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)
if data.get("status") != "UP":
    raise SystemExit(1)
PY
}

assert_api_error_body() {
    local body="$1"
    local expected="$2"
    local trace_id="$3"
    local label="$4"
    python3 - "$body" "$expected" "$trace_id" "$label" <<'PY_AUTH' || fail "$label did not return the expected ApiError"
import json
import re
import sys

path, expected, expected_trace, label = sys.argv[1:5]
try:
    with open(path, encoding="utf-8") as handle:
        payload = json.load(handle)
except (OSError, json.JSONDecodeError):
    print(label + ": response is not a JSON error envelope", file=sys.stderr)
    raise SystemExit(1)
if not isinstance(payload, dict):
    print(label + ": response is not a JSON error object", file=sys.stderr)
    raise SystemExit(1)
code = payload.get("code")
trace = payload.get("traceId")
if code != expected:
    print(label + ": code=" + repr(code) + ", expected " + repr(expected), file=sys.stderr)
    raise SystemExit(1)
if not isinstance(trace, str) or not re.fullmatch(r"[0-9a-f]{32}", trace) or trace == "0" * 32:
    print(label + ": traceId is missing or invalid", file=sys.stderr)
    raise SystemExit(1)
if trace != expected_trace:
    print(label + ": traceId does not match the request trace context", file=sys.stderr)
    raise SystemExit(1)
if payload.get("data") is not None:
    print(label + ": error response unexpectedly contains data", file=sys.stderr)
    raise SystemExit(1)
PY_AUTH
}

assert_auth_error() {
    local url="$1"
    local expected_code="$2"
    local label="$3"
    shift 3
    local body="$TMP_DIR/auth-error-$(printf '%s' "$label" | tr -c 'A-Za-z0-9' '_').json"
    local trace_id span_id code
    trace_id="$(openssl rand -hex 16)"
    span_id="$(openssl rand -hex 8)"
    code="$(curl --noproxy '*' -sS --connect-timeout 5 --max-time 30 \
        -H "traceparent: 00-$trace_id-$span_id-01" "$@" \
        -o "$body" -w '%{http_code}' "$url")"
    [ "$code" = "401" ] || fail "$label returned HTTP $code, expected 401"
    assert_api_error_body "$body" "$expected_code" "$trace_id" "$label"
}

db_scalar() {
    local sql="$1"
    compose exec -T mysql sh -c \
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e "$1"' \
        sh "$sql"
}

mysql_tables() {
    db_scalar "SELECT GROUP_CONCAT(table_name ORDER BY table_name) FROM information_schema.tables WHERE table_schema='$1'"
}

mysql_indexes() {
    db_scalar "SELECT CONCAT(table_name,'|',index_name,'|',non_unique,'|',COALESCE(GROUP_CONCAT(column_name ORDER BY seq_in_index SEPARATOR ','),'NULL')) FROM information_schema.statistics WHERE table_schema='$1' GROUP BY table_name,index_name,non_unique ORDER BY table_name,index_name"
}

assert_table() {
    local schema="$1"
    local table="$2"
    local tables="$3"
    printf '%s' ",$tables," | grep -q ",$table," \
        || fail "$schema is missing table $table"
}

assert_no_table() {
    local schema="$1"
    local table="$2"
    local tables="$3"
    if printf '%s' ",$tables," | grep -q ",$table,"; then
        fail "$schema must not contain table $table"
    fi
}

assert_flyway_success() {
    local schema="$1"
    local script="$2"
    local count
    count="$(db_scalar "SELECT COUNT(*) FROM $schema.flyway_schema_history WHERE success=1 AND script='$script'")"
    [ "$count" -ge 1 ] || fail "$schema is missing successful Flyway migration $script"
}

assert_no_failed_migration() {
    local schema="$1"
    local count
    count="$(db_scalar "SELECT COUNT(*) FROM $schema.flyway_schema_history WHERE success=0")"
    [ "$count" = "0" ] || fail "$schema has $count failed Flyway migrations"
}

assert_index_line() {
    local indexes="$1"
    local schema="$2"
    local table="$3"
    local index="$4"
    local unique="$5"
    local columns="$6"
    grep -Fxq "$table|$index|$unique|$columns" <<<"$indexes" \
        || fail "$schema.$table is missing index $index($columns) with unique=$unique"
}

assert_no_index() {
    local indexes="$1"
    local schema="$2"
    local table="$3"
    local index="$4"
    if grep -Fq "$table|$index|" <<<"$indexes"; then
        fail "$schema.$table must not contain index $index"
    fi
}

assert_loopback_mapping() {
    local service="$1"
    local target="$2"
    local expected="$3"
    local actual
    actual="$(compose port "$service" "$target" 2>/dev/null | head -n 1 || true)"
    [ "$actual" = "$expected" ] \
        || fail "$service container port $target is published as '${actual:-none}', expected $expected" "$service"
}

assert_not_published() {
    local service="$1"
    local target="$2"
    local actual
    actual="$(compose port "$service" "$target" 2>/dev/null | head -n 1 || true)"
    case "$actual" in
        ""|":0") ;;
        *) fail "$service container port $target must not be published, found $actual" "$service" ;;
    esac
}

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
command -v curl >/dev/null || fail "curl is required"
command -v python3 >/dev/null || fail "python3 is required"
command -v openssl >/dev/null || fail "openssl is required"
command -v ss >/dev/null || fail "ss is required"

for service in mysql redis nacos seata seata-console rocketmq-nameserver rocketmq-broker rocketmq-proxy \
    sentinel erp-gateway erp-system erp-crm-sales erp-purchase erp-inventory-mes erp-accounting erp-frontend; do
    compose ps --status running --services | grep -qx "$service" \
        || fail "container $service is not running; run scripts/start.sh first" "$service"
done

host_addresses="$(ip -brief -4 addr show)"
grep -q '192\.168\.1\.20/' <<<"$host_addresses" || fail "192.168.1.20 is not present on this host"
grep -q '10\.13\.13\.5/' <<<"$host_addresses" || fail "10.13.13.5 is not present on this host"

log "checking frontend, Nginx /api/health and gateway readiness on both addresses"
for address in "${ADDRESSES[@]}"; do
    front_body="$TMP_DIR/frontend-$address.html"
    code="$(http_get "http://$address:5173/" "$front_body")"
    assert_http_200 "$code" "frontend http://$address:5173/" "$front_body"
    grep -q 'MotoERP' "$front_body" || fail "frontend http://$address:5173/ did not serve the MotoERP page"

    login_page_body="$TMP_DIR/frontend-login-$address.html"
    code="$(http_get "http://$address:5173/login" "$login_page_body")"
    assert_http_200 "$code" "frontend login page via $address" "$login_page_body"
    grep -q 'MotoERP' "$login_page_body" || fail "frontend login page via $address did not serve the SPA shell"
    asset_path="$(grep -oE '/assets/[^"]+\.js' "$login_page_body" | head -n 1 || true)"
    [ -n "$asset_path" ] || fail "frontend login page via $address did not reference a built JavaScript asset"
    asset_body="$TMP_DIR/frontend-asset-$address.js"
    code="$(http_get "http://$address:5173$asset_path" "$asset_body")"
    assert_http_200 "$code" "frontend asset $asset_path via $address" "$asset_body"
    [ -s "$asset_body" ] || fail "frontend asset $asset_path via $address is empty"

    nginx_health_body="$TMP_DIR/frontend-health-$address.json"
    code="$(http_get "http://$address:5173/api/health" "$nginx_health_body")"
    assert_http_200 "$code" "Nginx /api/health via $address" "$nginx_health_body"
    assert_status_up "$nginx_health_body" "Nginx /api/health via $address"

    gateway_health="$TMP_DIR/gateway-health-$address.json"
    code="$(http_get "http://$address:8080/actuator/health/readiness" "$gateway_health")"
    assert_http_200 "$code" "gateway readiness via $address" "$gateway_health"
    assert_status_up "$gateway_health" "gateway readiness via $address"

    nginx_api_body="$TMP_DIR/frontend-api-$address.json"
    code="$(http_get "http://$address:5173/api/system/actuator/health" "$nginx_api_body")"
    assert_http_200 "$code" "Nginx /api proxy via $address" "$nginx_api_body"
    assert_status_up "$nginx_api_body" "Nginx /api proxy via $address"
done

log "checking gateway routes for the five application services"
for route in system sales purchase inventory accounting; do
    route_body="$TMP_DIR/route-$route.json"
    code="$(http_get "$GATEWAY_PRIMARY/api/$route/actuator/health" "$route_body")"
    assert_http_200 "$code" "gateway route $route" "$route_body"
    assert_status_up "$route_body" "gateway route $route"
done

log "checking that unauthenticated and forged-token requests are denied with HTTP 401"
for address in "${ADDRESSES[@]}"; do
    for path in /api/system/does-not-exist /api/sales/does-not-exist /api/system/actuator/info /api/auth/me; do
        assert_auth_error "http://$address:8080$path" AUTH_UNAUTHENTICATED "gateway no-token $path via $address"
    done
    assert_auth_error "http://$address:5173/api/system/does-not-exist" AUTH_UNAUTHENTICATED \
        "Nginx no-token business request via $address"
done
forged_token='eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJtb3RvLWVycCIsImF1ZCI6WyJtb3RvLWVycCJdLCJzdWIiOiIxIiwiZXhwIjo5OTk5OTk5OTk5fQ.AAAA'
assert_auth_error "$GATEWAY_PRIMARY/api/system/does-not-exist" AUTH_UNAUTHENTICATED "gateway forged token" \
    -H "Authorization: Bearer $forged_token"
log "  business paths return 401 with ApiError while health endpoints stay 200"

log "checking strict gateway CORS for the two frontend origins"
cors_target="$GATEWAY_PRIMARY/api/system/actuator/health"
for origin in "http://$PRIMARY_ADDRESS:5173" "http://$SECONDARY_ADDRESS:5173"; do
    cors_key="$(printf '%s' "$origin" | tr -c 'A-Za-z0-9' '_')"
    cors_headers="$TMP_DIR/cors-$cors_key.headers"
    code="$(curl --noproxy '*' -sS --connect-timeout 5 --max-time 30 \
        -X OPTIONS -D "$cors_headers" -o /dev/null -w '%{http_code}' \
        -H "Origin: $origin" \
        -H 'Access-Control-Request-Method: GET' \
        -H 'Access-Control-Request-Headers: traceparent' \
        "$cors_target")"
    [ "$code" = "200" ] || fail "CORS preflight from $origin returned HTTP $code"
    tr -d '\r' < "$cors_headers" | grep -qi "^access-control-allow-origin:[[:space:]]*$origin$" \
        || fail "CORS preflight from $origin did not allow the origin"
    tr -d '\r' < "$cors_headers" | grep -qi '^access-control-allow-credentials:[[:space:]]*true$' \
        || fail "CORS preflight from $origin did not allow credentials"
    tr -d '\r' < "$cors_headers" | grep -qi '^access-control-expose-headers:.*traceparent' \
        || fail "CORS preflight from $origin did not expose traceparent"
done
for origin in "http://untrusted.invalid" "http://$PRIMARY_ADDRESS:5174"; do
    disallowed_headers="$TMP_DIR/cors-disallowed-$(printf '%s' "$origin" | tr -c 'A-Za-z0-9' '_').headers"
    curl --noproxy '*' -sS --connect-timeout 5 --max-time 30 \
        -X OPTIONS -D "$disallowed_headers" -o /dev/null \
        -H "Origin: $origin" \
        -H 'Access-Control-Request-Method: GET' \
        "$cors_target" >/dev/null || true
    if tr -d '\r' < "$disallowed_headers" | grep -qi '^access-control-allow-origin:'; then
        fail "gateway allowed CORS for unconfigured origin $origin"
    fi
done
log "  CORS allows both frontend origins and rejects untrusted origins"

log "checking Nacos configuration and six application registrations"
compose exec -T nacos bash -s <<'SH' || fail "Nacos configuration/service registration check failed" nacos
set -euo pipefail
base="http://127.0.0.1:8848/nacos"
header="$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE"
for data_id in moto-erp-common.yaml erp-gateway.yaml erp-system.yaml erp-crm-sales.yaml erp-purchase.yaml erp-inventory-mes.yaml erp-accounting.yaml; do
    body="$(curl -sS -H "$header" --get "$base/v3/admin/cs/config" \
        --data-urlencode "dataId=$data_id" \
        --data-urlencode "groupName=MOTO_ERP" \
        --data-urlencode "namespaceId=erp-local")"
    printf '%s' "$body" | grep -q '"code":[[:space:]]*0' || {
        printf 'config read failed: %s\n' "$data_id" >&2
        exit 1
    }
    case "$data_id" in
        moto-erp-common.yaml) needle='environment: local' ;;
        *) needle="service-name: ${data_id%.yaml}" ;;
    esac
    printf '%s' "$body" | grep -Fq "$needle" || {
        printf 'config content is unexpected: %s\n' "$data_id" >&2
        exit 1
    }
done
printf 'nacos-configs=7\n'
for service in erp-gateway erp-system erp-crm-sales erp-purchase erp-inventory-mes erp-accounting; do
    body="$(curl -sS -H "$header" --get "$base/v3/admin/ns/service/list" \
        --data-urlencode "namespaceId=erp-local" \
        --data-urlencode "groupNameParam=MOTO_ERP" \
        --data-urlencode "serviceNameParam=$service" \
        --data-urlencode "pageNo=1" \
        --data-urlencode "pageSize=10" \
        --data-urlencode "withInstances=true")"
    printf '%s' "$body" | grep -q "\"serviceName\":\"$service\"" || {
        printf 'service is not registered: %s\n' "$service" >&2
        exit 1
    }
    printf '%s' "$body" | grep -q '"healthy":true' || {
        printf 'service has no healthy instance: %s\n' "$service" >&2
        exit 1
    }
done
printf 'nacos-services=6\n'
SH

log "checking published Sentinel gateway flow and Sales degrade JSON rules"
[ -x "$ROOT_DIR/scripts/p6-state-check.sh" ] \
    || fail "scripts/p6-state-check.sh is missing or not executable"
"$ROOT_DIR/scripts/p6-state-check.sh"
log "  two Sentinel JSON rules are published with the expected resources and thresholds; Sales delay is 0"

log "checking MySQL 9.7.4 and the seven schemas"
mysql_version="$(db_scalar 'SELECT VERSION()')"
case "$mysql_version" in
    9.7.4*) log "  MySQL version $mysql_version" ;;
    *) fail "expected MySQL 9.7.4, got '${mysql_version:-unknown}'" mysql ;;
esac
schemas="$(db_scalar "SELECT GROUP_CONCAT(schema_name ORDER BY schema_name) FROM information_schema.schemata WHERE schema_name IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting','erp_nacos','erp_seata')")"
expected_schemas="erp_accounting,erp_inventory,erp_nacos,erp_purchase,erp_sales,erp_seata,erp_system"
[ "$schemas" = "$expected_schemas" ] \
    || fail "expected the seven ERP schemas, found '${schemas:-none}'" mysql
log "  schemas: $schemas"

nacos_tables="$(db_scalar "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='erp_nacos' AND table_name IN ('config_info','config_info_gray','config_tags_relation','group_capacity','his_config_info','tenant_capacity','tenant_info','users','roles','permissions')")"
[ "$nacos_tables" = "10" ] || fail "expected 10 Nacos official tables, found '$nacos_tables'" mysql
seata_tables="$(db_scalar "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='erp_seata' AND table_name IN ('global_table','branch_table','lock_table','distributed_lock','vgroup_table')")"
[ "$seata_tables" = "5" ] || fail "expected 5 Seata official tables, found '$seata_tables'" mysql
log "  official tables: Nacos $nacos_tables, Seata $seata_tables"

log "checking the five business schemas for their complete P2 tables and migrations"
system_tables="$(mysql_tables erp_system)"
sales_tables="$(mysql_tables erp_sales)"
purchase_tables="$(mysql_tables erp_purchase)"
inventory_tables="$(mysql_tables erp_inventory)"
accounting_tables="$(mysql_tables erp_accounting)"

for table in flyway_schema_history sys_user sys_role sys_permission sys_user_role sys_role_permission; do
    assert_table erp_system "$table" "$system_tables"
done
for table in flyway_schema_history crm_customer crm_contact crm_opportunity crm_follow_up \
    sales_order sales_order_line shipment_instruction outbox_event inbox_message idempotency_record undo_log; do
    assert_table erp_sales "$table" "$sales_tables"
done
for table in flyway_schema_history pur_supplier purchase_order purchase_order_line receipt_instruction \
    outbox_event inbox_message idempotency_record; do
    assert_table erp_purchase "$table" "$purchase_tables"
done
for table in flyway_schema_history inv_item inv_warehouse inv_stock inv_stock_reservation inv_stock_ledger \
    mes_bom mes_bom_line mes_production_order mes_production_material outbox_event inbox_message \
    idempotency_record undo_log; do
    assert_table erp_inventory "$table" "$inventory_tables"
done
for table in flyway_schema_history fin_receivable fin_payable fin_settlement inbox_message idempotency_record; do
    assert_table erp_accounting "$table" "$accounting_tables"
done

for table in outbox_event inbox_message idempotency_record undo_log; do
    assert_no_table erp_system "$table" "$system_tables"
done
assert_no_table erp_purchase undo_log "$purchase_tables"
for table in outbox_event undo_log; do
    assert_no_table erp_accounting "$table" "$accounting_tables"
done

assert_flyway_success erp_system V1__system_schema.sql
assert_flyway_success erp_sales V1__seata_undo_log.sql
assert_flyway_success erp_sales V2__sales_schema.sql
assert_flyway_success erp_sales V3__idempotency_resource_index.sql
assert_flyway_success erp_sales V4__outbox_message_key.sql
assert_flyway_success erp_purchase V1__purchase_schema.sql
assert_flyway_success erp_purchase V2__idempotency_resource_index.sql
assert_flyway_success erp_purchase V3__outbox_message_key.sql
assert_flyway_success erp_inventory V1__seata_undo_log.sql
assert_flyway_success erp_inventory V2__inbox_message.sql
assert_flyway_success erp_inventory V3__inventory_mes_schema.sql
assert_flyway_success erp_inventory V4__idempotency_resource_index.sql
assert_flyway_success erp_inventory V5__inventory_stock_reservation_index.sql
assert_flyway_success erp_inventory V6__outbox_message_key.sql
assert_flyway_success erp_inventory V7__inventory_instruction_line_index.sql
assert_flyway_success erp_accounting V1__accounting_schema.sql
assert_flyway_success erp_accounting V2__idempotency_resource_index.sql
for schema in erp_system erp_sales erp_purchase erp_inventory erp_accounting; do
    assert_no_failed_migration "$schema"
done
log "  erp_system tables: $system_tables"
log "  erp_sales tables: $sales_tables"
log "  erp_purchase tables: $purchase_tables"
log "  erp_inventory tables: $inventory_tables"
log "  erp_accounting tables: $accounting_tables"

p1_tables="$(db_scalar "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting') AND LOWER(table_name) REGEXP '^p1_'")"
[ "$p1_tables" = "0" ] || fail "found $p1_tables residual P1 business tables" mysql
p1_history="$(db_scalar "SELECT COUNT(*) FROM (SELECT script FROM erp_system.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_sales.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_purchase.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_inventory.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_accounting.flyway_schema_history WHERE LOWER(script) LIKE '%p1%') p1_history")"
[ "$p1_history" = "0" ] || fail "found $p1_history residual P1 Flyway migrations" mysql
fk_count="$(db_scalar "SELECT COUNT(*) FROM information_schema.table_constraints WHERE constraint_type='FOREIGN KEY' AND constraint_schema IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting','erp_nacos','erp_seata')")"
[ "$fk_count" = "0" ] || fail "found $fk_count physical foreign keys in project schemas" mysql
log "  no P1 tables/history and no physical foreign keys"
message_key_columns="$(db_scalar "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema IN ('erp_sales','erp_purchase','erp_inventory') AND table_name='outbox_event' AND column_name='message_key' AND data_type='varchar' AND character_maximum_length=128 AND is_nullable='NO'")"
[ "$message_key_columns" = "3" ] || fail "outbox message_key must exist and be non-null in Sales, Purchase and Inventory" mysql
log "  persistent Outbox message_key is present in all three producer schemas"

log "checking key logical-reference indexes and combined uniqueness constraints"
system_indexes="$(mysql_indexes erp_system)"
sales_indexes="$(mysql_indexes erp_sales)"
purchase_indexes="$(mysql_indexes erp_purchase)"
inventory_indexes="$(mysql_indexes erp_inventory)"
accounting_indexes="$(mysql_indexes erp_accounting)"

assert_index_line "$system_indexes" erp_system sys_user uk_sys_user_username 0 username
assert_index_line "$system_indexes" erp_system sys_role uk_sys_role_code 0 code
assert_index_line "$system_indexes" erp_system sys_permission uk_sys_permission_code 0 code
assert_index_line "$system_indexes" erp_system sys_permission idx_sys_permission_parent 1 parent_id
assert_index_line "$system_indexes" erp_system sys_user_role uk_sys_user_role 0 user_id,role_id
assert_index_line "$system_indexes" erp_system sys_user_role idx_sys_user_role_role 1 role_id
assert_index_line "$system_indexes" erp_system sys_role_permission uk_sys_role_permission 0 role_id,permission_id
assert_index_line "$system_indexes" erp_system sys_role_permission idx_sys_role_permission_permission 1 permission_id

assert_index_line "$sales_indexes" erp_sales crm_customer uk_crm_customer_code 0 code
assert_index_line "$sales_indexes" erp_sales crm_customer idx_crm_customer_owner 1 owner_id
assert_index_line "$sales_indexes" erp_sales crm_customer idx_crm_customer_status 1 status
assert_index_line "$sales_indexes" erp_sales crm_contact idx_crm_contact_customer 1 customer_id
assert_index_line "$sales_indexes" erp_sales crm_opportunity uk_crm_opportunity_code 0 code
assert_index_line "$sales_indexes" erp_sales crm_opportunity idx_crm_opportunity_customer 1 customer_id
assert_index_line "$sales_indexes" erp_sales crm_opportunity idx_crm_opportunity_owner 1 owner_id
assert_index_line "$sales_indexes" erp_sales crm_follow_up idx_crm_follow_customer 1 customer_id
assert_index_line "$sales_indexes" erp_sales crm_follow_up idx_crm_follow_opportunity 1 opportunity_id
assert_index_line "$sales_indexes" erp_sales crm_follow_up idx_crm_follow_creator 1 created_by
assert_index_line "$sales_indexes" erp_sales sales_order uk_sales_order_no 0 order_no
assert_index_line "$sales_indexes" erp_sales sales_order uk_sales_order_opportunity 0 opportunity_id
assert_index_line "$sales_indexes" erp_sales sales_order idx_sales_order_customer 1 customer_id
assert_index_line "$sales_indexes" erp_sales sales_order idx_sales_order_warehouse 1 warehouse_id
assert_index_line "$sales_indexes" erp_sales sales_order idx_sales_order_current_shipment 1 current_shipment_id
assert_index_line "$sales_indexes" erp_sales sales_order idx_sales_order_creator 1 created_by
assert_index_line "$sales_indexes" erp_sales sales_order_line uk_sales_line_number 0 order_id,line_no
assert_index_line "$sales_indexes" erp_sales sales_order_line uk_sales_line_item 0 order_id,item_id
assert_index_line "$sales_indexes" erp_sales sales_order_line idx_sales_line_item 1 item_id
assert_index_line "$sales_indexes" erp_sales shipment_instruction uk_shipment_no 0 shipment_no
assert_index_line "$sales_indexes" erp_sales shipment_instruction uk_shipment_request 0 request_id
assert_index_line "$sales_indexes" erp_sales shipment_instruction idx_shipment_order 1 sales_order_id
assert_index_line "$sales_indexes" erp_sales shipment_instruction idx_shipment_warehouse 1 warehouse_id
assert_index_line "$sales_indexes" erp_sales outbox_event uk_outbox_event_id 0 event_id
assert_index_line "$sales_indexes" erp_sales outbox_event idx_outbox_trace 1 trace_id
assert_index_line "$sales_indexes" erp_sales inbox_message uk_inbox_consumer_event 0 consumer_name,event_id
assert_index_line "$sales_indexes" erp_sales inbox_message idx_inbox_event_id 1 event_id
assert_index_line "$sales_indexes" erp_sales idempotency_record uk_idempotency_user_operation_key 0 user_id,operation,idem_key
assert_index_line "$sales_indexes" erp_sales idempotency_record idx_idempotency_operation_resource 1 operation,resource_id
assert_no_index "$sales_indexes" erp_sales idempotency_record idx_idempotency_user
assert_index_line "$sales_indexes" erp_sales undo_log ux_undo_log 0 xid,branch_id
assert_index_line "$sales_indexes" erp_sales undo_log ix_log_created 1 log_created

assert_index_line "$purchase_indexes" erp_purchase pur_supplier uk_pur_supplier_code 0 code
assert_index_line "$purchase_indexes" erp_purchase pur_supplier idx_pur_supplier_status 1 status
assert_index_line "$purchase_indexes" erp_purchase purchase_order uk_purchase_order_no 0 order_no
assert_index_line "$purchase_indexes" erp_purchase purchase_order idx_purchase_order_supplier 1 supplier_id
assert_index_line "$purchase_indexes" erp_purchase purchase_order idx_purchase_order_warehouse 1 warehouse_id
assert_index_line "$purchase_indexes" erp_purchase purchase_order idx_purchase_order_current_receipt 1 current_receipt_id
assert_index_line "$purchase_indexes" erp_purchase purchase_order idx_purchase_order_creator 1 created_by
assert_index_line "$purchase_indexes" erp_purchase purchase_order_line uk_purchase_line_number 0 order_id,line_no
assert_index_line "$purchase_indexes" erp_purchase purchase_order_line uk_purchase_line_item 0 order_id,item_id
assert_index_line "$purchase_indexes" erp_purchase purchase_order_line idx_purchase_line_item 1 item_id
assert_index_line "$purchase_indexes" erp_purchase receipt_instruction uk_receipt_no 0 receipt_no
assert_index_line "$purchase_indexes" erp_purchase receipt_instruction uk_receipt_request 0 request_id
assert_index_line "$purchase_indexes" erp_purchase receipt_instruction idx_receipt_order 1 purchase_order_id
assert_index_line "$purchase_indexes" erp_purchase receipt_instruction idx_receipt_warehouse 1 warehouse_id
assert_index_line "$purchase_indexes" erp_purchase outbox_event uk_outbox_event_id 0 event_id
assert_index_line "$purchase_indexes" erp_purchase outbox_event idx_outbox_trace 1 trace_id
assert_index_line "$purchase_indexes" erp_purchase inbox_message uk_inbox_consumer_event 0 consumer_name,event_id
assert_index_line "$purchase_indexes" erp_purchase idempotency_record uk_idempotency_user_operation_key 0 user_id,operation,idem_key
assert_index_line "$purchase_indexes" erp_purchase idempotency_record idx_idempotency_operation_resource 1 operation,resource_id
assert_no_index "$purchase_indexes" erp_purchase idempotency_record idx_idempotency_user

assert_index_line "$inventory_indexes" erp_inventory inv_item uk_inv_item_code 0 code
assert_index_line "$inventory_indexes" erp_inventory inv_item idx_inv_item_type_status 1 item_type,status
assert_index_line "$inventory_indexes" erp_inventory inv_warehouse uk_inv_warehouse_code 0 code
assert_index_line "$inventory_indexes" erp_inventory inv_warehouse idx_inv_warehouse_status 1 status
assert_index_line "$inventory_indexes" erp_inventory inv_stock uk_inv_stock_item_warehouse 0 item_id,warehouse_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock idx_inv_stock_warehouse 1 warehouse_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_reservation uk_inv_reservation_request_line 0 request_id,owner_line_id
assert_no_index "$inventory_indexes" erp_inventory inv_stock_reservation uk_inv_reservation_request
assert_index_line "$inventory_indexes" erp_inventory inv_stock_reservation uk_inv_reservation_owner 0 owner_type,owner_id,owner_line_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_reservation idx_inv_reservation_item 1 item_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_reservation idx_inv_reservation_warehouse 1 warehouse_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_reservation idx_inv_reservation_owner_id 1 owner_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_ledger uk_inv_ledger_movement_no 0 movement_no
assert_index_line "$inventory_indexes" erp_inventory inv_stock_ledger uk_inv_ledger_request 0 request_id,movement_type,line_no
assert_index_line "$inventory_indexes" erp_inventory inv_stock_ledger uk_inv_ledger_instruction 0 NULL
assert_index_line "$inventory_indexes" erp_inventory inv_stock_ledger idx_inv_ledger_biz 1 biz_type,biz_id,biz_line_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_ledger idx_inv_ledger_item 1 item_id
assert_index_line "$inventory_indexes" erp_inventory inv_stock_ledger idx_inv_ledger_warehouse 1 warehouse_id
assert_index_line "$inventory_indexes" erp_inventory mes_bom uk_mes_bom_product_version 0 product_item_id,bom_version
assert_index_line "$inventory_indexes" erp_inventory mes_bom idx_mes_bom_product_status 1 product_item_id,status
assert_index_line "$inventory_indexes" erp_inventory mes_bom_line uk_mes_bom_line_number 0 bom_id,line_no
assert_index_line "$inventory_indexes" erp_inventory mes_bom_line uk_mes_bom_line_component 0 bom_id,component_item_id
assert_index_line "$inventory_indexes" erp_inventory mes_bom_line idx_mes_bom_line_component 1 component_item_id
assert_index_line "$inventory_indexes" erp_inventory mes_production_order uk_mes_production_order_no 0 order_no
assert_index_line "$inventory_indexes" erp_inventory mes_production_order idx_mes_production_product 1 product_item_id
assert_index_line "$inventory_indexes" erp_inventory mes_production_order idx_mes_production_warehouse 1 warehouse_id
assert_index_line "$inventory_indexes" erp_inventory mes_production_order idx_mes_production_bom 1 bom_id
assert_index_line "$inventory_indexes" erp_inventory mes_production_material uk_mes_material_order_component 0 production_order_id,component_item_id
assert_index_line "$inventory_indexes" erp_inventory mes_production_material uk_mes_material_order_line 0 production_order_id,line_no
assert_index_line "$inventory_indexes" erp_inventory mes_production_material idx_mes_material_component 1 component_item_id
assert_index_line "$inventory_indexes" erp_inventory outbox_event uk_outbox_event_id 0 event_id
assert_index_line "$inventory_indexes" erp_inventory outbox_event idx_outbox_trace 1 trace_id
assert_index_line "$inventory_indexes" erp_inventory inbox_message uk_inbox_consumer_event 0 consumer_name,event_id
assert_index_line "$inventory_indexes" erp_inventory idempotency_record uk_idempotency_user_operation_key 0 user_id,operation,idem_key
assert_index_line "$inventory_indexes" erp_inventory idempotency_record idx_idempotency_operation_resource 1 operation,resource_id
assert_no_index "$inventory_indexes" erp_inventory idempotency_record idx_idempotency_user
assert_index_line "$inventory_indexes" erp_inventory undo_log ux_undo_log 0 xid,branch_id
assert_index_line "$inventory_indexes" erp_inventory undo_log ix_log_created 1 log_created

assert_index_line "$accounting_indexes" erp_accounting fin_receivable uk_fin_receivable_no 0 receivable_no
assert_index_line "$accounting_indexes" erp_accounting fin_receivable uk_fin_receivable_event 0 source_event_id
assert_index_line "$accounting_indexes" erp_accounting fin_receivable uk_fin_receivable_shipment 0 source_shipment_id
assert_index_line "$accounting_indexes" erp_accounting fin_receivable idx_fin_receivable_order 1 sales_order_id
assert_index_line "$accounting_indexes" erp_accounting fin_receivable idx_fin_receivable_customer 1 customer_id
assert_index_line "$accounting_indexes" erp_accounting fin_payable uk_fin_payable_no 0 payable_no
assert_index_line "$accounting_indexes" erp_accounting fin_payable uk_fin_payable_event 0 source_event_id
assert_index_line "$accounting_indexes" erp_accounting fin_payable uk_fin_payable_receipt 0 source_receipt_id
assert_index_line "$accounting_indexes" erp_accounting fin_payable idx_fin_payable_order 1 purchase_order_id
assert_index_line "$accounting_indexes" erp_accounting fin_payable idx_fin_payable_supplier 1 supplier_id
assert_index_line "$accounting_indexes" erp_accounting fin_settlement uk_fin_settlement_no 0 settlement_no
assert_index_line "$accounting_indexes" erp_accounting fin_settlement uk_fin_settlement_request 0 request_id
assert_index_line "$accounting_indexes" erp_accounting fin_settlement idx_fin_settlement_target 1 settlement_type,target_id
assert_index_line "$accounting_indexes" erp_accounting fin_settlement idx_fin_settlement_creator 1 created_by
assert_index_line "$accounting_indexes" erp_accounting inbox_message uk_inbox_consumer_event 0 consumer_name,event_id
assert_index_line "$accounting_indexes" erp_accounting idempotency_record uk_idempotency_user_operation_key 0 user_id,operation,idem_key
assert_index_line "$accounting_indexes" erp_accounting idempotency_record idx_idempotency_operation_resource 1 operation,resource_id
assert_no_index "$accounting_indexes" erp_accounting idempotency_record idx_idempotency_user
log "  all documented key unique constraints and logical-reference indexes are present"

log "checking schema-scoped MySQL accounts and their exact privileges"
compose exec -T mysql sh -s <<'SH' || fail "schema-scoped database account check failed" mysql
set -eu
check_account() {
    user="$1"
    pass="$2"
    schema="$3"
    grantee="CONCAT(QUOTE('$user'), '@', QUOTE('%'))"
    visible="$(MYSQL_PWD="$pass" mysql -h 127.0.0.1 -u "$user" -N -B -e 'SHOW DATABASES' | grep '^erp' | sort | tr '\n' ',')"
    [ "$visible" = "$schema," ] || {
        printf '%s sees unexpected schemas\n' "$user" >&2
        exit 1
    }
    privileges="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT GROUP_CONCAT(privilege_type ORDER BY privilege_type) FROM information_schema.schema_privileges WHERE grantee = $grantee")"
    [ "$privileges" = "ALTER,CREATE,DELETE,DROP,INDEX,INSERT,SELECT,UPDATE" ] || {
        printf '%s has unexpected schema privileges\n' "$user" >&2
        exit 1
    }
    cross="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM information_schema.schema_privileges WHERE grantee = $grantee AND table_schema <> '$schema'")"
    [ "$cross" = "0" ] || {
        printf '%s has privileges on another schema\n' "$user" >&2
        exit 1
    }
    grantable="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM information_schema.schema_privileges WHERE grantee = $grantee AND is_grantable = 'YES'")"
    [ "$grantable" = "0" ] || {
        printf '%s has GRANT OPTION\n' "$user" >&2
        exit 1
    }
    global="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM information_schema.user_privileges WHERE grantee = $grantee AND privilege_type <> 'USAGE'")"
    [ "$global" = "0" ] || {
        printf '%s has unexpected global privileges\n' "$user" >&2
        exit 1
    }
    global_grant="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM mysql.user WHERE User='$user' AND Grant_priv='Y'")"
    [ "$global_grant" = "0" ] || {
        printf '%s has a global GRANT OPTION\n' "$user" >&2
        exit 1
    }
    table_privs="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM information_schema.table_privileges WHERE grantee = $grantee")"
    column_privs="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM information_schema.column_privileges WHERE grantee = $grantee")"
    [ "$table_privs" = "0" ] && [ "$column_privs" = "0" ] || {
        printf '%s has table or column grants\n' "$user" >&2
        exit 1
    }
    own_rows="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM mysql.db WHERE User='$user' AND Host='%' AND Db='$schema' AND Grant_priv='N'")"
    other_rows="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
        "SELECT COUNT(*) FROM mysql.db WHERE User='$user' AND (Db <> '$schema' OR Host <> '%' OR Grant_priv='Y')")"
    [ "$own_rows" = "1" ] && [ "$other_rows" = "0" ] || {
        printf '%s has unexpected mysql.db rows\n' "$user" >&2
        exit 1
    }
}
check_account erp_system "$MYSQL_SYSTEM_PASSWORD" erp_system
check_account erp_sales "$MYSQL_SALES_PASSWORD" erp_sales
check_account erp_purchase "$MYSQL_PURCHASE_PASSWORD" erp_purchase
check_account erp_inventory "$MYSQL_INVENTORY_PASSWORD" erp_inventory
check_account erp_accounting "$MYSQL_ACCOUNTING_PASSWORD" erp_accounting
check_account nacos "$MYSQL_NACOS_PASSWORD" erp_nacos
check_account seata "$MYSQL_SEATA_PASSWORD" erp_seata
printf 'schema-accounts=7\n'
SH
log "  all seven accounts can see only their own schema and have no GRANT OPTION or cross-schema grants"

log "checking real account-level DML and rollback for the five business schemas"
compose exec -T mysql sh -s <<'SH' || fail "account-level DML probe failed" mysql
set -eu

probe_system_role() {
    user="$1"
    pass="$2"
    schema="$3"
    output="$(MYSQL_PWD="$pass" mysql --protocol=tcp -h 127.0.0.1 -u "$user" \
        --default-character-set=utf8mb4 -N -B "$schema" 2>/dev/null <<SQL
START TRANSACTION;
INSERT INTO sys_role (code, name, status, version) VALUES ('P2_ACCOUNT_CRUD', 'P2_ACCOUNT_CRUD_PROBE', 'ACTIVE', 0);
SELECT CONCAT('p2_system_after_insert=', COUNT(*)) FROM sys_role WHERE code = 'P2_ACCOUNT_CRUD';
UPDATE sys_role SET name = 'P2_ACCOUNT_CRUD_UPDATED' WHERE code = 'P2_ACCOUNT_CRUD';
SELECT CONCAT('p2_system_after_update=', name) FROM sys_role WHERE code = 'P2_ACCOUNT_CRUD';
DELETE FROM sys_role WHERE code = 'P2_ACCOUNT_CRUD';
SELECT CONCAT('p2_system_after_delete=', COUNT(*)) FROM sys_role WHERE code = 'P2_ACCOUNT_CRUD';
ROLLBACK;
SQL
    )" || {
        printf 'erp_system account-level DML probe failed\n' >&2
        exit 1
    }
    printf '%s\n' "$output" | grep -Fxq 'p2_system_after_insert=1' || {
        printf 'erp_system INSERT/SELECT assertion failed\n' >&2
        exit 1
    }
    printf '%s\n' "$output" | grep -Fxq 'p2_system_after_update=P2_ACCOUNT_CRUD_UPDATED' || {
        printf 'erp_system UPDATE/SELECT assertion failed\n' >&2
        exit 1
    }
    printf '%s\n' "$output" | grep -Fxq 'p2_system_after_delete=0' || {
        printf 'erp_system DELETE/SELECT assertion failed\n' >&2
        exit 1
    }
    printf 'erp_system-account-crud=ok\n'
}

probe_idempotency() {
    user="$1"
    pass="$2"
    schema="$3"
    prefix="$4"
    output="$(MYSQL_PWD="$pass" mysql --protocol=tcp -h 127.0.0.1 -u "$user" \
        --default-character-set=utf8mb4 -N -B "$schema" 2>/dev/null <<SQL
START TRANSACTION;
INSERT INTO idempotency_record (user_id, operation, idem_key, request_hash, status, expires_at)
VALUES (1, 'P2_ACCOUNT_CRUD', 'account-crud-check', REPEAT('a', 64), 'FAILED', UTC_TIMESTAMP(6) + INTERVAL 1 HOUR);
SELECT CONCAT('${prefix}_after_insert=', COUNT(*)) FROM idempotency_record
 WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check';
UPDATE idempotency_record SET status = 'COMPLETED'
 WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check';
SELECT CONCAT('${prefix}_after_update=', status) FROM idempotency_record
 WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check';
DELETE FROM idempotency_record
 WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check';
SELECT CONCAT('${prefix}_after_delete=', COUNT(*)) FROM idempotency_record
 WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check';
ROLLBACK;
SQL
    )" || {
        printf '%s account-level DML probe failed\n' "$schema" >&2
        exit 1
    }
    printf '%s\n' "$output" | grep -Fxq "${prefix}_after_insert=1" || {
        printf '%s INSERT/SELECT assertion failed\n' "$schema" >&2
        exit 1
    }
    printf '%s\n' "$output" | grep -Fxq "${prefix}_after_update=COMPLETED" || {
        printf '%s UPDATE/SELECT assertion failed\n' "$schema" >&2
        exit 1
    }
    printf '%s\n' "$output" | grep -Fxq "${prefix}_after_delete=0" || {
        printf '%s DELETE/SELECT assertion failed\n' "$schema" >&2
        exit 1
    }
    printf '%s-account-crud=ok\n' "$schema"
}

probe_system_role erp_system "$MYSQL_SYSTEM_PASSWORD" erp_system
probe_idempotency erp_sales "$MYSQL_SALES_PASSWORD" erp_sales p2_sales
probe_idempotency erp_purchase "$MYSQL_PURCHASE_PASSWORD" erp_purchase p2_purchase
probe_idempotency erp_inventory "$MYSQL_INVENTORY_PASSWORD" erp_inventory p2_inventory
probe_idempotency erp_accounting "$MYSQL_ACCOUNTING_PASSWORD" erp_accounting p2_accounting

remaining="$(MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e "
SELECT (SELECT COUNT(*) FROM erp_system.sys_role WHERE code = 'P2_ACCOUNT_CRUD')
     + (SELECT COUNT(*) FROM erp_sales.idempotency_record WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check')
     + (SELECT COUNT(*) FROM erp_purchase.idempotency_record WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check')
     + (SELECT COUNT(*) FROM erp_inventory.idempotency_record WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check')
     + (SELECT COUNT(*) FROM erp_accounting.idempotency_record WHERE user_id = 1 AND operation = 'P2_ACCOUNT_CRUD' AND idem_key = 'account-crud-check')" 2>/dev/null)" || {
    printf 'could not verify committed probe residue\n' >&2
    exit 1
}
[ "$remaining" = "0" ] || {
    printf 'committed account-level DML probe rows remain: %s\n' "$remaining" >&2
    exit 1
}
printf 'p2-account-crud-probes=5 committed=0\n'
SH
log "  account-level INSERT/SELECT/UPDATE/DELETE probes passed and rolled back for 5 schemas"

export SMOKE_GATEWAY_URL="$GATEWAY_PRIMARY"
export SMOKE_ENV_FILE="$ENV_FILE"
export SMOKE_TMP_DIR="$TMP_DIR"
export SMOKE_PRIVATE_KEY="$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem"
export SMOKE_LOGOUT_STATE="$TMP_DIR/logout-state"
export SMOKE_P2_SUMMARY="$TMP_DIR/p2-summary"
export SMOKE_P3_SUMMARY="$TMP_DIR/p3-summary"
export SMOKE_P4_SUMMARY="$TMP_DIR/p4-summary"
export SMOKE_P5_SUMMARY="$TMP_DIR/p5-summary"
export SMOKE_P6_SUMMARY="$TMP_DIR/p6-summary"
export SMOKE_P3_STATE="$TMP_DIR/p3-state"
export SMOKE_COMPOSE_FILE="$COMPOSE_FILE"
export SMOKE_PROJECT="$PROJECT"

log "checking real P2 authentication, RBAC, master data, BOM, user/role lifecycle and logout"
python3 - <<'PY_P2' || fail "P2 API acceptance failed"
import base64
import json
import os
import secrets
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor

BASE = os.environ["SMOKE_GATEWAY_URL"].rstrip("/")
ENV_FILE = os.environ["SMOKE_ENV_FILE"]
TMP_DIR = os.environ["SMOKE_TMP_DIR"]
PRIVATE_KEY = os.environ["SMOKE_PRIVATE_KEY"]
LOGOUT_STATE = os.environ["SMOKE_LOGOUT_STATE"]
SUMMARY = os.environ["SMOKE_P2_SUMMARY"]

DEMO_ROLES = ("ADMIN", "SALES", "PURCHASE", "WAREHOUSE", "PRODUCTION", "FINANCE")
REQUESTS = 0
BOM_CREATES = 0
CONCURRENT_BOM_PAIRS = 3
REQUEST_LOCK = threading.Lock()
THREAD_LOCAL = threading.local()


class SmokeFailure(RuntimeError):
    pass


def load_env():
    values = {}
    with open(ENV_FILE, encoding="utf-8") as handle:
        for raw_line in handle:
            line = raw_line.rstrip("\r\n")
            if not line or line.lstrip().startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key.strip()] = value
    return values


ENV = load_env()


def demo_password(name):
    key = "ERP_DEMO_" + name.upper() + "_PASSWORD"
    value = os.environ.get(key) or ENV.get(key)
    if not value or len(value) < 8 or value.startswith("replace-with"):
        raise SmokeFailure("missing or invalid local demo password for " + name)
    return value


def safe_summary(payload):
    if not isinstance(payload, dict):
        return ""
    parts = []
    code = payload.get("code")
    message = payload.get("message")
    trace = payload.get("traceId")
    if code is not None:
        parts.append("code=" + str(code))
    if isinstance(message, str) and message:
        parts.append("message=" + message[:200].replace("\n", " "))
    if trace is not None:
        parts.append("traceId=" + str(trace))
    return (" " + " ".join(parts)) if parts else ""


def validate_trace(payload, label, expected_trace):
    trace = payload.get("traceId")
    if not isinstance(trace, str) or len(trace) != 32 or any(ch not in "0123456789abcdef" for ch in trace):
        raise SmokeFailure(label + ": traceId is missing or invalid")
    if trace == "0" * 32:
        raise SmokeFailure(label + ": traceId is the invalid all-zero value")
    if trace != expected_trace:
        raise SmokeFailure(label + ": traceId does not match the request trace context")
    return trace


def request_opener():
    opener = getattr(THREAD_LOCAL, "opener", None)
    if opener is None:
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        THREAD_LOCAL.opener = opener
    return opener


def raw_request(method, path, body=None, token=None, idem=None, label=None):
    global REQUESTS
    with REQUEST_LOCK:
        REQUESTS += 1
    label = label or (method + " " + path)
    trace_id = secrets.token_hex(16)
    traceparent = "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"
    headers = {"Accept": "application/json", "traceparent": traceparent}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if idem is not None:
        headers["Idempotency-Key"] = idem
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    try:
        with request_opener().open(request, timeout=30) as response:
            status = response.status
            raw = response.read()
    except urllib.error.HTTPError as error:
        status = error.code
        raw = error.read()
    except urllib.error.URLError:
        raise SmokeFailure(label + ": gateway is unreachable") from None
    payload = None
    if raw:
        try:
            payload = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            payload = None
    return status, payload, trace_id, label


def call(method, path, body=None, token=None, idem=None, expected=(200,), label=None):
    status, payload, trace_id, label = raw_request(method, path, body, token, idem, label)
    if status not in expected:
        raise SmokeFailure(label + ": HTTP " + str(status) + safe_summary(payload))
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON object")
    validate_trace(payload, label, trace_id)
    if payload.get("code") != "OK":
        raise SmokeFailure(label + ": code=" + repr(payload.get("code")) + safe_summary(payload))
    return payload.get("data")


def expect_error(method, path, expected_status, expected_code, body=None, token=None, idem=None, label=None):
    status, payload, trace_id, label = raw_request(method, path, body, token, idem, label)
    if status != expected_status:
        raise SmokeFailure(label + ": HTTP " + str(status) + safe_summary(payload))
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON error envelope")
    validate_trace(payload, label, trace_id)
    if payload.get("code") != expected_code:
        raise SmokeFailure(label + ": code=" + repr(payload.get("code")) + ", expected " + repr(expected_code) +
                           safe_summary(payload))
    if payload.get("data") is not None:
        raise SmokeFailure(label + ": error response unexpectedly contains data")
    return payload


def check_delete(path, token, label):
    status, payload, trace_id, label = raw_request("DELETE", path, token=token, label=label)
    if status not in (404, 405):
        raise SmokeFailure(label + ": DELETE returned HTTP " + str(status) + safe_summary(payload))
    if isinstance(payload, dict) and payload.get("traceId") is not None:
        validate_trace(payload, label, trace_id)


def flatten_nodes(nodes):
    result = []
    stack = list(nodes or [])
    while stack:
        node = stack.pop()
        if not isinstance(node, dict):
            continue
        result.append(node)
        stack.extend(node.get("children") or [])
    return result


def node_codes(nodes):
    return {node.get("code") for node in flatten_nodes(nodes) if node.get("code")}


def find_node(nodes, code):
    for node in flatten_nodes(nodes):
        if node.get("code") == code:
            return node
    return None


def login(name, password=None, label=None):
    password = password if password is not None else demo_password(name)
    data = call("POST", "/api/auth/login", {"username": name, "password": password},
                label=label or ("login " + name))
    if not isinstance(data, dict):
        raise SmokeFailure("login " + name + ": response data is missing")
    token = data.get("accessToken")
    if not isinstance(token, str) or not token or token.count(".") != 2:
        raise SmokeFailure("login " + name + ": no usable access token was returned")
    if data.get("tokenType") != "Bearer":
        raise SmokeFailure("login " + name + ": unexpected token type")
    expires_in = data.get("expiresIn")
    if not isinstance(expires_in, int) or expires_in <= 0:
        raise SmokeFailure("login " + name + ": invalid expiresIn")
    user = data.get("user")
    if not isinstance(user, dict) or user.get("username") != name:
        raise SmokeFailure("login " + name + ": profile does not match the account")
    return data


def assert_profile(name, profile, expected_role, required_auth, forbidden_auth,
                   required_menus, forbidden_menus, exact_menus=None, forbid_system=False):
    roles = set(profile.get("roles") or [])
    authorities = set(profile.get("authorities") or [])
    menus = node_codes(profile.get("menus"))
    if roles != {expected_role}:
        raise SmokeFailure(name + ": roles " + repr(sorted(roles)) + " do not match " + expected_role)
    missing = required_auth - authorities
    if missing:
        raise SmokeFailure(name + ": missing authorities " + ",".join(sorted(missing)))
    unexpected = forbidden_auth & authorities
    if unexpected:
        raise SmokeFailure(name + ": unexpected authorities " + ",".join(sorted(unexpected)))
    if forbid_system and any(value.startswith("system:") for value in authorities):
        raise SmokeFailure(name + ": non-admin account has system authorities")
    missing_menus = required_menus - menus
    if missing_menus:
        raise SmokeFailure(name + ": missing menus " + ",".join(sorted(missing_menus)))
    unexpected_menus = forbidden_menus & menus
    if unexpected_menus:
        raise SmokeFailure(name + ": unexpected menus " + ",".join(sorted(unexpected_menus)))
    if exact_menus is not None and menus != exact_menus:
        raise SmokeFailure(name + ": menu set " + repr(sorted(menus)) + " does not match the role")
    return roles, authorities, menus


def find_master(path, token, code):
    query = urllib.parse.urlencode({"page": 1, "size": 100, "keyword": code, "sort": "code,asc"})
    data = call("GET", path + "?" + query, token=token, label="list " + path)
    content = data.get("content") if isinstance(data, dict) else None
    if not isinstance(content, list):
        raise SmokeFailure("list " + path + ": content is missing")
    exact = [item for item in content if item.get("code") == code]
    if len(exact) > 1:
        raise SmokeFailure("duplicate business code " + code)
    return exact[0] if exact else None


def assert_exactly_one(path, token, code):
    query = urllib.parse.urlencode({"page": 1, "size": 100, "keyword": code, "sort": "code,asc"})
    data = call("GET", path + "?" + query, token=token, label="find " + code)
    content = data.get("content") if isinstance(data, dict) else None
    exact = [item for item in content or [] if item.get("code") == code]
    if len(exact) != 1:
        raise SmokeFailure(code + ": expected exactly one record, found " + str(len(exact)))
    return exact[0]


def ensure_master(spec, token):
    existing = find_master(spec["path"], token, spec["code"])
    created = call("POST", spec["path"], spec["body"], token=token, idem=spec["key"],
                   expected=(200, 201), label="create " + spec["code"])
    if not isinstance(created, dict) or not isinstance(created.get("id"), int):
        raise SmokeFailure("create " + spec["code"] + ": no id was returned")
    replayed = call("POST", spec["path"], spec["body"], token=token, idem=spec["key"],
                    expected=(200, 201), label="replay " + spec["code"])
    if replayed.get("id") != created.get("id"):
        raise SmokeFailure("replay " + spec["code"] + ": id changed for the same idempotency key")
    if existing is not None and existing.get("id") != created.get("id"):
        raise SmokeFailure("replay " + spec["code"] + ": existing record was not reused")
    live = assert_exactly_one(spec["path"], token, spec["code"])
    if live.get("id") != created.get("id"):
        raise SmokeFailure("create " + spec["code"] + ": stored record does not match the response")
    return live


def update_master(path, token, live, body, suffix):
    update_body = dict(body)
    update_body["name"] = body["name"] + suffix
    update_body["version"] = live["version"]
    updated = call("PUT", path + "/" + str(live["id"]), update_body, token=token,
                   label="update " + live["code"])
    if updated.get("version") != live["version"] + 1:
        raise SmokeFailure(live["code"] + ": version did not increment")
    if updated.get("name") != update_body["name"]:
        raise SmokeFailure(live["code"] + ": updated name was not returned")
    current = call("GET", path + "/" + str(live["id"]), token=token, label="read " + live["code"])
    if current.get("version") != updated.get("version") or current.get("name") != update_body["name"]:
        raise SmokeFailure(live["code"] + ": real database state does not match the update")
    stale = dict(update_body)
    stale["version"] = live["version"]
    expect_error("PUT", path + "/" + str(live["id"]), 409, "COMMON_STATE_CONFLICT",
                 body=stale, token=token, label="stale update " + live["code"])
    return current


def list_boms(product_code, token, status=None):
    params = {"page": 1, "size": 100, "keyword": product_code, "sort": "bomVersion,desc"}
    if status:
        params["status"] = status
    data = call("GET", "/api/mes/boms?" + urllib.parse.urlencode(params), token=token,
                label="list BOMs " + product_code)
    content = data.get("content") if isinstance(data, dict) else None
    if not isinstance(content, list):
        raise SmokeFailure("list BOMs " + product_code + ": content is missing")
    return content


def create_bom(fg_id, version, lines, remark, token):
    global BOM_CREATES
    body = {"productItemId": fg_id, "bomVersion": version, "remark": remark, "lines": lines}
    key = "SMOKE-BOM-CREATE-" + str(fg_id) + "-" + str(version)
    created = call("POST", "/api/mes/boms", body, token=token, idem=key, expected=(200, 201),
                   label="create BOM v" + str(version))
    replayed = call("POST", "/api/mes/boms", body, token=token, idem=key, expected=(200, 201),
                    label="replay BOM v" + str(version))
    if replayed.get("id") != created.get("id"):
        raise SmokeFailure("BOM replay v" + str(version) + ": id changed for the same idempotency key")
    live = call("GET", "/api/mes/boms/" + str(created["id"]), token=token,
                label="read BOM v" + str(version))
    if live.get("bomVersion") != version or live.get("status") != "DRAFT":
        raise SmokeFailure("BOM v" + str(version) + ": new BOM is not a DRAFT")
    BOM_CREATES += 1
    return live


def update_bom(bom, lines, remark, token):
    body = {"productItemId": bom["productItemId"], "bomVersion": bom["bomVersion"],
            "remark": remark, "version": bom["version"], "lines": lines}
    key = "SMOKE-BOM-UPDATE-" + str(bom["id"]) + "-" + str(bom["version"])
    updated = call("PUT", "/api/mes/boms/" + str(bom["id"]), body, token=token, idem=key,
                   label="update BOM " + str(bom["id"]))
    if updated.get("version") != bom["version"] + 1:
        raise SmokeFailure("BOM " + str(bom["id"]) + ": version did not increment")
    live = call("GET", "/api/mes/boms/" + str(updated["id"]), token=token,
                label="read updated BOM " + str(updated["id"]))
    return live


def activate_bom(bom, token):
    body = {"version": bom["version"]}
    key = "SMOKE-BOM-ACTIVATE-" + str(bom["id"]) + "-" + str(bom["version"])
    return call("POST", "/api/mes/boms/" + str(bom["id"]) + "/activate", body, token=token,
                idem=key, label="activate BOM " + str(bom["id"]))


def obsolete_bom(bom, token):
    body = {"version": bom["version"]}
    key = "SMOKE-BOM-OBSOLETE-" + str(bom["id"]) + "-" + str(bom["version"])
    return call("POST", "/api/mes/boms/" + str(bom["id"]) + "/obsolete", body, token=token,
                idem=key, label="obsolete BOM " + str(bom["id"]))


def expect_bom_state_error(action, bom, expected_status, expected_code, tag, token):
    body = {"version": bom["version"]}
    key = "SMOKE-BOM-" + tag + "-" + str(bom["id"]) + "-" + str(bom["version"])
    return expect_error("POST", "/api/mes/boms/" + str(bom["id"]) + "/" + action,
                        expected_status, expected_code, body=body, token=token, idem=key,
                        label=action + " BOM " + str(bom["id"]) + " (" + tag + ")")


def find_user(username, token):
    query = urllib.parse.urlencode({"page": 1, "size": 100, "keyword": username, "sort": "username,asc"})
    data = call("GET", "/api/system/users?" + query, token=token, label="find user " + username)
    content = data.get("content") if isinstance(data, dict) else None
    exact = [item for item in content or [] if item.get("username") == username]
    if len(exact) > 1:
        raise SmokeFailure("duplicate user " + username)
    return exact[0] if exact else None


def find_role(code, token):
    roles = call("GET", "/api/system/roles", token=token, label="list roles")
    exact = [item for item in roles or [] if item.get("code") == code]
    if len(exact) > 1:
        raise SmokeFailure("duplicate role " + code)
    return exact[0] if exact else None


def safe_disable_user(admin_token, username):
    try:
        current = find_user(username, admin_token)
        if current is not None and current.get("status") != "DISABLED":
            call("PUT", "/api/system/users/" + str(current["id"]),
                 {"version": current["version"], "displayName": current.get("displayName") or "P2 冒烟用户",
                  "password": None, "status": "DISABLED", "roleIds": current.get("roleIds") or []},
                 token=admin_token, label="finally disable " + username)
    except Exception:
        pass


def safe_disable_role(admin_token, code):
    try:
        current = find_role(code, admin_token)
        if current is not None and current.get("status") != "DISABLED":
            call("PUT", "/api/system/roles/" + str(current["id"]),
                 {"code": current["code"], "name": current.get("name") or "P2 冒烟角色",
                  "status": "DISABLED", "version": current["version"],
                  "permissionIds": current.get("permissionIds") or []},
                 token=admin_token, label="finally disable role " + code)
    except Exception:
        pass


def b64url(value):
    return base64.urlsafe_b64encode(value).rstrip(b"=").decode("ascii")


def make_expired_token(admin_id):
    if not os.path.isfile(PRIVATE_KEY):
        raise SmokeFailure("local JWT private key is not available")
    now = int(time.time())
    header = {"alg": "RS256", "typ": "JWT", "kid": "moto-erp-local"}
    payload = {"iss": "moto-erp", "aud": ["moto-erp"], "sub": str(admin_id), "username": "admin",
               "authorities": [], "jti": str(uuid.uuid4()), "iat": now - 7200, "exp": now - 3600}
    signing_input = b64url(json.dumps(header, separators=(",", ":")).encode("utf-8")) + "." + \
        b64url(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    try:
        result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", PRIVATE_KEY],
                                input=signing_input.encode("ascii"), stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, check=True)
    except (OSError, subprocess.CalledProcessError):
        raise SmokeFailure("could not sign the expired token fixture") from None
    return signing_input + "." + b64url(result.stdout)


def decode_claims(token):
    try:
        parts = token.split(".")
        payload = parts[1]
        payload += "=" * (-len(payload) % 4)
        claims = json.loads(base64.urlsafe_b64decode(payload.encode("ascii")))
    except (IndexError, ValueError, json.JSONDecodeError):
        raise SmokeFailure("could not decode the access token claims") from None
    jti = claims.get("jti")
    expires = claims.get("exp")
    if not isinstance(jti, str) or not isinstance(expires, int):
        raise SmokeFailure("access token is missing jti or exp")
    remaining_ms = int(expires * 1000 - time.time() * 1000)
    if remaining_ms <= 0:
        raise SmokeFailure("fresh access token is already expired")
    return jti, remaining_ms


def write_logout_state(jti, remaining_ms):
    descriptor = os.open(LOGOUT_STATE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
        handle.write("jti=" + jti + "\nremaining_ms=" + str(remaining_ms) + "\n")
    os.chmod(LOGOUT_STATE, 0o600)


def write_summary(text):
    descriptor = os.open(SUMMARY, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
        handle.write(text + "\n")
    os.chmod(SUMMARY, 0o600)


def concurrent_activate_bom(bom, token, key, barrier=None):
    if barrier is not None:
        barrier.wait(timeout=10)
    path = "/api/mes/boms/" + str(bom["id"]) + "/activate"
    label = "concurrent activate BOM " + str(bom["id"])
    status, payload, trace_id, label = raw_request(
        "POST", path, {"version": bom["version"]}, token=token, idem=key, label=label)
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON object")
    validate_trace(payload, label, trace_id)
    if status == 200:
        if payload.get("code") != "OK":
            raise SmokeFailure(label + ": code=" + repr(payload.get("code")))
        data = payload.get("data")
        if not isinstance(data, dict) or data.get("status") != "ACTIVE":
            raise SmokeFailure(label + ": 200 response is not ACTIVE")
        if data.get("id") != bom["id"]:
            raise SmokeFailure(label + ": 200 response id does not match the requested BOM")
        return bom["id"], status, data
    if status == 409:
        if payload.get("code") != "MES_BOM_ACTIVE_EXISTS":
            raise SmokeFailure(label + ": 409 code=" + repr(payload.get("code")))
        if payload.get("data") is not None:
            raise SmokeFailure(label + ": 409 response unexpectedly contains data")
        return bom["id"], status, None
    raise SmokeFailure(label + ": HTTP " + str(status) + " code=" + repr(payload.get("code")))


def concurrent_create_item(body, token, key, barrier=None):
    if barrier is not None:
        barrier.wait(timeout=10)
    label = "concurrent idempotent item create"
    status, payload, trace_id, label = raw_request(
        "POST", "/api/inventory/items", body, token=token, idem=key, label=label)
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON object")
    validate_trace(payload, label, trace_id)
    if status in (200, 201):
        if payload.get("code") != "OK":
            raise SmokeFailure(label + ": code=" + repr(payload.get("code")))
        data = payload.get("data")
        if not isinstance(data, dict) or not isinstance(data.get("id"), int):
            raise SmokeFailure(label + ": success response has no item id")
        if data.get("code") != body.get("code"):
            raise SmokeFailure(label + ": success response code does not match the request")
        return status, data["id"]
    if status == 409:
        if payload.get("code") != "IDEMPOTENCY_IN_PROGRESS":
            raise SmokeFailure(label + ": 409 code=" + repr(payload.get("code")))
        if payload.get("data") is not None:
            raise SmokeFailure(label + ": 409 response unexpectedly contains data")
        return status, None
    raise SmokeFailure(label + ": HTTP " + str(status) + " code=" + repr(payload.get("code")))


def cleanup_concurrent_active(product_code, product_id, token):
    active_rows = [item for item in list_boms(product_code, token, status="ACTIVE")
                   if item.get("productItemId") == product_id]
    for bom in active_rows:
        obsolete_bom(bom, token)


def run():
    admin_login = login("admin")
    admin_token = admin_login["accessToken"]
    admin_profile = admin_login["user"]
    admin_id = admin_profile["id"]
    assert_profile("admin", admin_profile, "ADMIN",
                   {"system:user:read", "system:user:write", "system:role:read", "system:role:write"},
                   set(), {"system:directory", "system:user:menu", "system:role:menu"}, set())
    admin_me = call("GET", "/api/auth/me", token=admin_token, label="admin /me")
    for key in ("id", "username", "roles", "authorities", "menus"):
        if admin_me.get(key) != admin_profile.get(key):
            raise SmokeFailure("admin /me does not match the login profile field " + key)

    account_tokens = {"admin": admin_token}
    account_profiles = {"admin": admin_profile}
    rules = {
        "sales": ("SALES", {"crm:customer:read", "crm:customer:write"},
                  {"purchase:supplier:write", "inventory:item:write", "inventory:warehouse:write",
                   "mes:bom:write", "finance:read", "sales:shipment:write"},
                  {"crm:customer:menu"}, {"system:directory"}, True),
        "purchase": ("PURCHASE", {"purchase:supplier:read", "purchase:supplier:write"},
                     {"crm:customer:write", "inventory:item:write", "inventory:warehouse:write",
                      "mes:bom:write", "finance:read", "purchase:receipt:write"},
                     {"purchase:supplier:menu", "purchase:order:menu"}, {"system:directory"}, True),
        "warehouse": ("WAREHOUSE", {"inventory:item:write", "inventory:warehouse:write",
                                    "sales:shipment:write", "purchase:receipt:write"},
                      {"crm:customer:write", "purchase:supplier:write", "mes:bom:write", "finance:read"},
                      {"inventory:item:menu", "inventory:warehouse:menu", "sales:order:menu", "purchase:order:menu"},
                      {"system:directory", "mes:directory"}, False),
        "production": ("PRODUCTION", {"mes:bom:write", "mes:order:read", "mes:order:write"},
                       {"crm:customer:write", "purchase:supplier:write", "inventory:item:write",
                        "inventory:warehouse:write", "finance:read", "dashboard:read"},
                       {"mes:bom:menu", "mes:order:menu"},
                       {"system:directory", "crm:customer:menu", "purchase:supplier:menu",
                        "inventory:item:menu", "dashboard:menu"}, False),
        "finance": ("FINANCE", {"finance:read", "finance:write", "dashboard:read"},
                    {"crm:customer:write", "purchase:supplier:write", "inventory:item:write",
                     "inventory:warehouse:write", "mes:bom:write", "sales:shipment:write",
                     "purchase:receipt:write", "mes:order:read", "mes:order:write"},
                    {"workspace:menu", "finance:directory", "finance:menu", "dashboard:menu"},
                    {"system:directory", "crm:customer:menu", "purchase:supplier:menu",
                     "inventory:item:menu", "mes:bom:menu", "mes:order:menu"}, False),
    }
    for name, rule in rules.items():
        role, required_auth, forbidden_auth, required_menus, forbidden_menus, forbid_system = rule
        data = login(name)
        account_tokens[name] = data["accessToken"]
        account_profiles[name] = data["user"]
        assert_profile(name, data["user"], role, required_auth, forbidden_auth,
                       required_menus, forbidden_menus, forbid_system=forbid_system)
        me = call("GET", "/api/auth/me", token=data["accessToken"], label=name + " /me")
        for key in ("id", "username", "roles", "authorities", "menus"):
            if me.get(key) != data["user"].get(key):
                raise SmokeFailure(name + " /me does not match the login profile field " + key)
    if node_codes(account_profiles["finance"]["menus"]) != {"workspace:menu", "finance:directory",
                                                             "finance:menu", "dashboard:menu"}:
        raise SmokeFailure("finance should see workspace, finance and dashboard menus")

    wrong_password = secrets.token_urlsafe(24)
    wrong = expect_error("POST", "/api/auth/login", 401, "AUTH_INVALID_CREDENTIALS",
                         body={"username": "admin", "password": wrong_password},
                         label="login with wrong password")
    unknown = expect_error("POST", "/api/auth/login", 401, "AUTH_INVALID_CREDENTIALS",
                           body={"username": "p2_smoke_missing_user", "password": wrong_password},
                           label="login with unknown user")
    if wrong.get("message") != unknown.get("message"):
        raise SmokeFailure("wrong-password and unknown-user errors are not indistinguishable")

    expired_token = make_expired_token(admin_id)
    expect_error("GET", "/api/auth/me", 401, "AUTH_TOKEN_EXPIRED", token=expired_token,
                 label="expired token")

    users = call("GET", "/api/system/users?page=1&size=100&sort=username,asc", token=admin_token,
                 label="admin list users")
    if not any(item.get("username") == "admin" for item in users.get("content") or []):
        raise SmokeFailure("admin users query did not return the admin account")
    roles = call("GET", "/api/system/roles", token=admin_token, label="admin list roles")
    role_by_code = {item.get("code"): item for item in roles or []}
    for code in DEMO_ROLES:
        if code not in role_by_code or role_by_code[code].get("status") != "ACTIVE":
            raise SmokeFailure("demo role " + code + " is missing or not active")
    roles_before = {code: set(role_by_code[code].get("permissionIds") or []) for code in DEMO_ROLES}
    permission_tree = call("GET", "/api/system/permissions/tree", token=admin_token,
                           label="admin permission tree")
    permission_codes = node_codes(permission_tree)
    for code in ("workspace:menu", "system:directory", "system:user:menu", "system:role:menu",
                 "crm:customer:menu", "purchase:supplier:menu", "inventory:item:menu", "mes:bom:menu",
                 "mes:order:menu", "mes:order:read", "mes:order:write", "dashboard:menu", "dashboard:read"):
        if code not in permission_codes:
            raise SmokeFailure("permission tree is missing " + code)
    permission_node = find_node(permission_tree, "crm:customer:read")
    if permission_node is None:
        raise SmokeFailure("permission tree is missing a real action permission id")
    permission_id = permission_node["id"]
    sales_role_id = role_by_code["SALES"]["id"]

    expect_error("GET", "/api/system/users?page=1&size=20", 403, "AUTH_FORBIDDEN",
                 token=account_tokens["sales"], label="sales must not list users")
    expect_error("GET", "/api/crm/customers?page=1&size=20", 403, "AUTH_FORBIDDEN",
                 token=account_tokens["purchase"], label="purchase must not list customers")
    expect_error("GET", "/api/inventory/items?page=1&size=20", 403, "AUTH_FORBIDDEN",
                 token=account_tokens["finance"], label="finance must not list items")
    forbidden_checks = 4

    specs = [
        {"name": "customer", "path": "/api/crm/customers", "code": "SMOKE-CUST-001",
         "key": "SMOKE-CUST-001-CREATE",
         "body": {"code": "SMOKE-CUST-001", "name": "SMOKE 客户", "phone": "021-55551001",
                  "email": "smoke.customer@example.invalid", "address": "冒烟测试地址 1 号", "status": "ACTIVE"}},
        {"name": "supplier", "path": "/api/purchase/suppliers", "code": "SMOKE-SUP-001",
         "key": "SMOKE-SUP-001-CREATE",
         "body": {"code": "SMOKE-SUP-001", "name": "SMOKE 供应商", "contactName": "SMOKE 联系人",
                  "phone": "021-55551002", "email": "smoke.supplier@example.invalid",
                  "address": "冒烟测试地址 2 号", "status": "ACTIVE"}},
        {"name": "warehouse", "path": "/api/inventory/warehouses", "code": "SMOKE-WH-001",
         "key": "SMOKE-WH-001-CREATE",
         "body": {"code": "SMOKE-WH-001", "name": "SMOKE 仓库", "location": "冒烟测试库区", "status": "ACTIVE"}},
        {"name": "raw", "path": "/api/inventory/items", "code": "SMOKE-RM-001",
         "key": "SMOKE-RM-001-CREATE",
         "body": {"code": "SMOKE-RM-001", "name": "SMOKE 原材料", "itemType": "RAW_MATERIAL",
                  "unit": "PCS", "status": "ACTIVE"}},
        {"name": "fg", "path": "/api/inventory/items", "code": "SMOKE-FG-001",
         "key": "SMOKE-FG-001-CREATE",
         "body": {"code": "SMOKE-FG-001", "name": "SMOKE 产成品", "itemType": "FINISHED_GOOD",
                  "unit": "PCS", "status": "ACTIVE"}},
        {"name": "fg2", "path": "/api/inventory/items", "code": "SMOKE-FG-002",
         "key": "SMOKE-FG-002-CREATE",
         "body": {"code": "SMOKE-FG-002", "name": "SMOKE 产成品二", "itemType": "FINISHED_GOOD",
                  "unit": "PCS", "status": "ACTIVE"}},
    ]
    resources = {}
    for spec in specs:
        live = ensure_master(spec, admin_token)
        if spec["name"] == "customer" and live.get("ownerId") != admin_id:
            raise SmokeFailure("customer ownerId does not match the authenticated admin id")
        resources[spec["name"]] = live

    expect_error("POST", "/api/crm/customers", 409, "IDEMPOTENCY_CONFLICT",
                 body=dict(specs[0]["body"], name="SMOKE 客户冲突"), token=admin_token,
                 idem=specs[0]["key"], label="customer same key different request")
    expect_error("POST", "/api/crm/customers", 400, "COMMON_VALIDATION_FAILED",
                 body=dict(specs[0]["body"], code="SMOKE-CUST-NOKEY"), token=admin_token,
                 label="customer create without idempotency key")
    expect_error("POST", "/api/crm/customers", 400, "COMMON_VALIDATION_FAILED",
                 body=dict(specs[0]["body"], code="SMOKE-CUST-BADKEY"), token=admin_token,
                 idem="short", label="customer create with invalid idempotency key")
    expect_error("GET", "/api/crm/customers?page=1&size=20&sort=bogus,desc", 400,
                 "COMMON_VALIDATION_FAILED", token=admin_token, label="customer invalid sort")
    expect_error("GET", "/api/crm/customers?page=0&size=20&sort=code,asc", 400,
                 "COMMON_VALIDATION_FAILED", token=admin_token, label="customer invalid page")
    expect_error("GET", "/api/crm/customers/999999999", 404, "COMMON_RESOURCE_NOT_FOUND",
                 token=admin_token, label="missing customer")

    page = call("GET", "/api/crm/customers?page=1&size=2&sort=code,asc", token=admin_token,
                label="customer pagination")
    if page.get("page") != 1 or page.get("size") != 2 or len(page.get("content") or []) > 2:
        raise SmokeFailure("customer pagination metadata is invalid")
    codes = [item.get("code") for item in page.get("content") or []]
    if codes != sorted(codes):
        raise SmokeFailure("customer sort=code,asc is not ordered")

    for spec in specs[:5]:
        live = resources[spec["name"]]
        resources[spec["name"]] = update_master(spec["path"], admin_token, live, spec["body"], "（冒烟更新）")
    if resources["customer"].get("ownerId") != admin_id:
        raise SmokeFailure("customer ownerId changed after update")
    resources["customer"] = assert_exactly_one("/api/crm/customers", admin_token, "SMOKE-CUST-001")

    production_item_body = {
        "code": resources["raw"]["code"], "name": resources["raw"]["name"],
        "itemType": resources["raw"]["itemType"], "unit": resources["raw"]["unit"],
        "status": resources["raw"]["status"], "version": resources["raw"]["version"],
    }
    expect_error("PUT", "/api/inventory/items/" + str(resources["raw"]["id"]), 403, "AUTH_FORBIDDEN",
                 body=production_item_body, token=account_tokens["production"],
                 label="production must not modify items")

    for spec in specs[:5]:
        path = spec["path"] + "/" + str(resources[spec["name"]]["id"])
        check_delete(path, admin_token, "delete " + spec["code"])
        call("GET", spec["path"] + "/" + str(resources[spec["name"]]["id"]), token=admin_token,
             label="read after delete " + spec["code"])

    raw_id = resources["raw"]["id"]
    fg_id = resources["fg"]["id"]
    fg2_id = resources["fg2"]["id"]
    fg_code = resources["fg"]["code"]
    lines = [{"componentItemId": raw_id, "quantity": 2}]
    changed_lines = [{"componentItemId": raw_id, "quantity": 3}]

    bom_rows = [item for item in list_boms(fg_code, admin_token) if item.get("productItemId") == fg_id]
    versions = [item["bomVersion"] for item in bom_rows if isinstance(item.get("bomVersion"), int)]
    next_version = (max(versions) if versions else 0) + 1
    active_rows = [item for item in list_boms(fg_code, admin_token, status="ACTIVE")
                   if item.get("productItemId") == fg_id]

    draft = create_bom(fg_id, next_version, lines, "SMOKE BOM 生命周期", admin_token)
    draft = update_bom(draft, changed_lines, "SMOKE BOM 生命周期（更新行）", admin_token)
    if active_rows:
        expect_bom_state_error("activate", draft, 409, "MES_BOM_ACTIVE_EXISTS", "ACTIVE-CONFLICT", admin_token)
        for active in active_rows:
            obsolete_bom(active, admin_token)
    draft = activate_bom(draft, admin_token)
    if draft.get("status") != "ACTIVE":
        raise SmokeFailure("BOM activation did not return ACTIVE")
    active_bom = draft
    active_put_body = {"productItemId": fg_id, "bomVersion": active_bom["bomVersion"],
                       "remark": "SMOKE BOM active update", "version": active_bom["version"],
                       "lines": changed_lines}
    expect_error("PUT", "/api/mes/boms/" + str(active_bom["id"]), 409, "MES_BOM_NOT_DRAFT",
                 body=active_put_body, token=admin_token,
                 idem="SMOKE-BOM-ACTIVE-UPDATE-" + str(active_bom["id"]), label="update ACTIVE BOM")

    conflict_version = next_version + 1
    conflict = create_bom(fg_id, conflict_version, lines, "SMOKE BOM 冲突版本", admin_token)
    expect_bom_state_error("activate", conflict, 409, "MES_BOM_ACTIVE_EXISTS", "ACTIVE-CONFLICT-2", admin_token)
    obsolete_bom(active_bom, admin_token)
    conflict = activate_bom(conflict, admin_token)
    if conflict.get("status") != "ACTIVE":
        raise SmokeFailure("BOM recovery activation did not return ACTIVE")
    conflict = obsolete_bom(conflict, admin_token)
    if conflict.get("status") != "OBSOLETE":
        raise SmokeFailure("BOM obsolete did not return OBSOLETE")
    expect_bom_state_error("obsolete", conflict, 409, "MES_BOM_NOT_ACTIVE", "ILLEGAL-OBSOLETE", admin_token)
    expect_bom_state_error("activate", conflict, 409, "MES_BOM_NOT_DRAFT", "ILLEGAL-ACTIVATE", admin_token)

    empty_version = conflict_version + 1
    empty_bom = create_bom(fg_id, empty_version, [], "SMOKE BOM 空行", admin_token)
    expect_bom_state_error("activate", empty_bom, 409, "MES_BOM_EMPTY", "EMPTY", admin_token)
    expect_bom_state_error("obsolete", empty_bom, 409, "MES_BOM_NOT_ACTIVE", "EMPTY-OBSOLETE", admin_token)

    invalid_version = 9000
    invalid_cases = [
        ("duplicate component", {"productItemId": fg_id, "bomVersion": invalid_version,
                                 "lines": [{"componentItemId": raw_id, "quantity": 1},
                                           {"componentItemId": raw_id, "quantity": 2}]}, "DUP-COMPONENT"),
        ("wrong product type", {"productItemId": raw_id, "bomVersion": invalid_version,
                                "lines": [{"componentItemId": raw_id, "quantity": 1}]}, "WRONG-PRODUCT"),
        ("wrong component type", {"productItemId": fg_id, "bomVersion": invalid_version,
                                  "lines": [{"componentItemId": fg2_id, "quantity": 1}]}, "WRONG-COMPONENT"),
        ("self component", {"productItemId": fg_id, "bomVersion": invalid_version,
                            "lines": [{"componentItemId": fg_id, "quantity": 1}]}, "SELF-COMPONENT"),
        ("non-positive quantity", {"productItemId": fg_id, "bomVersion": invalid_version,
                                   "lines": [{"componentItemId": raw_id, "quantity": 0}]}, "ZERO-QUANTITY"),
        ("missing product", {"productItemId": 999999999, "bomVersion": invalid_version,
                             "lines": [{"componentItemId": raw_id, "quantity": 1}]}, "MISSING-PRODUCT"),
        ("missing component", {"productItemId": fg_id, "bomVersion": invalid_version,
                               "lines": [{"componentItemId": 999999999, "quantity": 1}]}, "MISSING-COMPONENT"),
        ("invalid bom version", {"productItemId": fg_id, "bomVersion": 0,
                                 "lines": [{"componentItemId": raw_id, "quantity": 1}]}, "VERSION-ZERO"),
    ]
    for description, body, tag in invalid_cases:
        expect_error("POST", "/api/mes/boms", 400, "COMMON_VALIDATION_FAILED", body=body,
                     token=admin_token, idem="SMOKE-BOM-INVALID-" + tag,
                     label="invalid BOM " + description)

    remaining_active = [item for item in list_boms(fg_code, admin_token, status="ACTIVE")
                        if item.get("productItemId") == fg_id]
    if remaining_active:
        raise SmokeFailure("SMOKE product still has an ACTIVE BOM after the lifecycle checks")

    concurrent_fg_code = "SMOKE-CONCURRENT-FG-001"
    concurrent_fg = ensure_master({
        "name": "concurrent_fg",
        "path": "/api/inventory/items",
        "code": concurrent_fg_code,
        "key": "SMOKE-CONCURRENT-FG-001-CREATE",
        "body": {"code": concurrent_fg_code, "name": "SMOKE 并发产成品",
                 "itemType": "FINISHED_GOOD", "unit": "PCS", "status": "ACTIVE"},
    }, admin_token)
    if concurrent_fg.get("status") != "ACTIVE" or concurrent_fg.get("itemType") != "FINISHED_GOOD":
        raise SmokeFailure("concurrent BOM product is not an ACTIVE FINISHED_GOOD")
    concurrent_fg_id = concurrent_fg["id"]
    concurrent_lines = [{"componentItemId": resources["raw"]["id"], "quantity": 2}]
    try:
        cleanup_concurrent_active(concurrent_fg_code, concurrent_fg_id, admin_token)
        existing_boms = [item for item in list_boms(concurrent_fg_code, admin_token)
                         if item.get("productItemId") == concurrent_fg_id]
        max_version = max([item["bomVersion"] for item in existing_boms
                           if isinstance(item.get("bomVersion"), int)], default=0)
        for round_index in range(1, CONCURRENT_BOM_PAIRS + 1):
            version_a = max_version + 1
            version_b = max_version + 2
            bom_a = create_bom(concurrent_fg_id, version_a, concurrent_lines,
                               "SMOKE concurrent BOM A " + str(round_index), admin_token)
            bom_b = create_bom(concurrent_fg_id, version_b, concurrent_lines,
                               "SMOKE concurrent BOM B " + str(round_index), admin_token)
            key_a = "SMOKE-CONCURRENT-ACTIVATE-" + str(bom_a["id"]) + "-" + str(bom_a["version"]) + "-A"
            key_b = "SMOKE-CONCURRENT-ACTIVATE-" + str(bom_b["id"]) + "-" + str(bom_b["version"]) + "-B"
            barrier = threading.Barrier(2)
            with ThreadPoolExecutor(max_workers=2) as pool:
                futures = [
                    pool.submit(concurrent_activate_bom, bom_a, admin_token, key_a, barrier),
                    pool.submit(concurrent_activate_bom, bom_b, admin_token, key_b, barrier),
                ]
                outcomes = [future.result() for future in futures]
            successes = [outcome for outcome in outcomes if outcome[1] == 200]
            conflicts = [outcome for outcome in outcomes if outcome[1] == 409]
            if len(successes) != 1 or len(conflicts) != 1:
                raise SmokeFailure("concurrent BOM round " + str(round_index) +
                                   ": expected exactly one 200 and one 409")
            winner_id = successes[0][0]
            active_rows = [item for item in list_boms(concurrent_fg_code, admin_token, status="ACTIVE")
                           if item.get("productItemId") == concurrent_fg_id]
            if len(active_rows) != 1 or active_rows[0].get("id") != winner_id:
                raise SmokeFailure("concurrent BOM round " + str(round_index) +
                                   ": ACTIVE BOM count is not exactly one")
            winner = call("GET", "/api/mes/boms/" + str(winner_id), token=admin_token,
                          label="read concurrent BOM winner")
            obsolete_bom(winner, admin_token)
            max_version = version_b
    finally:
        try:
            cleanup_concurrent_active(concurrent_fg_code, concurrent_fg_id, admin_token)
        except Exception:
            pass
    cleanup_concurrent_active(concurrent_fg_code, concurrent_fg_id, admin_token)
    active_after = [item for item in list_boms(concurrent_fg_code, admin_token, status="ACTIVE")
                    if item.get("productItemId") == concurrent_fg_id]
    if active_after:
        raise SmokeFailure("concurrent BOM product still has an ACTIVE BOM")

    idem_code = "SMOKE-IDEM-CONCURRENT-001"
    idem_body = {"code": idem_code, "name": "SMOKE 并发幂等产品", "itemType": "FINISHED_GOOD",
                 "unit": "PCS", "status": "ACTIVE"}
    idem_key = "SMOKE-IDEM-CONCURRENT-001-CREATE"
    barrier = threading.Barrier(8)
    with ThreadPoolExecutor(max_workers=8) as pool:
        futures = [pool.submit(concurrent_create_item, idem_body, admin_token, idem_key, barrier)
                   for _ in range(8)]
        idem_outcomes = [future.result() for future in futures]
    success_ids = {outcome[1] for outcome in idem_outcomes if outcome[1] is not None}
    in_progress = sum(1 for outcome in idem_outcomes if outcome[0] == 409)
    if len(success_ids) > 1:
        raise SmokeFailure("concurrent idempotent create returned multiple ids")
    for _ in range(in_progress):
        retried = call("POST", "/api/inventory/items", idem_body, token=admin_token,
                       idem=idem_key, expected=(200,), label="retry concurrent idempotent create")
        retry_id = retried.get("id") if isinstance(retried, dict) else None
        if not isinstance(retry_id, int):
            raise SmokeFailure("concurrent idempotent create retry returned no id")
        success_ids.add(retry_id)
    if len(success_ids) != 1:
        raise SmokeFailure("concurrent idempotent create did not resolve to one id")
    idem_winner_id = next(iter(success_ids))
    idem_record = assert_exactly_one("/api/inventory/items", admin_token, idem_code)
    if idem_record.get("id") != idem_winner_id:
        raise SmokeFailure("concurrent idempotent create stored id does not match the responses")

    smoke_user = "p2_smoke_user"
    smoke_password = secrets.token_urlsafe(24)
    user = None
    role = None
    try:
        existing_user = find_user(smoke_user, admin_token)
        if existing_user:
            user = call("PUT", "/api/system/users/" + str(existing_user["id"]),
                        {"version": existing_user["version"], "displayName": "P2 冒烟用户",
                         "password": smoke_password, "status": "ACTIVE", "roleIds": [sales_role_id]},
                        token=admin_token, label="update smoke user")
        else:
            user = call("POST", "/api/system/users",
                        {"username": smoke_user, "displayName": "P2 冒烟用户",
                         "password": smoke_password, "status": "ACTIVE", "roleIds": [sales_role_id]},
                        token=admin_token, expected=(200, 201), label="create smoke user")
        if user.get("status") != "ACTIVE" or "SALES" not in (user.get("roles") or []):
            raise SmokeFailure("smoke user was not activated with the SALES role")
        smoke_login = login(smoke_user, smoke_password)
        assert_profile("p2_smoke_user", smoke_login["user"], "SALES", {"crm:customer:read", "crm:customer:write"},
                       {"purchase:supplier:write", "inventory:item:write", "inventory:warehouse:write",
                        "mes:bom:write", "finance:read"}, {"crm:customer:menu"}, {"system:directory"},
                       forbid_system=True)
        smoke_token = smoke_login["accessToken"]
        call("GET", "/api/auth/me", token=smoke_token, label="smoke user /me")
        disabled = call("PUT", "/api/system/users/" + str(user["id"]),
                        {"version": user["version"], "displayName": "P2 冒烟用户",
                         "password": None, "status": "DISABLED", "roleIds": [sales_role_id]},
                        token=admin_token, label="disable smoke user")
        if disabled.get("status") != "DISABLED":
            raise SmokeFailure("smoke user was not disabled")
        expect_error("POST", "/api/auth/login", 401, "AUTH_INVALID_CREDENTIALS",
                     body={"username": smoke_user, "password": smoke_password},
                     label="disabled smoke user login")
        expect_error("GET", "/api/auth/me", 401, "AUTH_ACCOUNT_DISABLED", token=smoke_token,
                     label="disabled smoke user old token")
        if (find_user(smoke_user, admin_token) or {}).get("status") != "DISABLED":
            raise SmokeFailure("smoke user is not left DISABLED")
    finally:
        safe_disable_user(admin_token, smoke_user)

    role_code = "P2_SMOKE_ROLE"
    try:
        existing_role = find_role(role_code, admin_token)
        role_body = {"code": role_code, "name": "P2 冒烟角色", "permissionIds": [permission_id]}
        if existing_role:
            role = call("PUT", "/api/system/roles/" + str(existing_role["id"]),
                        dict(role_body, version=existing_role["version"], status="ACTIVE"),
                        token=admin_token, label="update smoke role")
        else:
            role = call("POST", "/api/system/roles", dict(role_body, status="ACTIVE"),
                        token=admin_token, expected=(200, 201), label="create smoke role")
        if role.get("status") != "ACTIVE" or permission_id not in (role.get("permissionIds") or []):
            raise SmokeFailure("smoke role was not activated with the real permission id")
        assigned = call("PUT", "/api/system/roles/" + str(role["id"]) + "/permissions",
                        {"ids": [permission_id]}, token=admin_token, label="assign smoke role permission")
        if permission_id not in (assigned.get("permissionIds") or []):
            raise SmokeFailure("role permission assignment did not persist")
        disabled_role = call("PUT", "/api/system/roles/" + str(role["id"]),
                             {"code": role_code, "name": "P2 冒烟角色", "status": "DISABLED",
                              "version": assigned["version"], "permissionIds": [permission_id]},
                             token=admin_token, label="disable smoke role")
        if disabled_role.get("status") != "DISABLED":
            raise SmokeFailure("smoke role was not disabled")
        if (find_role(role_code, admin_token) or {}).get("status") != "DISABLED":
            raise SmokeFailure("smoke role is not left DISABLED")
    finally:
        safe_disable_role(admin_token, role_code)

    roles_after_list = call("GET", "/api/system/roles", token=admin_token, label="re-read demo roles")
    roles_after = {item.get("code"): item for item in roles_after_list or []}
    for code in DEMO_ROLES:
        if code not in roles_after or roles_after[code].get("status") != "ACTIVE":
            raise SmokeFailure("demo role " + code + " was affected by the smoke role lifecycle")
        if set(roles_after[code].get("permissionIds") or []) != roles_before[code]:
            raise SmokeFailure("demo role " + code + " permissions changed")

    sales_login = login("sales", label="fresh sales login for logout")
    sales_token = sales_login["accessToken"]
    jti, remaining_ms = decode_claims(sales_token)
    call("POST", "/api/auth/logout", token=sales_token, label="logout sales token")
    expect_error("GET", "/api/auth/me", 401, "AUTH_TOKEN_REVOKED", token=sales_token,
                 label="revoked sales token /me")
    write_logout_state(jti, remaining_ms)

    summary = ("accounts=6 masterdata=" + str(len(specs)) + " bom_creates=" + str(BOM_CREATES) +
               " forbidden=" + str(forbidden_checks) + " logout=1 requests=" + str(REQUESTS) +
               " concurrent_bom_pairs=" + str(CONCURRENT_BOM_PAIRS) +
               " concurrent_idempotency=ok")
    write_summary(summary)
    print("[smoke-p2] " + summary)


def main():
    try:
        run()
    except SmokeFailure as error:
        print("[smoke-p2] ERROR: " + str(error), file=sys.stderr)
        raise SystemExit(1)
    except Exception as error:
        print("[smoke-p2] ERROR: unexpected " + type(error).__name__, file=sys.stderr)
        raise SystemExit(1)


main()
PY_P2

[ -s "$SMOKE_LOGOUT_STATE" ] || fail "logout state was not written"
logout_jti="$(sed -n 's/^jti=//p' "$SMOKE_LOGOUT_STATE" | head -n 1)"
logout_remaining_ms="$(sed -n 's/^remaining_ms=//p' "$SMOKE_LOGOUT_STATE" | head -n 1)"
[ -n "$logout_jti" ] && [ -n "$logout_remaining_ms" ] || fail "logout state is incomplete"
if ! logout_pttl="$(compose exec -T redis sh -c \
    'REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli --no-auth-warning --raw PTTL "erp:auth:revoked:$1"' \
    sh "$logout_jti" 2>/dev/null | tr -d '\r' | tail -n 1)"; then
    fail "could not read the revoked token PTTL from Redis"
fi
case "$logout_pttl" in
    ''|*[!0-9-]*) fail "revoked token PTTL is not numeric" ;;
esac
[ "$logout_pttl" -gt 0 ] || fail "revoked token has no positive Redis PTTL"
[ "$logout_pttl" -le "$logout_remaining_ms" ] \
    || fail "revoked token PTTL $logout_pttl ms exceeds the original remaining lifetime $logout_remaining_ms ms"
log "  logout revocation PTTL is positive and no greater than the original remaining milliseconds"

log "checking revoked-token gateway filter for a fail-closed branch"
revoked_filter="$ROOT_DIR/erp-gateway/src/main/java/com/motoerp/gateway/filter/RevokedTokenGatewayFilter.java"
[ -f "$revoked_filter" ] || fail "RevokedTokenGatewayFilter.java is missing"
grep -Fq 'onErrorReturn(TokenState.UNAVAILABLE)' "$revoked_filter" \
    || fail "revoked-token filter does not fail closed when Redis is unavailable"
grep -Fq 'case UNAVAILABLE -> GatewayErrorWriter.write' "$revoked_filter" \
    || fail "revoked-token filter has no UNAVAILABLE response branch"
grep -Fq 'HttpStatus.SERVICE_UNAVAILABLE' "$revoked_filter" \
    || fail "revoked-token filter does not return 503 when Redis is unavailable"
log "  revoked-token filter returns 503 instead of allowing the request when Redis fails"

log "checking real P3 CRM, sales orders, inventory reservations and AC-03 rollback"
python3 - <<'PY_P3' || fail "P3 API acceptance failed"
import hashlib
import json
import os
import re
import secrets
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation

BASE = os.environ["SMOKE_GATEWAY_URL"].rstrip("/")
ENV_FILE = os.environ["SMOKE_ENV_FILE"]
COMPOSE_FILE = os.environ["SMOKE_COMPOSE_FILE"]
PROJECT = os.environ["SMOKE_PROJECT"]
TMP_DIR = os.environ["SMOKE_TMP_DIR"]
SUMMARY = os.environ["SMOKE_P3_SUMMARY"]
STATE = os.environ["SMOKE_P3_STATE"]

SUFFIX = time.strftime("%Y%m%d%H%M%S", time.gmtime()) + "-" + secrets.token_hex(2)
ASSERTIONS = 0
ORDERS_CREATED = 0
CONTACTS_CREATED = 0
OPPORTUNITIES_CREATED = 0
FOLLOW_UPS_CREATED = 0
TRACE_ID = hashlib.sha256(("SMOKE-P3-TRACE:" + SUFFIX).encode("utf-8")).hexdigest()[:32]
TRACE_SPAN = hashlib.sha256(("SMOKE-P3-SPAN:" + SUFFIX).encode("utf-8")).hexdigest()[:16]
TRACE_PARENT = "00-" + TRACE_ID + "-" + TRACE_SPAN + "-01"
AC03_TRACE_ID = hashlib.sha256(("SMOKE-P3-AC03:" + SUFFIX).encode("utf-8")).hexdigest()[:32]
AC03_SPAN = hashlib.sha256(("SMOKE-P3-AC03-SPAN:" + SUFFIX).encode("utf-8")).hexdigest()[:16]
AC03_TRACE_PARENT = "00-" + AC03_TRACE_ID + "-" + AC03_SPAN + "-01"
SWITCH_ENABLED = False
ADMIN_TOKEN = None


class SmokeFailure(RuntimeError):
    pass


def load_env():
    values = {}
    with open(ENV_FILE, encoding="utf-8") as handle:
        for raw_line in handle:
            line = raw_line.rstrip("\r\n")
            if not line or line.lstrip().startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key.strip()] = value
    return values


ENV = load_env()


def demo_password(name):
    key = "ERP_DEMO_" + name.upper() + "_PASSWORD"
    value = os.environ.get(key) or ENV.get(key)
    if not value or len(value) < 8 or value.startswith("replace-with"):
        raise SmokeFailure("missing or invalid local demo password for " + name)
    return value


def check(condition, message):
    global ASSERTIONS
    ASSERTIONS += 1
    if not condition:
        raise SmokeFailure(message)


def check_equal(actual, expected, label):
    check(actual == expected, label + ": expected " + repr(expected) + ", got " + repr(actual))


def check_number(actual, expected, label):
    try:
        value = Decimal(str(actual))
        wanted = Decimal(str(expected))
    except (InvalidOperation, ValueError):
        raise SmokeFailure(label + ": amount is not numeric") from None
    check(value == wanted, label + ": expected " + str(wanted) + ", got " + str(value))


def safe_summary(payload):
    if not isinstance(payload, dict):
        return ""
    parts = []
    if payload.get("code") is not None:
        parts.append("code=" + str(payload.get("code")))
    message = payload.get("message")
    if isinstance(message, str) and message:
        parts.append("message=" + message[:200].replace("\n", " "))
    if payload.get("traceId") is not None:
        parts.append("traceId=" + str(payload.get("traceId")))
    return (" " + " ".join(parts)) if parts else ""


def validate_trace(payload, label, expected_trace):
    trace = payload.get("traceId")
    if not isinstance(trace, str) or len(trace) != 32 or any(ch not in "0123456789abcdef" for ch in trace):
        raise SmokeFailure(label + ": traceId is missing or invalid")
    if trace == "0" * 32:
        raise SmokeFailure(label + ": traceId is the invalid all-zero value")
    if trace != expected_trace:
        raise SmokeFailure(label + ": traceId does not match the request trace context")
    return trace


OPENER_LOCAL = threading.local()


def opener():
    current = getattr(OPENER_LOCAL, "opener", None)
    if current is None:
        current = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        OPENER_LOCAL.opener = current
    return current


def raw_request(method, path, body=None, token=None, idem=None, label=None, traceparent=None):
    label = label or (method + " " + path)
    if traceparent is None:
        trace_id = secrets.token_hex(16)
        traceparent = "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"
    else:
        parts = traceparent.split("-")
        if len(parts) != 4 or len(parts[1]) != 32:
            raise SmokeFailure(label + ": invalid test traceparent")
        trace_id = parts[1]
    headers = {"Accept": "application/json", "traceparent": traceparent}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if idem is not None:
        headers["Idempotency-Key"] = idem
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    try:
        with opener().open(request, timeout=45) as response:
            status = response.status
            raw = response.read()
    except urllib.error.HTTPError as error:
        status = error.code
        raw = error.read()
    except urllib.error.URLError:
        raise SmokeFailure(label + ": gateway is unreachable") from None
    payload = None
    if raw:
        try:
            payload = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            payload = None
    return status, payload, trace_id, label


def call(method, path, body=None, token=None, idem=None, expected=(200,), label=None, traceparent=None):
    status, payload, trace_id, label = raw_request(method, path, body, token, idem, label, traceparent)
    if status not in expected:
        raise SmokeFailure(label + ": HTTP " + str(status) + safe_summary(payload))
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON object")
    validate_trace(payload, label, trace_id)
    if payload.get("code") != "OK":
        raise SmokeFailure(label + ": code=" + repr(payload.get("code")) + safe_summary(payload))
    return payload.get("data")


def expect_error(method, path, statuses, codes, body=None, token=None, idem=None, label=None):
    if isinstance(statuses, int):
        statuses = (statuses,)
    if isinstance(codes, str):
        codes = (codes,)
    status, payload, trace_id, label = raw_request(method, path, body, token, idem, label)
    if status not in statuses:
        raise SmokeFailure(label + ": HTTP " + str(status) + ", expected " + str(statuses) + safe_summary(payload))
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON error envelope")
    validate_trace(payload, label, trace_id)
    if payload.get("code") not in codes:
        raise SmokeFailure(label + ": code=" + repr(payload.get("code")) + ", expected one of " +
                           repr(codes) + safe_summary(payload))
    if payload.get("data") is not None:
        raise SmokeFailure(label + ": error response unexpectedly contains data")
    return payload


def post_idem(path, body, token, key, label):
    status, payload, trace_id, label = raw_request("POST", path, body, token=token, idem=key, label=label)
    if status not in (200, 201):
        raise SmokeFailure(label + ": HTTP " + str(status) + safe_summary(payload))
    if not isinstance(payload, dict):
        raise SmokeFailure(label + ": response is not a JSON object")
    validate_trace(payload, label, trace_id)
    if payload.get("code") != "OK":
        raise SmokeFailure(label + ": code=" + repr(payload.get("code")) + safe_summary(payload))
    return payload.get("data"), status


def login(name):
    data = call("POST", "/api/auth/login", {"username": name, "password": demo_password(name)},
                label="login " + name)
    if not isinstance(data, dict):
        raise SmokeFailure("login " + name + ": response data is missing")
    token = data.get("accessToken")
    if not isinstance(token, str) or token.count(".") != 2:
        raise SmokeFailure("login " + name + ": no usable access token was returned")
    profile = data.get("user")
    if not isinstance(profile, dict) or profile.get("username") != name:
        raise SmokeFailure("login " + name + ": profile does not match the account")
    return token, profile


def flatten_nodes(nodes):
    result = []
    stack = list(nodes or [])
    while stack:
        node = stack.pop()
        if not isinstance(node, dict):
            continue
        result.append(node)
        stack.extend(node.get("children") or [])
    return result


def node_codes(nodes):
    return {node.get("code") for node in flatten_nodes(nodes) if node.get("code")}


def page_data(path, token, params, label):
    query = urllib.parse.urlencode(params, doseq=True)
    data = call("GET", path + ("?" + query if query else ""), token=token, label=label)
    if not isinstance(data, dict) or not isinstance(data.get("content"), list):
        raise SmokeFailure(label + ": PageResult.content is missing")
    return data


def all_records(path, token, params, label, max_pages=50):
    records = []
    page = 1
    total = None
    while page <= max_pages:
        current = dict(params)
        current["page"] = page
        current["size"] = 100
        data = page_data(path, token, current, label + " page " + str(page))
        batch = data["content"]
        records.extend(batch)
        total = data.get("total")
        if not batch or (isinstance(total, int) and len(records) >= total):
            return records
        page += 1
    raise SmokeFailure(label + ": pagination exceeded " + str(max_pages) + " pages")


def find_by_code(path, token, code, label):
    params = {"page": 1, "size": 100, "keyword": code, "sort": "code,asc"}
    data = page_data(path, token, params, label)
    exact = [item for item in data["content"] if item.get("code") == code]
    if len(exact) > 1:
        raise SmokeFailure(label + ": duplicate business code " + code)
    return exact[0] if exact else None


def require_master(path, token, code, label):
    found = find_by_code(path, token, code, label)
    if found is None:
        raise SmokeFailure(label + ": " + code + " is missing; run scripts/init-demo.sh first")
    return found


def ensure_customer(code, name, token):
    existing = find_by_code("/api/crm/customers", token, code, "find customer " + code)
    if existing is not None:
        return existing
    body = {"code": code, "name": name, "phone": "021-55553001",
            "email": "smoke.p3@example.invalid", "address": "P3 冒烟地址", "status": "ACTIVE"}
    data, status = post_idem("/api/crm/customers", body, token,
                             "SMOKE-P3-CUSTOMER-" + code + "-CREATE", "create customer " + code)
    check_equal(status, 201, "create customer " + code + " status")
    return data


def ensure_disabled_item(code, token):
    existing = find_by_code("/api/inventory/items", token, code, "find disabled item " + code)
    if existing is not None:
        if existing.get("status") == "DISABLED":
            return existing
        body = {"code": existing["code"], "name": existing["name"], "itemType": existing["itemType"],
                "unit": existing["unit"], "status": "DISABLED", "version": existing["version"]}
        return call("PUT", "/api/inventory/items/" + str(existing["id"]), body, token=token,
                    label="disable item " + code)
    body = {"code": code, "name": "SMOKE P3 已停用产品", "itemType": "RAW_MATERIAL",
            "unit": "PCS", "status": "ACTIVE"}
    data, status = post_idem("/api/inventory/items", body, token,
                             "SMOKE-P3-ITEM-" + code + "-CREATE", "create disabled item " + code)
    check_equal(status, 201, "create disabled item " + code + " status")
    update = {"code": data["code"], "name": data["name"], "itemType": data["itemType"],
              "unit": data["unit"], "status": "DISABLED", "version": data["version"]}
    return call("PUT", "/api/inventory/items/" + str(data["id"]), update, token=token,
                label="disable item " + code)


def ensure_disabled_warehouse(code, token):
    existing = find_by_code("/api/inventory/warehouses", token, code, "find disabled warehouse " + code)
    if existing is not None:
        if existing.get("status") == "DISABLED":
            return existing
        body = {"code": existing["code"], "name": existing["name"], "location": existing.get("location"),
                "status": "DISABLED", "version": existing["version"]}
        return call("PUT", "/api/inventory/warehouses/" + str(existing["id"]), body, token=token,
                    label="disable warehouse " + code)
    body = {"code": code, "name": "SMOKE P3 已停用仓库", "location": "P3 停用库区", "status": "ACTIVE"}
    data, status = post_idem("/api/inventory/warehouses", body, token,
                             "SMOKE-P3-WH-" + code + "-CREATE", "create disabled warehouse " + code)
    check_equal(status, 201, "create disabled warehouse " + code + " status")
    update = {"code": data["code"], "name": data["name"], "location": data.get("location"),
              "status": "DISABLED", "version": data["version"]}
    return call("PUT", "/api/inventory/warehouses/" + str(data["id"]), update, token=token,
                label="disable warehouse " + code)


def decimal_value(value, label):
    try:
        return Decimal(str(value))
    except (InvalidOperation, ValueError):
        raise SmokeFailure(label + ": value is not numeric") from None


def stock_for(item_id, warehouse_id, token, validate=True):
    params = {"itemId": item_id, "warehouseId": warehouse_id, "page": 1, "size": 100, "sort": "id,asc"}
    data = page_data("/api/inventory/stocks", token, params, "read stock item=" + str(item_id) +
                     " warehouse=" + str(warehouse_id))
    exact = [row for row in data["content"]
             if row.get("itemId") == item_id and row.get("warehouseId") == warehouse_id]
    if len(exact) != 1:
        raise SmokeFailure("stock item=" + str(item_id) + " warehouse=" + str(warehouse_id) +
                           ": expected exactly one stock row, found " + str(len(exact)) +
                           "; ensure erp-inventory-mes started with ERP_DEMO_OPENING_STOCK_ENABLED=true "
                           "after the demo warehouse and items exist")
    row = exact[0]
    on_hand = decimal_value(row.get("onHandQty"), "stock onHand")
    reserved = decimal_value(row.get("reservedQty"), "stock reserved")
    available = decimal_value(row.get("availableQty"), "stock available")
    if validate:
        check(on_hand >= 0, "stock onHand must be non-negative for item " + str(item_id))
        check(reserved >= 0, "stock reserved must be non-negative for item " + str(item_id))
        check(on_hand - reserved >= 0, "stock available must be non-negative for item " + str(item_id))
        check_equal(available, on_hand - reserved, "stock available formula for item " + str(item_id))
    return row, on_hand, reserved


def stock_snapshot(item_id, warehouse_id, token, validate=True):
    row, on_hand, reserved = stock_for(item_id, warehouse_id, token, validate=validate)
    return {"row": row, "onHand": on_hand, "reserved": reserved, "version": row.get("version")}


def check_stock_snapshot(before, item_id, warehouse_id, token, label,
                         on_hand_delta=Decimal("0"), reserved_delta=Decimal("0"),
                         version_unchanged=False):
    after = stock_snapshot(item_id, warehouse_id, token)
    check_equal(after["onHand"], before["onHand"] + on_hand_delta,
                label + ": onHand for item " + str(item_id))
    check_equal(after["reserved"], before["reserved"] + reserved_delta,
                label + ": reserved for item " + str(item_id))
    if version_unchanged:
        check_equal(after["version"], before["version"], label + ": stock version for item " + str(item_id))
    return after


def reservations_for(request_id, token, status=None):
    params = {"requestId": request_id, "page": 1, "size": 100, "sort": "createdAt,asc"}
    if status:
        params["status"] = status
    return all_records("/api/inventory/reservations", token, params, "list reservations " + request_id)


def ledgers_for(request_id, token, movement_type=None):
    params = {"requestId": request_id, "page": 1, "size": 100, "sort": "lineNo,asc"}
    if movement_type:
        params["movementType"] = movement_type
    return all_records("/api/inventory/ledgers", token, params, "list ledgers " + request_id)


def order_line(item_id, quantity, unit_price):
    return {"itemId": item_id, "quantity": str(quantity), "unitPrice": str(unit_price)}


def order_body(customer_id, warehouse_id, lines, version=None):
    body = {"customerId": customer_id, "warehouseId": warehouse_id, "lines": lines}
    if version is not None:
        body["version"] = version
    return body


def create_order(token, body, key, label):
    global ORDERS_CREATED
    data, status = post_idem("/api/sales/orders", body, token, key, label)
    check_equal(status, 201, label + " first create status")
    if not isinstance(data, dict) or not isinstance(data.get("id"), int):
        raise SmokeFailure(label + ": no order id was returned")
    check_equal(data.get("status"), "DRAFT", label + ": new order status")
    ORDERS_CREATED += 1
    return data


def get_order(order_id, token, label="read order " + str(0)):
    return call("GET", "/api/sales/orders/" + str(order_id), token=token, label=label)


def order_action(order_id, action, token, key, body=None, traceparent=None, label=None):
    return call("POST", "/api/sales/orders/" + str(order_id) + "/" + action,
                {} if body is None else body, token=token, idem=key, label=label or (action + " order " + str(order_id)),
                traceparent=traceparent)


def order_action_error(order_id, action, token, key, statuses, codes, body=None, label=None):
    return expect_error("POST", "/api/sales/orders/" + str(order_id) + "/" + action,
                        statuses, codes, body={} if body is None else body, token=token, idem=key,
                        label=label or (action + " order " + str(order_id)))


def compose(args):
    command = ["docker", "compose", "--env-file", ENV_FILE, "-p", PROJECT, "-f", COMPOSE_FILE] + list(args)
    return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def db_query(sql):
    result = compose(["exec", "-T", "mysql", "sh", "-c",
                      'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e "$1"',
                      "sh", sql])
    if result.returncode != 0:
        raise SmokeFailure("database query failed: " + result.stderr.strip()[:300])
    return result.stdout.strip()


def db_int(sql):
    value = db_query(sql)
    if not value:
        return 0
    try:
        return int(value.splitlines()[0])
    except ValueError:
        raise SmokeFailure("database query did not return an integer") from None


def sql_text(value):
    return value.replace("'", "''")


def db_order_state(order_id):
    row = db_query("SELECT status, version FROM erp_sales.sales_order WHERE id=" + str(order_id))
    if not row:
        raise SmokeFailure("sales order " + str(order_id) + " does not exist in erp_sales")
    parts = row.split("\t")
    if len(parts) != 2:
        raise SmokeFailure("could not read the sales order state from erp_sales")
    return parts[0], int(parts[1])


def outbox_references(schema, order_id, order_no):
    return db_int("SELECT COUNT(*) FROM " + schema + ".outbox_event WHERE aggregate_id='"
                  + str(order_id) + "' OR payload LIKE '%" + sql_text(order_no) + "%'")


def undo_rows(schema, xid):
    return db_int("SELECT COUNT(*) FROM " + schema + ".undo_log WHERE xid='" + sql_text(xid) + "'")


def service_logs(service):
    result = compose(["logs", "--no-color", service])
    if result.returncode != 0:
        raise SmokeFailure("could not read logs for " + service)
    return (result.stdout or "") + (result.stderr or "")


def wait_until(predicate, label, timeout=90):
    deadline = time.time() + timeout
    while time.time() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(1)
    raise SmokeFailure(label + " did not settle within " + str(timeout) + " seconds")


def wait_for_log(service, needle, label, timeout=90):
    return wait_until(lambda: needle in service_logs(service), label, timeout)


def assert_reservation_rows(order_id, request_id, token, expected_status, expected_lines):
    rows = reservations_for(request_id, token, status=expected_status)
    check_equal(len(rows), len(expected_lines), "reservations " + request_id + " count")
    by_item = {}
    for row in rows:
        check_equal(row.get("ownerType"), "SALES_ORDER", "reservation ownerType " + request_id)
        check_equal(row.get("ownerId"), order_id, "reservation ownerId " + request_id)
        check_equal(row.get("status"), expected_status, "reservation status " + request_id)
        by_item[row.get("itemId")] = row
    for item_id, quantity in expected_lines.items():
        row = by_item.get(item_id)
        check(row is not None, "reservation " + request_id + " is missing item " + str(item_id))
        check_number(row.get("quantity"), quantity, "reservation quantity for item " + str(item_id))
    return rows


def assert_ledger_rows(request_id, token, movement_type, expected_lines):
    rows = ledgers_for(request_id, token, movement_type)
    check_equal(len(rows), len(expected_lines), movement_type + " " + request_id + " count")
    by_item = {}
    for row in rows:
        check_equal(row.get("movementType"), movement_type, "ledger movementType " + request_id)
        check_equal(row.get("bizType"), "SALES_ORDER", "ledger bizType " + request_id)
        by_item[row.get("itemId")] = row
    for item_id, (on_hand_delta, reserved_delta) in expected_lines.items():
        row = by_item.get(item_id)
        check(row is not None, movement_type + " " + request_id + " is missing item " + str(item_id))
        check_number(row.get("onHandDelta"), on_hand_delta, "ledger onHandDelta for item " + str(item_id))
        check_number(row.get("reservedDelta"), reserved_delta, "ledger reservedDelta for item " + str(item_id))
    return rows


def run():
    global CONTACTS_CREATED, FOLLOW_UPS_CREATED, OPPORTUNITIES_CREATED, SWITCH_ENABLED, ADMIN_TOKEN
    admin_token, admin_profile = login("admin")
    ADMIN_TOKEN = admin_token
    tokens = {"admin": admin_token}
    profiles = {"admin": admin_profile}
    for name in ("sales", "purchase", "warehouse", "production", "finance"):
        tokens[name], profiles[name] = login(name)
    sales_token = tokens["sales"]
    sales_user_id = profiles["sales"]["id"]
    admin_auth = set(profiles["admin"].get("authorities") or [])
    check("demo:fault:write" in admin_auth, "ADMIN profile is missing demo:fault:write")
    check("sales:order:write" in admin_auth, "ADMIN profile is missing sales:order:write")

    sales_auth = set(profiles["sales"].get("authorities") or [])
    sales_menus = node_codes(profiles["sales"].get("menus"))
    for code in ("crm:contact:read", "crm:contact:write", "crm:opportunity:read", "crm:opportunity:write",
                 "crm:follow-up:read", "crm:follow-up:write", "sales:order:read", "sales:order:write",
                 "inventory:stock:read"):
        check(code in sales_auth, "SALES profile is missing " + code)
    for code in ("crm:contact:menu", "crm:opportunity:menu", "crm:follow-up:menu",
                 "sales:order:menu", "inventory:stock:menu"):
        check(code in sales_menus, "SALES profile is missing menu " + code)
    for name, forbidden in (("purchase", "sales:order:write"), ("finance", "sales:order:write"),
                            ("warehouse", "sales:order:write"), ("production", "sales:order:write")):
        check(forbidden not in set(profiles[name].get("authorities") or []),
              name + " must not have " + forbidden)
        check("demo:fault:write" not in set(profiles[name].get("authorities") or []),
              name + " must not have demo:fault:write")
    for name in ("purchase", "warehouse", "production"):
        check("inventory:stock:read" in set(profiles[name].get("authorities") or []),
              name + " must be able to read inventory")
    check("inventory:stock:read" not in set(profiles["finance"].get("authorities") or []),
          "FINANCE must not read inventory stocks")

    for path, label in (("/api/inventory/stocks?page=1&size=1", "purchase stock read"),
                        ("/api/inventory/stocks?page=1&size=1", "warehouse stock read"),
                        ("/api/inventory/stocks?page=1&size=1", "production stock read")):
        account = {"purchase stock read": "purchase", "warehouse stock read": "warehouse",
                   "production stock read": "production"}[label]
        call("GET", path, token=tokens[account], label=label)
    expect_error("GET", "/api/inventory/stocks?page=1&size=1", 403, "AUTH_FORBIDDEN",
                 token=tokens["finance"], label="finance must not read stocks")

    permission_tree = call("GET", "/api/system/permissions/tree", token=admin_token,
                           label="P3 permission tree")
    tree_codes = node_codes(permission_tree)
    for code in ("crm:contact:menu", "crm:contact:read", "crm:contact:write",
                 "crm:opportunity:menu", "crm:opportunity:read", "crm:opportunity:write",
                 "crm:follow-up:menu", "crm:follow-up:read", "crm:follow-up:write",
                 "sales:order:menu", "sales:order:read", "sales:order:write",
                 "inventory:stock:menu", "inventory:stock:read", "demo:fault:write"):
        check(code in tree_codes, "permission tree is missing " + code)

    demo_value = call("GET", "/api/sales/demo/at-failure", token=admin_token,
                      label="read AT failure switch")
    if demo_value.get("enabled") is True:
        print("[smoke-p3] WARN: AT failure switch was left enabled by a previous run; resetting it")
        reset_switch = call("POST", "/api/sales/demo/at-failure", {"enabled": False}, token=admin_token,
                            label="reset leftover AT failure switch")
        if reset_switch.get("enabled") is True:
            SWITCH_ENABLED = True
        demo_value = call("GET", "/api/sales/demo/at-failure", token=admin_token,
                          label="re-read reset AT failure switch")
    check_equal(demo_value.get("enabled"), False, "AT failure switch must start disabled")
    expect_error("GET", "/api/sales/demo/at-failure", 403, "AUTH_FORBIDDEN", token=sales_token,
                 label="SALES must not read the AT failure switch")
    expect_error("POST", "/api/sales/demo/at-failure", 403, "AUTH_FORBIDDEN",
                 body={"enabled": True}, token=sales_token, label="SALES must not enable the AT failure switch")

    blocked_order = order_body(1, 1, [order_line(1, 1, 1)])
    for name in ("purchase", "warehouse", "production"):
        expect_error("POST", "/api/sales/orders", 403, "AUTH_FORBIDDEN", body=blocked_order,
                     token=tokens[name], idem="SMOKE-P3-DENY-" + name.upper() + "-" + SUFFIX,
                     label=name + " must not create sales orders")
    expect_error("POST", "/api/sales/orders", 403, "AUTH_FORBIDDEN", body=blocked_order,
                 token=tokens["finance"], idem="SMOKE-P3-DENY-FINANCE-" + SUFFIX,
                 label="finance must not create sales orders")

    customer = require_master("/api/crm/customers", admin_token, "CU-001", "demo customer")
    second_customer = ensure_customer("SMOKE-P3-CUST-002", "SMOKE P3 第二客户", sales_token)
    warehouse_1 = require_master("/api/inventory/warehouses", sales_token, "WH-001", "demo warehouse WH-001")
    warehouse_2 = require_master("/api/inventory/warehouses", sales_token, "WH-002", "demo warehouse WH-002")
    item_mat_1 = require_master("/api/inventory/items", sales_token, "MAT-001", "demo item MAT-001")
    item_mat_2 = require_master("/api/inventory/items", sales_token, "MAT-002", "demo item MAT-002")
    item_fg = require_master("/api/inventory/items", sales_token, "FG-001", "demo item FG-001")
    customer_id = customer["id"]
    expect_error("POST", "/api/crm/customers/" + str(customer_id) + "/contacts", 403, "AUTH_FORBIDDEN",
                 body={"name": "SMOKE P3 财务越权联系人", "isPrimary": False},
                 token=tokens["finance"], idem="SMOKE-P3-DENY-FINANCE-CONTACT-" + SUFFIX,
                 label="finance must not write CRM contacts")
    expect_error("POST", "/api/crm/opportunities", 403, "AUTH_FORBIDDEN",
                 body={"code": "SMOKE-P3-DENY-OPP", "customerId": customer_id,
                       "name": "SMOKE P3 采购越权商机", "expectedAmount": "1.00"},
                 token=tokens["purchase"], idem="SMOKE-P3-DENY-PURCHASE-OPP-" + SUFFIX,
                 label="purchase must not write CRM opportunities")
    warehouse_1_id = warehouse_1["id"]
    warehouse_2_id = warehouse_2["id"]
    mat_1_id = item_mat_1["id"]
    mat_2_id = item_mat_2["id"]
    fg_id = item_fg["id"]
    check_equal(customer.get("status"), "ACTIVE", "demo customer CU-001 must be ACTIVE")
    for label, record in (("WH-001", warehouse_1), ("WH-002", warehouse_2),
                          ("MAT-001", item_mat_1), ("MAT-002", item_mat_2), ("FG-001", item_fg)):
        check_equal(record.get("status"), "ACTIVE", "demo master data " + label + " must be ACTIVE")

    base_stocks = {}
    for item, warehouse in ((item_mat_1, warehouse_1), (item_mat_2, warehouse_1), (item_fg, warehouse_1),
                            (item_mat_1, warehouse_2), (item_mat_2, warehouse_2), (item_fg, warehouse_2)):
        key = (item["id"], warehouse["id"])
        base_stocks[key] = stock_snapshot(item["id"], warehouse["id"], sales_token)
    for item_code, warehouse_code, expected in (("MAT-001", "WH-001", "100"),
                                                ("MAT-002", "WH-001", "100"),
                                                ("FG-001", "WH-001", "20"),
                                                ("MAT-001", "WH-002", "10"),
                                                ("MAT-002", "WH-002", "10"),
                                                ("FG-001", "WH-002", "10")):
        row = next(item for item in (item_mat_1, item_mat_2, item_fg) if item["code"] == item_code)
        house = warehouse_1 if warehouse_code == "WH-001" else warehouse_2
        snapshot = base_stocks[(row["id"], house["id"])]
        opening = all_records("/api/inventory/ledgers", sales_token,
                              {"requestId": "DEMO-OPENING:" + warehouse_code,
                               "movementType": "OPENING_BALANCE", "sort": "lineNo,asc"},
                              "opening ledgers " + warehouse_code)
        check_equal(len(opening), 3, "opening ledger count for " + warehouse_code)
        match = [entry for entry in opening if entry.get("itemId") == row["id"]]
        check_equal(len(match), 1, "opening ledger for " + warehouse_code + " " + item_code)
        check_number(match[0].get("onHandDelta"), expected,
                     "opening quantity for " + warehouse_code + " " + item_code)
        check_number(match[0].get("reservedDelta"), 0,
                     "opening reserved delta for " + warehouse_code + " " + item_code)
        check_equal(match[0].get("bizType"), "OPENING_BALANCE",
                    "opening ledger bizType for " + warehouse_code + " " + item_code)
        history = all_records("/api/inventory/ledgers", sales_token,
                              {"itemId": row["id"], "warehouseId": house["id"], "sort": "id,asc"},
                              "stock ledger history " + warehouse_code + " " + item_code)
        on_hand_sum = sum((decimal_value(entry.get("onHandDelta"), "ledger delta") for entry in history),
                          Decimal("0"))
        reserved_sum = sum((decimal_value(entry.get("reservedDelta"), "ledger delta") for entry in history),
                           Decimal("0"))
        check_equal(on_hand_sum, snapshot["onHand"],
                    "ledger onHand sum for " + warehouse_code + " " + item_code)
        check_equal(reserved_sum, snapshot["reserved"],
                    "ledger reserved sum for " + warehouse_code + " " + item_code)
        active_reservations = all_records("/api/inventory/reservations", sales_token,
                                          {"itemId": row["id"], "warehouseId": house["id"],
                                           "status": "RESERVED", "sort": "createdAt,asc"},
                                          "reserved rows " + warehouse_code + " " + item_code)
        reserved_quantity = sum((decimal_value(entry.get("quantity"), "reservation quantity")
                                 for entry in active_reservations), Decimal("0"))
        check_equal(reserved_quantity, snapshot["reserved"],
                    "reservation sum for " + warehouse_code + " " + item_code)

    summary = call("GET", "/api/inventory/stocks/summary", token=sales_token,
                   label="inventory stock summary")
    all_stocks = all_records("/api/inventory/stocks", sales_token, {"sort": "id,asc"},
                             "all stocks")
    total_on_hand = sum((decimal_value(row.get("onHandQty"), "stock onHand") for row in all_stocks),
                        Decimal("0"))
    total_reserved = sum((decimal_value(row.get("reservedQty"), "stock reserved") for row in all_stocks),
                         Decimal("0"))
    check_number(summary.get("onHandQty"), total_on_hand, "stock summary onHand")
    check_number(summary.get("reservedQty"), total_reserved, "stock summary reserved")
    check_number(summary.get("availableQty"), total_on_hand - total_reserved, "stock summary available")
    for row, on_hand, reserved in ((row, decimal_value(row.get("onHandQty"), "stock onHand"),
                                    decimal_value(row.get("reservedQty"), "stock reserved"))
                                   for row in all_stocks):
        check(on_hand - reserved >= 0, "stock available must not be negative for item " + str(row.get("itemId")))
    pair_summary = call("GET", "/api/inventory/stocks/summary?itemId=" + str(mat_1_id) +
                        "&warehouseId=" + str(warehouse_1_id), token=sales_token,
                        label="warehouse stock summary")
    check_number(pair_summary.get("onHandQty"), base_stocks[(mat_1_id, warehouse_1_id)]["onHand"],
                 "warehouse summary onHand")

    for path, label in (("/api/inventory/stocks", "POST stocks"), ("/api/inventory/stocks/" + str(
            base_stocks[(mat_1_id, warehouse_1_id)]["row"]["id"]), "PUT stock"),
                        ("/api/inventory/stocks/adjust", "POST stocks adjust")):
        method = "POST" if label.startswith("POST") else "PUT"
        status, payload, trace_id, label = raw_request(method, path, {}, token=admin_token, label=label)
        check(status in (404, 405), label + ": inventory must not expose a public stock write, got HTTP " + str(status))
        if isinstance(payload, dict) and payload.get("traceId") is not None:
            validate_trace(payload, label, trace_id)
    status, payload, trace_id, label = raw_request("DELETE", "/api/inventory/stocks/" +
                                                   str(base_stocks[(mat_1_id, warehouse_1_id)]["row"]["id"]),
                                                   token=admin_token, label="DELETE stock")
    check(status in (404, 405), "DELETE stock: inventory must not expose a public stock write")
    if isinstance(payload, dict) and payload.get("traceId") is not None:
        validate_trace(payload, label, trace_id)
    for key, snapshot in base_stocks.items():
        check_stock_snapshot(snapshot, key[0], key[1], sales_token, "public stock write probe",
                             version_unchanged=True)

    secondary_name = "SMOKE-P3-CONTACT-SECONDARY"
    secondary_key = "SMOKE-P3-CONTACT-SECONDARY-CREATE"
    secondary_body = {"name": secondary_name, "phone": "021-55554001",
                      "email": "smoke.p3.secondary@example.invalid", "position": "助理", "isPrimary": False}
    secondary, secondary_status = post_idem("/api/crm/customers/" + str(customer_id) + "/contacts",
                                            secondary_body, sales_token, secondary_key,
                                            "create secondary contact")
    CONTACTS_CREATED += 1
    check(secondary_status in (200, 201), "secondary contact status")
    replay, replay_status = post_idem("/api/crm/customers/" + str(customer_id) + "/contacts",
                                      secondary_body, sales_token, secondary_key,
                                      "replay secondary contact")
    check_equal(replay_status, 200, "secondary contact replay status")
    check_equal(replay.get("id"), secondary.get("id"), "secondary contact replay id")
    expect_error("POST", "/api/crm/customers/" + str(customer_id) + "/contacts", 409,
                 "IDEMPOTENCY_CONFLICT", body=dict(secondary_body, name=secondary_name + "-冲突"),
                 token=sales_token, idem=secondary_key, label="secondary contact same key different body")

    primary_a_name = "SMOKE-P3-CONTACT-PRIMARY-A-" + SUFFIX
    primary_a_key = "SMOKE-P3-CONTACT-PRIMARY-A-" + SUFFIX
    primary_a_body = {"name": primary_a_name, "phone": "021-55554002",
                      "email": "smoke.p3.primary.a@example.invalid", "position": "经理", "isPrimary": True}
    primary_a, primary_a_status = post_idem("/api/crm/customers/" + str(customer_id) + "/contacts",
                                            primary_a_body, sales_token, primary_a_key,
                                            "create first primary contact")
    CONTACTS_CREATED += 1
    check_equal(primary_a_status, 201, "first primary contact status")
    primary_b_name = "SMOKE-P3-CONTACT-PRIMARY-B-" + SUFFIX
    primary_b_key = "SMOKE-P3-CONTACT-PRIMARY-B-" + SUFFIX
    primary_b_body = {"name": primary_b_name, "phone": "021-55554003",
                      "email": "smoke.p3.primary.b@example.invalid", "position": "总监", "isPrimary": True}
    primary_b, primary_b_status = post_idem("/api/crm/customers/" + str(customer_id) + "/contacts",
                                            primary_b_body, sales_token, primary_b_key,
                                            "create second primary contact")
    CONTACTS_CREATED += 1
    check_equal(primary_b_status, 201, "second primary contact status")
    replay_b, replay_b_status = post_idem("/api/crm/customers/" + str(customer_id) + "/contacts",
                                          primary_b_body, sales_token, primary_b_key,
                                          "replay second primary contact")
    check_equal(replay_b_status, 200, "second primary contact replay status")
    check_equal(replay_b.get("id"), primary_b.get("id"), "second primary contact replay id")
    contacts = all_records("/api/crm/customers/" + str(customer_id) + "/contacts", sales_token,
                           {"sort": "createdAt,desc"}, "list customer contacts")
    by_id = {row.get("id"): row for row in contacts}
    check(primary_a["id"] in by_id, "first primary contact is missing from the contact list")
    check(primary_b["id"] in by_id, "second primary contact is missing from the contact list")
    check_equal(by_id[primary_a["id"]].get("isPrimary"), False,
                "first primary contact must be cleared when the second primary is created")
    check_equal(by_id[primary_b["id"]].get("isPrimary"), True,
                "second primary contact must remain primary")
    primary_count = db_int("SELECT COUNT(*) FROM erp_sales.crm_contact WHERE customer_id="
                           + str(customer_id) + " AND is_primary=1")
    check_equal(primary_count, 1, "customer must have at most one primary contact")

    win_code = "SMOKE-P3-OPP-WIN"
    lost_code = "SMOKE-P3-OPP-LOST"
    convert_code = "SMOKE-P3-OPP-CONVERT"

    def ensure_opportunity(code, name, amount, key_prefix):
        global OPPORTUNITIES_CREATED
        existing = find_by_code("/api/crm/opportunities", sales_token, code, "find opportunity " + code)
        if existing is not None:
            check_equal(existing.get("customerId"), customer_id, "opportunity " + code + " customer")
            return existing
        body = {"code": code, "customerId": customer_id, "name": name,
                "expectedAmount": amount}
        data, status = post_idem("/api/crm/opportunities", body, sales_token,
                                 "SMOKE-P3-OPP-" + key_prefix + "-CREATE", "create opportunity " + code)
        check_equal(status, 201, "create opportunity " + code + " status")
        OPPORTUNITIES_CREATED += 1
        return data

    win = ensure_opportunity(win_code, "SMOKE P3 赢单商机", "1200.00", "WIN")
    lost = ensure_opportunity(lost_code, "SMOKE P3 输单商机", "800.00", "LOST")
    convert = ensure_opportunity(convert_code, "SMOKE P3 转单商机", "1600.00", "CONVERT")

    if win.get("status") == "OPEN":
        win = call("POST", "/api/crm/opportunities/" + str(win["id"]) + "/win", {},
                   token=sales_token, idem="SMOKE-P3-OPP-WIN-ACTION-" + SUFFIX,
                   label="win opportunity " + win_code)
    check_equal(win.get("status"), "WON", "win opportunity status")
    win_order_count = db_int("SELECT COUNT(*) FROM erp_sales.sales_order WHERE opportunity_id="
                             + str(win["id"]))
    check_equal(win_order_count, 0, "win must not create a sales order")
    expect_error("POST", "/api/crm/opportunities/" + str(win["id"]) + "/lose", 409,
                 ("CRM_OPPORTUNITY_STATE_CONFLICT", "COMMON_STATE_CONFLICT"), body={},
                 token=sales_token, idem="SMOKE-P3-OPP-WIN-LOSE-" + SUFFIX,
                 label="only OPEN opportunities can be lost")
    expect_error("POST", "/api/crm/opportunities/" + str(win["id"]) + "/win", 409,
                 ("CRM_OPPORTUNITY_STATE_CONFLICT", "COMMON_STATE_CONFLICT"), body={},
                 token=sales_token, idem="SMOKE-P3-OPP-WIN-AGAIN-" + SUFFIX,
                 label="only OPEN opportunities can be won")

    if lost.get("status") == "OPEN":
        lost = call("POST", "/api/crm/opportunities/" + str(lost["id"]) + "/lose", {},
                    token=sales_token, idem="SMOKE-P3-OPP-LOST-ACTION-" + SUFFIX,
                    label="lose opportunity " + lost_code)
    check_equal(lost.get("status"), "LOST", "lose opportunity status")
    check_equal(db_int("SELECT COUNT(*) FROM erp_sales.sales_order WHERE opportunity_id="
                       + str(lost["id"])), 0, "a LOST opportunity must not have a sales order")
    expect_error("POST", "/api/crm/opportunities/" + str(lost["id"]) + "/win", 409,
                 ("CRM_OPPORTUNITY_STATE_CONFLICT", "COMMON_STATE_CONFLICT"), body={},
                 token=sales_token, idem="SMOKE-P3-OPP-LOST-WIN-" + SUFFIX,
                 label="a LOST opportunity cannot be won")
    expect_error("POST", "/api/crm/opportunities/" + str(lost["id"]) + "/lose", 409,
                 ("CRM_OPPORTUNITY_STATE_CONFLICT", "COMMON_STATE_CONFLICT"), body={},
                 token=sales_token, idem="SMOKE-P3-OPP-LOST-AGAIN-" + SUFFIX,
                 label="a LOST opportunity cannot be lost twice")
    expect_error("POST", "/api/crm/opportunities/" + str(lost["id"]) + "/convert", 409,
                 ("CRM_OPPORTUNITY_NOT_CONVERTIBLE", "CRM_OPPORTUNITY_STATE_CONFLICT"),
                 body={"warehouseId": warehouse_1_id,
                       "lines": [order_line(mat_1_id, "1", "10.00")]},
                 token=sales_token, idem="SMOKE-P3-OPP-LOST-CONVERT-" + SUFFIX,
                 label="a LOST opportunity cannot be converted")

    convert_warehouse = warehouse_1_id
    convert_lines = [order_line(mat_1_id, "2", "25.50")]
    convert_key = "SMOKE-P3-OPP-CONVERT-ACTION"
    convert_payload = {"warehouseId": convert_warehouse, "lines": convert_lines}
    converted, converted_status = post_idem("/api/crm/opportunities/" + str(convert["id"]) + "/convert",
                                            convert_payload, sales_token, convert_key,
                                            "convert fixed opportunity")
    check(converted_status in (200, 201), "fixed convert status")
    check(isinstance(converted, dict) and isinstance(converted.get("id"), int),
          "fixed convert returned no order id")
    check_equal(converted.get("status"), "DRAFT", "convert must return a DRAFT order")
    converted_live = get_order(converted["id"], sales_token, "read fixed converted order")
    check(converted_live.get("status") in ("DRAFT", "CONFIRMED", "CANCELLED"),
          "converted order has an unexpected historical status")
    check_equal(converted_live.get("opportunityId"), convert["id"], "converted order source opportunity")
    convert = call("GET", "/api/crm/opportunities/" + str(convert["id"]), token=sales_token,
                   label="read converted opportunity")
    check_equal(convert.get("status"), "WON", "convert must mark the opportunity WON")
    replay_converted, replay_converted_status = post_idem(
        "/api/crm/opportunities/" + str(convert["id"]) + "/convert", convert_payload, sales_token,
        convert_key, "replay fixed convert")
    check_equal(replay_converted_status, 200, "fixed convert replay status")
    check_equal(replay_converted.get("id"), converted.get("id"), "fixed convert replay order id")
    expect_error("POST", "/api/crm/opportunities/" + str(convert["id"]) + "/convert", 409,
                 "IDEMPOTENCY_CONFLICT", body=dict(convert_payload, warehouseId=warehouse_2_id),
                 token=sales_token, idem=convert_key, label="convert same key different body")
    expect_error("POST", "/api/crm/opportunities/" + str(convert["id"]) + "/convert", 409,
                 ("CRM_OPPORTUNITY_ALREADY_CONVERTED", "CRM_OPPORTUNITY_STATE_CONFLICT"),
                 body=convert_payload, token=sales_token,
                 idem="SMOKE-P3-OPP-CONVERT-AGAIN-" + SUFFIX,
                 label="a converted opportunity cannot create a second order")
    fixed_order_count = db_int("SELECT COUNT(*) FROM erp_sales.sales_order WHERE opportunity_id="
                               + str(convert["id"]))
    check_equal(fixed_order_count, 1, "a converted opportunity must have exactly one order")

    follow_up_body = {"customerId": customer_id, "opportunityId": convert["id"],
                      "content": "SMOKE P3 跟进 " + SUFFIX,
                      "followedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")}
    follow_up_key = "SMOKE-P3-FOLLOW-UP-" + SUFFIX
    follow_up, follow_up_status = post_idem("/api/crm/follow-ups", follow_up_body, sales_token,
                                            follow_up_key, "create follow-up")
    check_equal(follow_up_status, 201, "follow-up create status")
    FOLLOW_UPS_CREATED += 1
    follow_replay, follow_replay_status = post_idem("/api/crm/follow-ups", follow_up_body, sales_token,
                                                    follow_up_key, "replay follow-up")
    check_equal(follow_replay_status, 200, "follow-up replay status")
    check_equal(follow_replay.get("id"), follow_up.get("id"), "follow-up replay id")
    follow_rows = all_records("/api/crm/follow-ups", sales_token,
                              {"customerId": customer_id, "opportunityId": convert["id"],
                               "sort": "createdAt,desc"}, "list follow-ups")
    check(any(row.get("id") == follow_up["id"] for row in follow_rows),
          "follow-up is missing from the filtered list")
    expect_error("POST", "/api/crm/follow-ups", 400, "COMMON_VALIDATION_FAILED",
                 body={"customerId": second_customer["id"], "opportunityId": convert["id"],
                       "content": "SMOKE P3 客户不匹配", "followedAt": follow_up_body["followedAt"]},
                 token=sales_token, idem="SMOKE-P3-FOLLOW-UP-MISMATCH-" + SUFFIX,
                 label="follow-up opportunity must belong to the customer")
    for method in ("PUT", "DELETE"):
        body = {} if method == "PUT" else None
        status, payload, trace_id, label = raw_request(method, "/api/crm/follow-ups/" + str(follow_up["id"]),
                                                       body, token=sales_token, label=method + " follow-up")
        check(status in (404, 405), label + ": follow-ups are append-only, got HTTP " + str(status))
        check(isinstance(payload, dict), label + ": response is not a unified error envelope")
        validate_trace(payload, label, trace_id)

    concurrent_code = "SMOKE-P3-OPP-CONC-" + SUFFIX
    concurrent_body = {"code": concurrent_code, "customerId": customer_id,
                       "name": "SMOKE P3 并发转单商机", "expectedAmount": "900.00"}
    concurrent_opp, concurrent_status = post_idem("/api/crm/opportunities", concurrent_body, sales_token,
                                                  "SMOKE-P3-OPP-CONC-CREATE-" + SUFFIX,
                                                  "create concurrent opportunity")
    check_equal(concurrent_status, 201, "concurrent opportunity create status")
    OPPORTUNITIES_CREATED += 1
    concurrent_convert = {"warehouseId": warehouse_1_id,
                          "lines": [order_line(mat_2_id, "1", "9.90")]}
    barrier = threading.Barrier(2)

    def attempt_convert(key):
        barrier.wait(timeout=10)
        status, payload, trace_id, label = raw_request(
            "POST", "/api/crm/opportunities/" + str(concurrent_opp["id"]) + "/convert",
            concurrent_convert, token=sales_token, idem=key,
            label="concurrent convert " + key[-8:])
        if not isinstance(payload, dict):
            raise SmokeFailure("concurrent convert did not return JSON")
        validate_trace(payload, label, trace_id)
        return status, payload, label

    key_a = "SMOKE-P3-OPP-CONC-A-" + SUFFIX
    key_b = "SMOKE-P3-OPP-CONC-B-" + SUFFIX
    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = [pool.submit(attempt_convert, key_a), pool.submit(attempt_convert, key_b)]
        outcomes = [future.result() for future in futures]
    successes = [outcome for outcome in outcomes if outcome[0] in (200, 201)]
    conflicts = [outcome for outcome in outcomes if outcome[0] == 409]
    check_equal(len(successes), 1, "concurrent convert must have exactly one success")
    check_equal(len(conflicts), 1, "concurrent convert must have exactly one conflict")
    winner = successes[0][1].get("data")
    check(isinstance(winner, dict) and isinstance(winner.get("id"), int),
          "concurrent convert winner returned no order id")
    check_equal(winner.get("status"), "DRAFT", "concurrent convert winner status")
    check_equal(winner.get("opportunityId"), concurrent_opp["id"], "concurrent convert source opportunity")
    check(conflicts[0][1].get("code") in ("CRM_OPPORTUNITY_ALREADY_CONVERTED",
                                          "CRM_OPPORTUNITY_STATE_CONFLICT"),
          "concurrent convert conflict code is unexpected")
    concurrent_order_count = db_int("SELECT COUNT(*) FROM erp_sales.sales_order WHERE opportunity_id="
                                    + str(concurrent_opp["id"]))
    check_equal(concurrent_order_count, 1, "concurrent convert must leave exactly one order")
    winner_key = key_a if successes[0][1] is outcomes[0][1] else key_b
    replayed_winner, replayed_status = post_idem(
        "/api/crm/opportunities/" + str(concurrent_opp["id"]) + "/convert", concurrent_convert,
        sales_token, winner_key, "replay concurrent convert winner")
    check_equal(replayed_status, 200, "concurrent convert winner replay status")
    check_equal(replayed_winner.get("id"), winner.get("id"), "concurrent convert winner replay id")
    loser_key = key_b if winner_key == key_a else key_a
    expect_error("POST", "/api/crm/opportunities/" + str(concurrent_opp["id"]) + "/convert", 409,
                 ("CRM_OPPORTUNITY_ALREADY_CONVERTED", "CRM_OPPORTUNITY_STATE_CONFLICT",
                  "IDEMPOTENCY_CONFLICT"), body=concurrent_convert, token=sales_token,
                 idem=loser_key, label="concurrent convert loser retry")

    invalid_order_body = order_body(customer_id, warehouse_1_id,
                                    [order_line(mat_1_id, "1", "10.00")])
    invalid_cases = [
        ("empty lines", order_body(customer_id, warehouse_1_id, [])),
        ("duplicate item", order_body(customer_id, warehouse_1_id,
                                      [order_line(mat_1_id, "1", "10.00"),
                                       order_line(mat_1_id, "2", "10.00")])),
        ("zero quantity", order_body(customer_id, warehouse_1_id,
                                     [order_line(mat_1_id, "0", "10.00")])),
        ("negative quantity", order_body(customer_id, warehouse_1_id,
                                         [order_line(mat_1_id, "-1", "10.00")])),
        ("four decimal quantity", order_body(customer_id, warehouse_1_id,
                                             [order_line(mat_1_id, "1.2345", "10.00")])),
        ("negative price", order_body(customer_id, warehouse_1_id,
                                      [order_line(mat_1_id, "1", "-1.00")])),
    ]
    for index, (description, body) in enumerate(invalid_cases):
        expect_error("POST", "/api/sales/orders", 400, "COMMON_VALIDATION_FAILED", body=body,
                     token=sales_token, idem="SMOKE-P3-ORDER-INVALID-" + str(index) + "-" + SUFFIX,
                     label="invalid order " + description)
    expect_error("POST", "/api/sales/orders", (400, 404),
                 ("COMMON_VALIDATION_FAILED", "COMMON_RESOURCE_NOT_FOUND"),
                 body=order_body(customer_id, warehouse_1_id,
                                 [order_line(999999999, "1", "10.00")]),
                 token=sales_token, idem="SMOKE-P3-ORDER-MISSING-ITEM-" + SUFFIX,
                 label="order with a missing item")
    expect_error("POST", "/api/sales/orders", (400, 404),
                 ("COMMON_VALIDATION_FAILED", "COMMON_RESOURCE_NOT_FOUND"),
                 body=order_body(customer_id, 999999999, [order_line(mat_1_id, "1", "10.00")]),
                 token=sales_token, idem="SMOKE-P3-ORDER-MISSING-WH-" + SUFFIX,
                 label="order with a missing warehouse")
    expect_error("POST", "/api/sales/orders", 400, "COMMON_VALIDATION_FAILED",
                 body=order_body(999999999, warehouse_1_id, [order_line(mat_1_id, "1", "10.00")]),
                 token=sales_token, idem="SMOKE-P3-ORDER-MISSING-CUSTOMER-" + SUFFIX,
                 label="order with a missing customer")
    disabled_item = ensure_disabled_item("SMOKE-P3-ITEM-DISABLED", admin_token)
    disabled_warehouse = ensure_disabled_warehouse("SMOKE-P3-WH-DISABLED", admin_token)
    expect_error("POST", "/api/sales/orders", 400, "COMMON_VALIDATION_FAILED",
                 body=order_body(customer_id, warehouse_1_id,
                                 [order_line(disabled_item["id"], "1", "10.00")]),
                 token=sales_token, idem="SMOKE-P3-ORDER-DISABLED-ITEM-" + SUFFIX,
                 label="order with a disabled item")
    expect_error("POST", "/api/sales/orders", 400, "COMMON_VALIDATION_FAILED",
                 body=order_body(customer_id, disabled_warehouse["id"],
                                 [order_line(mat_1_id, "1", "10.00")]),
                 token=sales_token, idem="SMOKE-P3-ORDER-DISABLED-WH-" + SUFFIX,
                 label="order with a disabled warehouse")
    expect_error("POST", "/api/sales/orders", 400, "COMMON_VALIDATION_FAILED",
                 body=invalid_order_body, token=sales_token,
                 label="order create without an idempotency key")
    expect_error("POST", "/api/sales/orders", 400, "COMMON_VALIDATION_FAILED",
                 body=invalid_order_body, token=sales_token, idem="short",
                 label="order create with an invalid idempotency key")

    edit_key = "SMOKE-P3-ORDER-EDIT-CREATE-" + SUFFIX
    edit_body = order_body(customer_id, warehouse_1_id,
                           [order_line(mat_1_id, "2.5", "10.25"),
                            order_line(mat_2_id, "1", "0.10")])
    edit_order = create_order(sales_token, edit_body, edit_key, "create editable order")
    check_number(edit_order.get("totalAmount"), "25.73", "editable order total")
    lines = edit_order.get("lines") or []
    check_equal(len(lines), 2, "editable order line count")
    check_equal(lines[0].get("itemCode"), "MAT-001", "editable order first line code")
    check_equal(lines[0].get("itemName"), item_mat_1.get("name"), "editable order first line name")
    check_equal(lines[0].get("unit"), item_mat_1.get("unit"), "editable order first line unit")
    check_number(lines[0].get("quantity"), "2.5", "editable order first line quantity")
    check_number(lines[0].get("unitPrice"), "10.25", "editable order first line unit price")
    check_number(lines[0].get("lineAmount"), "25.63", "editable order first line amount")
    check_number(lines[1].get("quantity"), "1", "editable order second line quantity")
    check_number(lines[1].get("unitPrice"), "0.1", "editable order second line unit price")
    check_number(lines[1].get("lineAmount"), "0.10", "editable order second line amount")
    replay_edit, replay_edit_status = post_idem("/api/sales/orders", edit_body, sales_token, edit_key,
                                                "replay editable order")
    check_equal(replay_edit_status, 200, "editable order replay status")
    check_equal(replay_edit.get("id"), edit_order.get("id"), "editable order replay id")
    expect_error("POST", "/api/sales/orders", 409, "IDEMPOTENCY_CONFLICT",
                 body=order_body(customer_id, warehouse_1_id,
                                 [order_line(fg_id, "1", "1.00")]),
                 token=sales_token, idem=edit_key, label="order same key different body")

    update_lines = [order_line(fg_id, "3", "19.99")]
    update_body = order_body(customer_id, warehouse_1_id, update_lines, edit_order["version"])
    update_key = "SMOKE-P3-ORDER-EDIT-UPDATE-" + SUFFIX
    update_status, update_payload, update_trace, update_label = raw_request(
        "PUT", "/api/sales/orders/" + str(edit_order["id"]), update_body, token=sales_token,
        idem=update_key, label="update editable order")
    check_equal(update_status, 200, "editable order update status")
    validate_trace(update_payload, update_label, update_trace)
    check_equal(update_payload.get("code"), "OK", "editable order update code")
    updated = update_payload.get("data")
    check(isinstance(updated, dict), "editable order update returned no data")
    check_equal(updated.get("version"), edit_order["version"] + 1, "editable order version after update")
    check_equal(len(updated.get("lines") or []), 1, "editable order replaced line count")
    check_equal(updated["lines"][0].get("itemCode"), "FG-001", "editable order replaced item")
    check_number(updated.get("totalAmount"), "59.97", "editable order total after update")
    replay_update_status, replay_update_payload, replay_update_trace, replay_update_label = raw_request(
        "PUT", "/api/sales/orders/" + str(edit_order["id"]), update_body, token=sales_token,
        idem=update_key, label="replay editable order update")
    check_equal(replay_update_status, 200, "editable order update replay status")
    validate_trace(replay_update_payload, replay_update_label, replay_update_trace)
    check_equal(replay_update_payload.get("code"), "OK", "editable order update replay code")
    replay_updated = replay_update_payload.get("data")
    check(isinstance(replay_updated, dict), "editable order update replay returned no data")
    check_equal(replay_updated.get("version"), updated.get("version"),
                "editable order update replay version")
    expect_error("PUT", "/api/sales/orders/" + str(edit_order["id"]), 409,
                 "IDEMPOTENCY_CONFLICT",
                 body=order_body(customer_id, warehouse_1_id,
                                 [order_line(mat_2_id, "1", "2.00")], edit_order["version"]),
                 token=sales_token, idem=update_key, label="order update same key different body")
    expect_error("PUT", "/api/sales/orders/" + str(edit_order["id"]), 409,
                 "COMMON_STATE_CONFLICT",
                 body=order_body(customer_id, warehouse_1_id,
                                 [order_line(mat_2_id, "1", "2.00")], edit_order["version"]),
                 token=sales_token, idem="SMOKE-P3-ORDER-EDIT-STALE-" + SUFFIX,
                 label="stale order update")
    call("POST", "/api/sales/orders/" + str(edit_order["id"]) + "/cancel", {},
         token=sales_token, idem="SMOKE-P3-ORDER-EDIT-CANCEL-" + SUFFIX,
         label="cancel editable order")

    page = call("GET", "/api/sales/orders?page=1&size=2&sort=orderNo,asc", token=sales_token,
                label="sales order pagination")
    check_equal(page.get("page"), 1, "sales order page metadata")
    check_equal(page.get("size"), 2, "sales order size metadata")
    page_numbers = [row.get("orderNo") for row in page.get("content") or []]
    check_equal(page_numbers, sorted(page_numbers), "sales order sort=orderNo,asc")
    expect_error("GET", "/api/sales/orders?page=1&size=20&sort=bogus,desc", 400,
                 "COMMON_VALIDATION_FAILED", token=sales_token, label="sales order invalid sort")
    expect_error("GET", "/api/sales/orders?page=0&size=20&sort=orderNo,asc", 400,
                 "COMMON_VALIDATION_FAILED", token=sales_token, label="sales order invalid page")
    expect_error("GET", "/api/sales/orders?page=1&size=101&sort=orderNo,asc", 400,
                 "COMMON_VALIDATION_FAILED", token=sales_token, label="sales order invalid size")
    duplicate_order_no = db_int("SELECT COUNT(*) - COUNT(DISTINCT order_no) FROM erp_sales.sales_order")
    check_equal(duplicate_order_no, 0, "sales order numbers must be unique")

    confirm_before = {mat_1_id: stock_snapshot(mat_1_id, warehouse_1_id, sales_token),
                      mat_2_id: stock_snapshot(mat_2_id, warehouse_1_id, sales_token)}
    confirm_order = create_order(sales_token,
                                 order_body(customer_id, warehouse_1_id,
                                            [order_line(mat_1_id, "2", "12.00"),
                                             order_line(mat_2_id, "1", "8.00")]),
                                 "SMOKE-P3-ORDER-CONFIRM-CREATE-" + SUFFIX,
                                 "create confirmable order")
    confirm_key = "SMOKE-P3-ORDER-CONFIRM-" + SUFFIX
    confirmed = order_action(confirm_order["id"], "confirm", sales_token, confirm_key, body={},
                             label="confirm multi-line order")
    check_equal(confirmed.get("status"), "CONFIRMED", "multi-line confirm status")
    check_equal(confirmed.get("version"), confirm_order["version"] + 1, "multi-line confirm version")
    confirm_request = "SO-CONFIRM:" + str(confirm_order["id"])
    reservation_rows = assert_reservation_rows(confirm_order["id"], confirm_request, sales_token,
                                               "RESERVED", {mat_1_id: "2", mat_2_id: "1"})
    reserve_ledgers = assert_ledger_rows(confirm_request, sales_token, "SALES_RESERVE",
                                         {mat_1_id: ("0", "2"), mat_2_id: ("0", "1")})
    check_equal(len(reservation_rows), 2, "multi-line confirm reservation count")
    check_equal(len(reserve_ledgers), 2, "multi-line confirm reserve ledger count")
    for item_id, quantity in ((mat_1_id, Decimal("2")), (mat_2_id, Decimal("1"))):
        check_stock_snapshot(confirm_before[item_id], item_id, warehouse_1_id, sales_token,
                             "multi-line confirm stock", on_hand_delta=Decimal("0"),
                             reserved_delta=quantity)
    replay_confirm = order_action(confirm_order["id"], "confirm", sales_token, confirm_key, body={},
                                  label="replay multi-line confirm")
    check_equal(replay_confirm.get("version"), confirmed.get("version"), "confirm replay version")
    check_equal(len(reservations_for(confirm_request, sales_token)), 2,
                "confirm replay must not add reservations")
    check_equal(len(ledgers_for(confirm_request, sales_token)), 2,
                "confirm replay must not add reserve ledgers")
    for item_id in (mat_1_id, mat_2_id):
        replay_before = stock_snapshot(item_id, warehouse_1_id, sales_token)
        check_stock_snapshot(replay_before, item_id, warehouse_1_id, sales_token,
                             "confirm replay stock", version_unchanged=True)
    order_action_error(confirm_order["id"], "confirm", sales_token,
                       "SMOKE-P3-ORDER-CONFIRM-AGAIN-" + SUFFIX, 409,
                       ("SALES_ORDER_NOT_CONFIRMABLE", "COMMON_STATE_CONFLICT"), body={},
                       label="confirm an already CONFIRMED order")
    order_action_error(confirm_order["id"], "confirm", sales_token, confirm_key, 409,
                       "IDEMPOTENCY_CONFLICT", body={"version": confirm_order["version"]},
                       label="confirm same key different body")

    confirmed_edit = order_body(customer_id, warehouse_1_id,
                                [order_line(mat_1_id, "1", "12.00")], confirmed["version"])
    expect_error("PUT", "/api/sales/orders/" + str(confirm_order["id"]), 409,
                 "SALES_ORDER_NOT_DRAFT", body=confirmed_edit, token=sales_token,
                 idem="SMOKE-P3-ORDER-CONFIRMED-EDIT-" + SUFFIX, label="edit a CONFIRMED order")

    cancel_key = "SMOKE-P3-ORDER-CANCEL-" + SUFFIX
    cancelled = order_action(confirm_order["id"], "cancel", sales_token, cancel_key, body={},
                             label="cancel CONFIRMED order")
    check_equal(cancelled.get("status"), "CANCELLED", "CONFIRMED cancel status")
    check_equal(cancelled.get("version"), confirmed.get("version") + 1, "CONFIRMED cancel version")
    assert_reservation_rows(confirm_order["id"], confirm_request, sales_token, "RELEASED",
                            {mat_1_id: "2", mat_2_id: "1"})
    release_request = "SO-CANCEL:" + str(confirm_order["id"])
    assert_ledger_rows(release_request, sales_token, "SALES_RELEASE",
                       {mat_1_id: ("0", "-2"), mat_2_id: ("0", "-1")})
    for item_id in (mat_1_id, mat_2_id):
        check_stock_snapshot(confirm_before[item_id], item_id, warehouse_1_id, sales_token,
                             "CONFIRMED cancel stock", on_hand_delta=Decimal("0"),
                             reserved_delta=Decimal("0"))
    replay_cancel = order_action(confirm_order["id"], "cancel", sales_token, cancel_key, body={},
                                 label="replay CONFIRMED cancel")
    check_equal(replay_cancel.get("version"), cancelled.get("version"), "cancel replay version")
    check_equal(len(ledgers_for(release_request, sales_token)), 2,
                "cancel replay must not add release ledgers")
    order_action_error(confirm_order["id"], "cancel", sales_token,
                       "SMOKE-P3-ORDER-CANCEL-AGAIN-" + SUFFIX, 409,
                       ("SALES_ORDER_NOT_CANCELLABLE", "COMMON_STATE_CONFLICT"), body={},
                       label="cancel an already CANCELLED order")
    order_action_error(confirm_order["id"], "cancel", sales_token, cancel_key, 409,
                       "IDEMPOTENCY_CONFLICT", body={"version": confirmed["version"]},
                       label="cancel same key different body")

    draft_before = stock_snapshot(mat_1_id, warehouse_1_id, sales_token)
    draft_cancel_order = create_order(sales_token,
                                      order_body(customer_id, warehouse_1_id,
                                                 [order_line(mat_1_id, "4", "5.00")]),
                                      "SMOKE-P3-ORDER-DRAFT-CANCEL-CREATE-" + SUFFIX,
                                      "create draft-cancel order")
    draft_cancelled = order_action(draft_cancel_order["id"], "cancel", sales_token,
                                   "SMOKE-P3-ORDER-DRAFT-CANCEL-" + SUFFIX, body={},
                                   label="cancel DRAFT order")
    check_equal(draft_cancelled.get("status"), "CANCELLED", "DRAFT cancel status")
    draft_replay = order_action(draft_cancel_order["id"], "cancel", sales_token,
                                "SMOKE-P3-ORDER-DRAFT-CANCEL-" + SUFFIX, body={},
                                label="replay DRAFT cancel")
    check_equal(draft_replay.get("status"), "CANCELLED", "DRAFT cancel replay status")
    check_equal(draft_replay.get("version"), draft_cancelled.get("version"),
                "DRAFT cancel replay version")
    check_equal(len(reservations_for("SO-CONFIRM:" + str(draft_cancel_order["id"]), sales_token)), 0,
                "DRAFT cancel must not create reservations")
    check_equal(len(ledgers_for("SO-CONFIRM:" + str(draft_cancel_order["id"]), sales_token)), 0,
                "DRAFT cancel must not create reserve ledgers")
    check_equal(len(ledgers_for("SO-CANCEL:" + str(draft_cancel_order["id"]), sales_token)), 0,
                "DRAFT cancel must not call the inventory release API")
    check_stock_snapshot(draft_before, mat_1_id, warehouse_1_id, sales_token,
                         "DRAFT cancel stock", version_unchanged=True)

    insufficient_before = {mat_1_id: stock_snapshot(mat_1_id, warehouse_1_id, sales_token),
                           mat_2_id: stock_snapshot(mat_2_id, warehouse_1_id, sales_token)}
    insufficient_order = create_order(sales_token,
                                      order_body(customer_id, warehouse_1_id,
                                                 [order_line(mat_1_id, "1", "3.00"),
                                                  order_line(mat_2_id, "999999", "3.00")]),
                                      "SMOKE-P3-ORDER-INSUFFICIENT-CREATE-" + SUFFIX,
                                      "create insufficient-stock order")
    expect_error("POST", "/api/sales/orders/" + str(insufficient_order["id"]) + "/confirm", 409,
                 "INV_STOCK_NOT_ENOUGH", body={}, token=sales_token,
                 idem="SMOKE-P3-ORDER-INSUFFICIENT-CONFIRM-" + SUFFIX,
                 label="confirm with insufficient stock")
    wait_until(lambda: get_order(insufficient_order["id"], sales_token,
                                 "poll insufficient order")["status"] == "DRAFT",
               "insufficient order did not return to DRAFT")
    insufficient_after = get_order(insufficient_order["id"], sales_token,
                                   "read insufficient order after failure")
    check_equal(insufficient_after.get("version"), insufficient_order.get("version"),
                "insufficient order version must be restored")
    check_equal(len(reservations_for("SO-CONFIRM:" + str(insufficient_order["id"]), sales_token)), 0,
                "insufficient confirm must leave no reservations")
    check_equal(len(ledgers_for("SO-CONFIRM:" + str(insufficient_order["id"]), sales_token)), 0,
                "insufficient confirm must leave no ledgers")
    for item_id in (mat_1_id, mat_2_id):
        check_stock_snapshot(insufficient_before[item_id], item_id, warehouse_1_id, sales_token,
                             "insufficient confirm stock", version_unchanged=True)

    ac03_lines = {mat_1_id: "1", mat_2_id: "1"}
    ac03_before = {mat_1_id: stock_snapshot(mat_1_id, warehouse_1_id, sales_token),
                   mat_2_id: stock_snapshot(mat_2_id, warehouse_1_id, sales_token)}
    ac03_order = create_order(sales_token,
                              order_body(customer_id, warehouse_1_id,
                                         [order_line(mat_1_id, "1", "6.00"),
                                          order_line(mat_2_id, "1", "7.00")]),
                              "SMOKE-P3-AT-CREATE-" + SUFFIX, "create AC-03 order")
    ac03_before_version = ac03_order.get("version")
    SWITCH_ENABLED = True
    switch = call("POST", "/api/sales/demo/at-failure", {"enabled": True}, token=admin_token,
                  label="enable AT failure switch")
    check_equal(switch.get("enabled"), True, "AT failure switch must enable")
    status, failure_payload, failure_trace, failure_label = raw_request(
        "POST", "/api/sales/orders/" + str(ac03_order["id"]) + "/confirm", {},
        token=sales_token, idem="SMOKE-P3-AT-CONFIRM-" + SUFFIX,
        label="AC-03 forced failure", traceparent=AC03_TRACE_PARENT)
    check(status in (409, 503), "AC-03 failure returned HTTP " + str(status) + ", expected 409 or 503")
    check(isinstance(failure_payload, dict), "AC-03 failure is not a JSON error envelope")
    validate_trace(failure_payload, failure_label, AC03_TRACE_ID)
    check_equal(failure_payload.get("code"), "DEMO_AT_ROLLBACK", "AC-03 failure code")
    check(failure_payload.get("data") is None, "AC-03 failure must not return data")
    ac03_trace = failure_payload.get("traceId")
    check_equal(ac03_trace, AC03_TRACE_ID, "AC-03 traceId")

    def ac03_rolled_back():
        try:
            order = get_order(ac03_order["id"], sales_token, "poll AC-03 order")
            if order.get("status") != "DRAFT" or order.get("version") != ac03_before_version:
                return False
            for item_id, snapshot in ac03_before.items():
                current = stock_snapshot(item_id, warehouse_1_id, sales_token, validate=False)
                if (current["onHand"] != snapshot["onHand"] or current["reserved"] != snapshot["reserved"]
                        or current["version"] != snapshot["version"]):
                    return False
            if reservations_for("SO-CONFIRM:" + str(ac03_order["id"]), sales_token):
                return False
            if ledgers_for("SO-CONFIRM:" + str(ac03_order["id"]), sales_token):
                return False
            return True
        except SmokeFailure:
            return False

    wait_until(ac03_rolled_back, "AC-03 rollback did not restore order, stock, reservations and ledgers", 120)
    check_equal(db_order_state(ac03_order["id"])[0], "DRAFT", "AC-03 database order status")
    check_equal(db_order_state(ac03_order["id"])[1], ac03_before_version, "AC-03 database order version")
    check_equal(db_int("SELECT COUNT(*) FROM erp_inventory.inv_stock_reservation WHERE request_id='"
                       + sql_text("SO-CONFIRM:" + str(ac03_order["id"])) + "'"), 0,
                "AC-03 must leave no stock reservations")
    check_equal(db_int("SELECT COUNT(*) FROM erp_inventory.inv_stock_ledger WHERE request_id IN ('"
                       + sql_text("SO-CONFIRM:" + str(ac03_order["id"])) + "','"
                       + sql_text("SO-CANCEL:" + str(ac03_order["id"])) + "')"), 0,
                "AC-03 must leave no stock ledgers")
    check_equal(outbox_references("erp_sales", ac03_order["id"], ac03_order["orderNo"]), 0,
                "AC-03 must leave no erp_sales outbox event")
    check_equal(outbox_references("erp_inventory", ac03_order["id"], ac03_order["orderNo"]), 0,
                "AC-03 must leave no erp_inventory outbox event")
    wait_for_log("erp-crm-sales", ac03_trace, "Sales log for the AC-03 traceId")
    wait_for_log("erp-inventory-mes", ac03_trace, "Inventory log for the AC-03 traceId")
    sales_logs = service_logs("erp-crm-sales")
    xid = None
    for line in sales_logs.splitlines():
        if ac03_trace in line and "demo AT rollback triggered" in line:
            match = re.search(r"xid[=:]\s*([^\s,]+)", line)
            if match:
                xid = match.group(1)
                break
    check(xid is not None and xid not in ("", "null", "NULL"),
          "Sales log does not contain a non-empty XID for the AC-03 traceId")
    wait_until(lambda: xid.lower() in service_logs("erp-inventory-mes").lower(),
               "Inventory Seata branch log for the AC-03 XID")
    inventory_logs = service_logs("erp-inventory-mes")
    rollback_lines = [line for line in (inventory_logs + sales_logs + service_logs("seata")).splitlines()
                      if xid.lower() in line.lower() and "rollback" in line.lower()]
    check(len(rollback_lines) > 0,
          "Inventory logs do not show a Seata branch rollback for the AC-03 XID")
    wait_until(lambda: undo_rows("erp_sales", xid) == 0 and undo_rows("erp_inventory", xid) == 0,
               "Seata undo_log rows for the AC-03 XID were not cleaned", 120)
    check_equal(undo_rows("erp_sales", xid), 0, "erp_sales undo_log cleanup for the AC-03 XID")
    check_equal(undo_rows("erp_inventory", xid), 0, "erp_inventory undo_log cleanup for the AC-03 XID")
    failure_stock_after = {item_id: stock_snapshot(item_id, warehouse_1_id, sales_token)
                           for item_id in (mat_1_id, mat_2_id)}
    for item_id, snapshot in ac03_before.items():
        check_equal(failure_stock_after[item_id]["onHand"], snapshot["onHand"],
                    "AC-03 onHand restored for item " + str(item_id))
        check_equal(failure_stock_after[item_id]["reserved"], snapshot["reserved"],
                    "AC-03 reserved restored for item " + str(item_id))
        check_equal(failure_stock_after[item_id]["version"], snapshot["version"],
                    "AC-03 stock version restored for item " + str(item_id))
    ac03_idem_key = "SMOKE-P3-AT-CONFIRM-" + SUFFIX
    ac03_idem_sql = ("SELECT status FROM erp_sales.idempotency_record WHERE user_id="
                     + str(sales_user_id) + " AND operation='SALES_ORDER_CONFIRM' AND idem_key='"
                     + sql_text(ac03_idem_key) + "'")
    wait_until(lambda: db_query(ac03_idem_sql) in ("FAILED", ""),
               "AC-03 idempotency record did not settle into a retryable state", 60)
    ac03_idem_status = db_query(ac03_idem_sql)
    check(ac03_idem_status in ("FAILED", ""),
          "AC-03 failed confirm left the idempotency record in a state that cannot be retried: "
          + repr(ac03_idem_status))
    if ac03_idem_status == "":
        print("[smoke-p3] WARN: the failed AC-03 idempotency record was rolled back; "
              "the retry must recreate and complete it")

    disabled_switch = call("POST", "/api/sales/demo/at-failure", {"enabled": False}, token=admin_token,
                           label="disable AT failure switch")
    SWITCH_ENABLED = disabled_switch.get("enabled") is True
    check_equal(disabled_switch.get("enabled"), False, "AT failure switch must disable")
    read_switch = call("GET", "/api/sales/demo/at-failure", token=admin_token,
                       label="read disabled AT failure switch")
    if read_switch.get("enabled") is True:
        SWITCH_ENABLED = True
    check_equal(read_switch.get("enabled"), False, "AT failure switch must be off before retry")

    retry_key = ac03_idem_key
    retried = order_action(ac03_order["id"], "confirm", sales_token, retry_key, body={},
                           label="retry AC-03 confirm with the same idempotency key")
    check_equal(retried.get("status"), "CONFIRMED", "AC-03 retry status")
    ac03_idem_after = db_query("SELECT status FROM erp_sales.idempotency_record WHERE user_id="
                               + str(sales_user_id) + " AND operation='SALES_ORDER_CONFIRM' AND idem_key='"
                               + sql_text(ac03_idem_key) + "'")
    check_equal(ac03_idem_after, "COMPLETED",
                "AC-03 retry must complete the idempotency record instead of replaying a failure")
    check_equal(retried.get("version"), ac03_before_version + 1, "AC-03 retry version")
    assert_reservation_rows(ac03_order["id"], "SO-CONFIRM:" + str(ac03_order["id"]), sales_token,
                            "RESERVED", ac03_lines)
    check_equal(len(ledgers_for("SO-CONFIRM:" + str(ac03_order["id"]), sales_token, "SALES_RESERVE")), 2,
                "AC-03 retry must create real reserve ledgers")
    retried_cancel = order_action(ac03_order["id"], "cancel", sales_token,
                                  "SMOKE-P3-AT-CANCEL-" + SUFFIX, body={},
                                  label="cancel the AC-03 retry order")
    check_equal(retried_cancel.get("status"), "CANCELLED", "AC-03 retry cancel status")
    assert_reservation_rows(ac03_order["id"], "SO-CONFIRM:" + str(ac03_order["id"]), sales_token,
                            "RELEASED", ac03_lines)
    assert_ledger_rows("SO-CANCEL:" + str(ac03_order["id"]), sales_token, "SALES_RELEASE",
                       {mat_1_id: ("0", "-1"), mat_2_id: ("0", "-1")})
    for item_id, snapshot in ac03_before.items():
        check_stock_snapshot(snapshot, item_id, warehouse_1_id, sales_token,
                             "AC-03 retry cancel stock", on_hand_delta=Decimal("0"),
                             reserved_delta=Decimal("0"))
    check_equal(outbox_references("erp_sales", ac03_order["id"], ac03_order["orderNo"]), 0,
                "AC-03 retry must not create an erp_sales outbox event")
    check_equal(outbox_references("erp_inventory", ac03_order["id"], ac03_order["orderNo"]), 0,
                "AC-03 retry must not create an erp_inventory outbox event")

    trace_order = create_order(sales_token,
                               order_body(customer_id, warehouse_1_id,
                                          [order_line(mat_1_id, "1", "4.00"),
                                           order_line(mat_2_id, "1", "5.00")]),
                               "SMOKE-P3-ORDER-TRACE-CREATE-" + SUFFIX, "create traceparent order")
    trace_confirmed = order_action(trace_order["id"], "confirm", sales_token,
                                   "SMOKE-P3-ORDER-TRACE-CONFIRM-" + SUFFIX, body={},
                                   traceparent=TRACE_PARENT, label="traceparent confirm")
    check_equal(trace_confirmed.get("status"), "CONFIRMED", "traceparent confirm status")
    order_action(trace_order["id"], "cancel", sales_token,
                 "SMOKE-P3-ORDER-TRACE-CANCEL-" + SUFFIX, body={},
                 label="cancel traceparent order")
    wait_for_log("erp-crm-sales", TRACE_ID, "Sales log for the fixed traceparent traceId")
    wait_for_log("erp-inventory-mes", TRACE_ID, "Inventory log for the fixed traceparent traceId")

    internal_body = {"requestId": "SMOKE-P3-INTERNAL-" + SUFFIX, "ownerType": "SALES_ORDER",
                     "ownerId": 999999, "warehouseId": warehouse_1_id,
                     "lines": [{"lineId": 1, "lineNo": 1, "itemId": mat_1_id, "quantity": "1"}]}
    expect_error("POST", "/api/inventory/internal/inventory/reservations", 401,
                 "AUTH_UNAUTHENTICATED", body=internal_body,
                 label="internal reservation without a token")
    expect_error("POST", "/api/inventory/internal/inventory/reservations", 403,
                 "AUTH_FORBIDDEN", body=internal_body, token=tokens["warehouse"],
                 idem="SMOKE-P3-INTERNAL-DENY-" + SUFFIX,
                 label="warehouse token must not call internal reservation")
    forged = ("eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9."
              "eyJpc3MiOiJtb3RvLWVycCIsImF1ZCI6WyJtb3RvLWVycCJdLCJzdWIiOiIxIiwiZXhwIjo5OTk5OTk5OTk5fQ."
              "AAAA")
    expect_error("POST", "/api/inventory/internal/inventory/reservations", 401,
                 "AUTH_UNAUTHENTICATED", body=internal_body,
                 token=forged, label="forged token on internal reservation")
    check_equal(len(reservations_for("SMOKE-P3-INTERNAL-" + SUFFIX, sales_token)), 0,
                "denied internal reservation must not create reservations")

    for key, snapshot in base_stocks.items():
        check_stock_snapshot(snapshot, key[0], key[1], sales_token, "final stock invariant",
                             version_unchanged=False)

    summary_text = ("assertions=" + str(ASSERTIONS) + " direct_orders_created=" + str(ORDERS_CREATED) +
                    " contacts_created=" + str(CONTACTS_CREATED) +
                    " opportunities_created=" + str(OPPORTUNITIES_CREATED) +
                    " follow_ups_created=" + str(FOLLOW_UPS_CREATED) +
                    " ac03_order=" + str(ac03_order["id"]) +
                    " ac03_xid=present" +
                    " fixed_trace=" + TRACE_ID)
    state_lines = [
        "suffix=" + SUFFIX,
        "ac03_order_id=" + str(ac03_order["id"]),
        "ac03_order_no=" + str(ac03_order["orderNo"]),
        "ac03_xid=" + str(xid),
        "ac03_trace_id=" + AC03_TRACE_ID,
        "trace_id=" + TRACE_ID,
        "confirm_order_id=" + str(confirm_order["id"]),
        "insufficient_order_id=" + str(insufficient_order["id"]),
        "convert_order_id=" + str(converted["id"]),
        "concurrent_order_id=" + str(winner["id"]),
    ]
    descriptor = os.open(STATE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
        handle.write("\n".join(state_lines) + "\n")
    descriptor = os.open(SUMMARY, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
        handle.write(summary_text + "\n")
    print("[smoke-p3] " + summary_text)


def main():
    try:
        run()
    except SmokeFailure as error:
        if SWITCH_ENABLED and ADMIN_TOKEN:
            try:
                call("POST", "/api/sales/demo/at-failure", {"enabled": False}, token=ADMIN_TOKEN,
                     label="finally disable AT failure switch")
            except Exception:
                print("[smoke-p3] WARN: could not disable the AT failure switch", file=sys.stderr)
        print("[smoke-p3] assertions-so-far=" + str(ASSERTIONS), file=sys.stderr)
        print("[smoke-p3] ERROR: " + str(error), file=sys.stderr)
        raise SystemExit(1)
    except Exception as error:
        if SWITCH_ENABLED and ADMIN_TOKEN:
            try:
                call("POST", "/api/sales/demo/at-failure", {"enabled": False}, token=ADMIN_TOKEN,
                     label="finally disable AT failure switch")
            except Exception:
                print("[smoke-p3] WARN: could not disable the AT failure switch", file=sys.stderr)
        print("[smoke-p3] assertions-so-far=" + str(ASSERTIONS), file=sys.stderr)
        print("[smoke-p3] ERROR: unexpected " + type(error).__name__, file=sys.stderr)
        raise SystemExit(1)


main()
PY_P3

log "checking application logs for generated passwords and authentication secrets"
if compose logs --no-color 2>&1 | grep -qiE 'using generated security password|generated security password'; then
    fail "application logs contain a generated security password"
fi
if compose logs --no-color 2>&1 | grep -qiE '\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}|Bearer[[:space:]]+eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+|-----BEGIN (RSA |EC )?PRIVATE KEY-----'; then
    fail "application logs contain BCrypt, Bearer JWT or PEM private-key material"
fi
log "  no generated passwords, BCrypt hashes, Bearer JWTs or PEM private keys in logs"

log "checking application and Sentinel datasource log hygiene"
[ -x "$ROOT_DIR/scripts/p6-log-check.sh" ] \
    || fail "scripts/p6-log-check.sh is missing or not executable"
"$ROOT_DIR/scripts/p6-log-check.sh"

log "checking that the JWT private key is mounted only into erp-system"
compose exec -T erp-system sh -c 'test -f /run/secrets/erp-jwt-private.pem' \
    || fail "erp-system does not have the JWT private key mounted" erp-system
for service in erp-gateway erp-crm-sales erp-purchase erp-inventory-mes erp-accounting; do
    if compose exec -T "$service" sh -c 'test -e /run/secrets/erp-jwt-private.pem'; then
        fail "$service must not mount the JWT private key" "$service"
    fi
done
log "  private key is mounted only in erp-system; the other five applications do not have it"

log "checking P4 sales, purchase, accounting recovery and RocketMQ resilience"
[ -x "$ROOT_DIR/scripts/p4-smoke.sh" ] || fail "scripts/p4-smoke.sh is missing or not executable"
"$ROOT_DIR/scripts/p4-smoke.sh"

log "checking P5 production orders, cancellation, stock rollback and dashboard consistency"
[ -x "$ROOT_DIR/scripts/p5-smoke.sh" ] || fail "scripts/p5-smoke.sh is missing or not executable"
"$ROOT_DIR/scripts/p5-smoke.sh"

log "checking RocketMQ with real CLI send and receive"
[ -x "$ROOT_DIR/scripts/rocketmq-smoke.sh" ] || fail "scripts/rocketmq-smoke.sh is missing or not executable"
"$ROOT_DIR/scripts/rocketmq-smoke.sh"

log "checking Seata console page and login API"
assert_loopback_mapping seata-console 8081 127.0.0.1:7091
seata_console_body="$TMP_DIR/seata-console.html"
code="$(http_get "http://127.0.0.1:7091/" "$seata_console_body")"
assert_http_200 "$code" "Seata console page" "$seata_console_body"
grep -qi '<title>Seata</title>' "$seata_console_body" \
    || fail "Seata console did not serve the Seata page"
compose exec -T seata-console sh -s <<'SH' || fail "Seata console login API failed" seata-console
set -eu
base="http://127.0.0.1:8081"
user="${SEATA_CONSOLE_USERNAME:?SEATA_CONSOLE_USERNAME is required}"
password="${SEATA_CONSOLE_PASSWORD:?SEATA_CONSOLE_PASSWORD is required}"
request="$(mktemp)"
response="$(mktemp)"
trap 'rm -f "$request" "$response"' EXIT
json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}
printf '{"username":"%s","password":"%s"}' \
    "$(json_escape "$user")" "$(json_escape "$password")" > "$request"
code="$(curl -sS -o "$response" -w '%{http_code}' \
    -X POST -H 'Content-Type: application/json' \
    --data-binary "@$request" "$base/api/v1/auth/login")"
[ "$code" = "200" ] || exit 1
grep -q '"success":true' "$response" || exit 1
grep -q '"code":"200"' "$response" || exit 1
printf 'seata-console-login=ok\n'
SH

log "checking Sentinel dashboard authentication and six registered applications"
[ -x "$ROOT_DIR/scripts/sentinel-smoke.sh" ] || fail "scripts/sentinel-smoke.sh is missing or not executable"
EXPECTED_SENTINEL_APPS="erp-gateway,erp-system,erp-crm-sales,erp-purchase,erp-inventory-mes,erp-accounting" \
    "$ROOT_DIR/scripts/sentinel-smoke.sh"

log "checking P6 integrity, real Sentinel acceptance and six-service recovery"
[ -x "$ROOT_DIR/scripts/p6-smoke.sh" ] || fail "scripts/p6-smoke.sh is missing or not executable"
"$ROOT_DIR/scripts/p6-smoke.sh"

log "checking console and internal port convergence"
assert_loopback_mapping nacos 8080 127.0.0.1:8848
assert_loopback_mapping seata-console 8081 127.0.0.1:7091
assert_loopback_mapping sentinel 8858 127.0.0.1:8858
assert_not_published mysql 3306
assert_not_published redis 6379
assert_not_published seata 8091
assert_not_published rocketmq-nameserver 9876
assert_not_published rocketmq-broker 10911
assert_not_published rocketmq-proxy 8080
assert_not_published rocketmq-proxy 8081
for address in "${ADDRESSES[@]}"; do
    for port in 8848 7091 8858 8081 8082 8083 8084 8085; do
        code="$(curl --noproxy '*' -sS --connect-timeout 1 --max-time 2 \
            -o /dev/null -w '%{http_code}' "http://$address:$port/" 2>/dev/null || true)"
        case "$code" in
            ""|"000") ;;
            *) fail "port $port must not be reachable through $address (HTTP $code)" ;;
        esac
    done
done
log "  consoles are loopback-only and internal ports are not published"

log "checking published frontend and gateway bindings"
for port in 5173 8080; do
    listeners="$(ss -ltn "sport = :$port")"
    printf '%s\n' "$listeners" | grep -q '192\.168\.1\.20:'"$port" \
        || fail "port $port is not bound to 192.168.1.20"
    printf '%s\n' "$listeners" | grep -q '10\.13\.13\.5:'"$port" \
        || fail "port $port is not bound to 10.13.13.5"
    if printf '%s\n' "$listeners" | awk 'NR > 1 {print $4}' | grep -qxE '(0\.0\.0\.0|\*|\[::\]):'"$port"; then
        fail "port $port must not listen on a wildcard address"
    fi
done
log "  frontend 5173 and gateway 8080 listen only on the two VM addresses"

log "checking final 16 container health and restored P6 terminal state"
for service in mysql redis nacos seata seata-console rocketmq-nameserver rocketmq-broker rocketmq-proxy \
    sentinel erp-gateway erp-system erp-crm-sales erp-purchase erp-inventory-mes erp-accounting erp-frontend; do
    container="$(compose ps -q "$service" | head -n 1)"
    [ -n "$container" ] || fail "container $service is not running at the end of the smoke run" "$service"
    health="$(docker inspect --format \
        '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container" 2>/dev/null || true)"
    [ "$health" = "healthy" ] || fail "container $service is $health at the end of the smoke run" "$service"
done
running_count="$(compose ps --status running --services | grep -c . || true)"
[ "$running_count" = "16" ] || fail "expected 16 running project services, found ${running_count:-0}"
log "  16 containers are running and healthy"
"$ROOT_DIR/scripts/p6-state-check.sh"
"$ROOT_DIR/scripts/p6-log-check.sh"

p2_summary="$(cat "$SMOKE_P2_SUMMARY" 2>/dev/null || true)"
p3_summary="$(cat "$SMOKE_P3_SUMMARY" 2>/dev/null || true)"
p4_summary="$(cat "$SMOKE_P4_SUMMARY" 2>/dev/null || true)"
p5_summary="$(cat "$SMOKE_P5_SUMMARY" 2>/dev/null || true)"
p6_summary="$(cat "$SMOKE_P6_SUMMARY" 2>/dev/null || true)"
cat <<EOF
MotoERP smoke passed:
  frontend     http://$PRIMARY_ADDRESS:5173, http://$SECONDARY_ADDRESS:5173
  gateway      http://$PRIMARY_ADDRESS:8080, http://$SECONDARY_ADDRESS:8080
  Nginx        /api/health and /api proxy verified on both addresses
  CORS         both frontend origins allowed; strict rejection verified
  Nacos        7 configs and 2 Sentinel JSON rules readable; 6 applications registered in erp-local/MOTO_ERP
  MySQL        $mysql_version with 7 schemas
  P2           ${p2_summary:-not-run}
  P3           ${p3_summary:-not-run}
  P4           ${p4_summary:-not-run}
  P5           ${p5_summary:-not-run}
  P6           ${p6_summary:-not-run}
  RocketMQ     real CLI send/receive and Proxy checks passed
  Seata        console page and login API passed on 127.0.0.1:7091
  Sentinel     real login/session/app API passed; six services visible
  Ports        consoles loopback-only; internal ports not published
  Containers   16 running and healthy; Sales slow-query-delay-ms restored to 0
EOF
