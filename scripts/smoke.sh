#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"
TMP_DIR="$(mktemp -d)"
ADDRESSES=(192.168.1.2 10.13.13.5)
PRIMARY_ADDRESS=192.168.1.2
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

db_scalar() {
    local sql="$1"
    compose exec -T mysql sh -c \
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e "$1"' \
        sh "$sql"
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
command -v ss >/dev/null || fail "ss is required"

for service in mysql redis nacos seata seata-console rocketmq-nameserver rocketmq-broker rocketmq-proxy \
    sentinel erp-gateway erp-system erp-crm-sales erp-purchase erp-inventory-mes erp-accounting erp-frontend; do
    compose ps --status running --services | grep -qx "$service" \
        || fail "container $service is not running; run scripts/start.sh first" "$service"
done

host_addresses="$(ip -brief -4 addr show)"
grep -q '192\.168\.1\.2/' <<<"$host_addresses" || fail "192.168.1.2 is not present on this host"
grep -q '10\.13\.13\.5/' <<<"$host_addresses" || fail "10.13.13.5 is not present on this host"

log "checking frontend, Nginx /api/health and gateway readiness on both addresses"
for address in "${ADDRESSES[@]}"; do
    front_body="$TMP_DIR/frontend-$address.html"
    code="$(http_get "http://$address:5173/" "$front_body")"
    assert_http_200 "$code" "frontend http://$address:5173/" "$front_body"
    grep -q 'MotoERP' "$front_body" || fail "frontend http://$address:5173/ did not serve the MotoERP page"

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

log "checking that unauthenticated business requests are denied with HTTP 403"
for address in "${ADDRESSES[@]}"; do
    for path in /api/system/does-not-exist /api/sales/does-not-exist /api/system/actuator/info; do
        deny_body="$TMP_DIR/deny-$(printf '%s' "$address$path" | tr -c 'A-Za-z0-9' '_').txt"
        code="$(http_get "http://$address:8080$path" "$deny_body")"
        [ "$code" = "403" ] || fail "gateway $path via $address returned HTTP $code, expected 403"
    done
    nginx_deny_body="$TMP_DIR/nginx-deny-$address.txt"
    code="$(http_get "http://$address:5173/api/system/does-not-exist" "$nginx_deny_body")"
    [ "$code" = "403" ] || fail "Nginx /api business request via $address returned HTTP $code, expected 403"
done
log "  business paths return 403 while health endpoints stay 200"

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

sales_tables="$(db_scalar "SELECT GROUP_CONCAT(table_name ORDER BY table_name) FROM information_schema.tables WHERE table_schema='erp_sales'")"
inventory_tables="$(db_scalar "SELECT GROUP_CONCAT(table_name ORDER BY table_name) FROM information_schema.tables WHERE table_schema='erp_inventory'")"
for table in flyway_schema_history undo_log; do
    printf '%s' ",$sales_tables," | grep -q ",$table," \
        || fail "erp_sales is missing $table, found '$sales_tables'" mysql
done
for table in flyway_schema_history inbox_message undo_log; do
    printf '%s' ",$inventory_tables," | grep -q ",$table," \
        || fail "erp_inventory is missing $table, found '$inventory_tables'" mysql
done
log "  erp_sales tables: $sales_tables"
log "  erp_inventory tables: $inventory_tables"
p1_tables="$(db_scalar "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting') AND LOWER(table_name) REGEXP '^p1_'")"
[ "$p1_tables" = "0" ] || fail "found $p1_tables residual P1 business tables" mysql
p1_history="$(db_scalar "SELECT COUNT(*) FROM (SELECT script FROM erp_system.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_sales.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_purchase.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_inventory.flyway_schema_history WHERE LOWER(script) LIKE '%p1%' UNION ALL SELECT script FROM erp_accounting.flyway_schema_history WHERE LOWER(script) LIKE '%p1%') p1_history")"
[ "$p1_history" = "0" ] || fail "found $p1_history residual P1 Flyway migrations" mysql
fk_count="$(db_scalar "SELECT COUNT(*) FROM information_schema.table_constraints WHERE constraint_type='FOREIGN KEY' AND constraint_schema IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting','erp_nacos','erp_seata')")"
[ "$fk_count" = "0" ] || fail "found $fk_count physical foreign keys in project schemas" mysql
log "  no P1 tables/history and no physical foreign keys"

log "checking application logs for generated security passwords"
if compose logs --no-color 2>&1 | grep -qiE 'using generated security password|generated security password'; then
    fail "application logs contain a generated security password"
fi
log "  no default generated security password in logs"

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
    printf '%s\n' "$listeners" | grep -q '192\.168\.1\.2:'"$port" \
        || fail "port $port is not bound to 192.168.1.2"
    printf '%s\n' "$listeners" | grep -q '10\.13\.13\.5:'"$port" \
        || fail "port $port is not bound to 10.13.13.5"
    if printf '%s\n' "$listeners" | awk 'NR > 1 {print $4}' | grep -qxE '(0\.0\.0\.0|\*|\[::\]):'"$port"; then
        fail "port $port must not listen on a wildcard address"
    fi
done
log "  frontend 5173 and gateway 8080 listen only on the two VM addresses"

cat <<EOF
MotoERP infrastructure smoke passed:
  frontend     http://$PRIMARY_ADDRESS:5173, http://$SECONDARY_ADDRESS:5173
  gateway      http://$PRIMARY_ADDRESS:8080, http://$SECONDARY_ADDRESS:8080
  Nginx        /api/health and /api proxy verified on both addresses
  CORS         both frontend origins allowed; strict rejection verified
  Nacos        7 configs readable, 6 applications registered in erp-local/MOTO_ERP
  MySQL        $mysql_version with 7 schemas
  RocketMQ     real CLI send/receive and Proxy checks passed
  Seata        console page and login API passed on 127.0.0.1:7091
  Sentinel     real login/session/app API passed; six services visible
  Ports        consoles loopback-only; internal ports not published
EOF
