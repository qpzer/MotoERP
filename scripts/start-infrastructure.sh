#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/mysql-nacos-seata.compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

log() {
    printf '[start-infrastructure] %s\n' "$*"
}

fail() {
    printf '[start-infrastructure] ERROR: %s\n' "$*" >&2
    exit 1
}

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE; copy .env.example and fill every secret"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"

set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

required_vars=(
    MYSQL_ROOT_PASSWORD
    MYSQL_SYSTEM_PASSWORD
    MYSQL_SALES_PASSWORD
    MYSQL_PURCHASE_PASSWORD
    MYSQL_INVENTORY_PASSWORD
    MYSQL_ACCOUNTING_PASSWORD
    MYSQL_NACOS_PASSWORD
    MYSQL_SEATA_PASSWORD
    REDIS_PASSWORD
    NACOS_AUTH_TOKEN
    NACOS_AUTH_IDENTITY_KEY
    NACOS_AUTH_IDENTITY_VALUE
    NACOS_ADMIN_PASSWORD
    SEATA_CONSOLE_PASSWORD
    SEATA_CONSOLE_SECRET
    SENTINEL_DASHBOARD_USERNAME
    SENTINEL_DASHBOARD_PASSWORD
    ERP_DEMO_ADMIN_PASSWORD
    ERP_DEMO_SALES_PASSWORD
    ERP_DEMO_PURCHASE_PASSWORD
    ERP_DEMO_WAREHOUSE_PASSWORD
    ERP_DEMO_PRODUCTION_PASSWORD
    ERP_DEMO_FINANCE_PASSWORD
)
for var in "${required_vars[@]}"; do
    value="${!var:-}"
    [ -n "$value" ] || fail "$var is empty in $ENV_FILE"
    case "$value" in
        replace-with*) fail "$var still contains a .env.example placeholder" ;;
    esac
done

[ "$SENTINEL_DASHBOARD_PASSWORD" != "sentinel" ] \
    || fail "SENTINEL_DASHBOARD_PASSWORD must not use the Sentinel default"

token_bytes="$(printf '%s' "$NACOS_AUTH_TOKEN" | base64 -d 2>/dev/null | wc -c)"
[ "$token_bytes" -ge 32 ] || fail "NACOS_AUTH_TOKEN must decode to at least 32 bytes"
[ "${#SEATA_CONSOLE_SECRET}" -ge 32 ] || fail "SEATA_CONSOLE_SECRET must be at least 32 characters"

verify_sha256() {
    local file="$1"
    local dir base
    dir="$(dirname "$file")"
    base="$(basename "$file")"
    [ -f "$file" ] && [ -f "$file.sha256" ] \
        || fail "cannot verify sha256 without $base and $base.sha256"
    (cd "$dir" && sha256sum -c "$base.sha256" >/dev/null 2>&1) \
        || fail "sha256 mismatch: $base"
    log "sha256 verified: $base"
}

command -v sha256sum >/dev/null || fail "sha256sum is required to verify vendor jars"
verify_sha256 "$ROOT_DIR/deploy/seata/lib/mysql-connector-j-9.7.0.jar"
verify_sha256 "$ROOT_DIR/deploy/sentinel/sentinel-dashboard-1.8.9.jar"

compose config --quiet || fail "Compose configuration is invalid"

wait_healthy() {
    local service="$1"
    local timeout_seconds="${2:-180}"
    local elapsed=0
    local cid status
    while [ "$elapsed" -lt "$timeout_seconds" ]; do
        cid="$(compose ps -q "$service" 2>/dev/null || true)"
        if [ -n "$cid" ]; then
            status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid" 2>/dev/null || true)"
            if [ "$status" = "healthy" ]; then
                log "$service is healthy"
                return 0
            fi
            if [ "$status" = "unhealthy" ] || [ "$status" = "exited" ] || [ "$status" = "dead" ]; then
                compose ps >&2 || true
                compose logs --tail=120 "$service" >&2 || true
                fail "$service became $status"
            fi
        fi
        sleep 2
        elapsed=$((elapsed + 2))
    done
    compose ps >&2 || true
    compose logs --tail=120 "$service" >&2 || true
    fail "$service did not become healthy within ${timeout_seconds}s"
}

log "starting MySQL 9.7.4 and Redis"
compose up -d mysql redis
wait_healthy mysql 240
wait_healthy redis 120

mysql_version="$(compose exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e "SELECT VERSION()"')"
case "$mysql_version" in
    9.7.4*) log "MySQL version $mysql_version" ;;
    *) fail "expected MySQL 9.7.4, got $mysql_version" ;;
esac

schema_count="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting','erp_nacos','erp_seata')"
SH
)"
[ "$schema_count" = "7" ] || fail "expected 7 schemas, found $schema_count"
log "all 7 schemas exist"
compose exec -T mysql sh /docker-entrypoint-initdb.d/02-accounts.sh \
    || fail "could not reconcile schema-scoped database privileges"
log "schema accounts are restricted to their own migration and DML privileges"

nacos_table_count="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='erp_nacos' AND table_name IN ('config_info','config_info_gray','config_tags_relation','group_capacity','his_config_info','tenant_capacity','tenant_info','users','roles','permissions')"
SH
)"
[ "$nacos_table_count" = "10" ] || fail "expected 10 Nacos tables, found $nacos_table_count"
log "Nacos 3.1.1 official tables exist"

seata_table_count="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='erp_seata' AND table_name IN ('global_table','branch_table','lock_table','distributed_lock','vgroup_table')"
SH
)"
[ "$seata_table_count" = "5" ] || fail "expected 5 Seata tables, found $seata_table_count"
log "Seata 2.5.0 official tables exist"

distributed_lock_rows="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM erp_seata.distributed_lock WHERE lock_key IN ('AsyncCommitting','RetryCommitting','RetryRollbacking','TxTimeoutCheck')"
SH
)"
[ "$distributed_lock_rows" = "4" ] || fail "expected 4 distributed_lock seed rows, found $distributed_lock_rows"
log "Seata distributed_lock seed rows exist"

vgroup_mapping="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM erp_seata.vgroup_table WHERE vGroup='moto-erp-tx-group' AND namespace='erp-local' AND cluster='default'"
SH
)"
[ "$vgroup_mapping" = "1" ] || fail "Seata vgroup mapping moto-erp-tx-group -> default is missing"
log "Seata vgroup mapping moto-erp-tx-group -> default exists"

compose exec -T mysql sh -s <<'SH'
set -e
check_account() {
    user="$1"; pass="$2"; expected="$3"
    visible="$(MYSQL_PWD="$pass" mysql -h 127.0.0.1 -u "$user" -N -B -e 'SHOW DATABASES' | grep '^erp' | sort | tr '\n' ' ')"
    [ "$visible" = "$expected " ] || {
        printf '%s sees unexpected schemas: %s\n' "$user" "$visible" >&2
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
SH
log "schema-scoped application accounts can see only their own schemas"

remote_root="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM mysql.user WHERE user='root' AND host <> 'localhost'"
SH
)"
[ "$remote_root" = "0" ] || fail "a remote root account still exists in MySQL"
log "MySQL root is local-only"

log "restarting MySQL to verify the new named volume persists"
compose restart mysql >/dev/null
wait_healthy mysql 180
mysql_version="$(compose exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e "SELECT VERSION()"')"
case "$mysql_version" in
    9.7.4*) log "MySQL still $mysql_version after restart" ;;
    *) fail "MySQL version changed after restart: $mysql_version" ;;
esac
schema_count="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name IN ('erp_system','erp_sales','erp_purchase','erp_inventory','erp_accounting','erp_nacos','erp_seata')"
SH
)"
[ "$schema_count" = "7" ] || fail "schemas did not persist across MySQL restart"
log "MySQL persistence verified"

log "starting Nacos 3.1.1"
compose up -d nacos
wait_healthy nacos 240
compose exec -T nacos bash /opt/moto-erp/bootstrap-nacos.sh

log "restarting Nacos to verify namespace/config persistence"
compose restart nacos >/dev/null
wait_healthy nacos 240
compose exec -T nacos bash -s <<'SH'
set -euo pipefail
identity_header="$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE"
namespace_check="$(curl -sS -H "$identity_header" \
    'http://127.0.0.1:8848/nacos/v3/admin/core/namespace/check?namespaceId=erp-local')"
printf '%s' "$namespace_check" | grep -q '"data":[[:space:]]*1'
config_read="$(curl -sS -H "$identity_header" --get \
    'http://127.0.0.1:8848/nacos/v3/admin/cs/config' \
    --data-urlencode 'dataId=moto-erp-common.yaml' \
    --data-urlencode 'groupName=MOTO_ERP' \
    --data-urlencode 'namespaceId=erp-local')"
printf '%s' "$config_read" | grep -q '"code":[[:space:]]*0'
printf '%s' "$config_read" | grep -q 'environment: local'
SH
log "Nacos namespace and configuration survived restart"

log "starting Seata 2.5.0"
compose up -d seata
wait_healthy seata 240

seata_tables="$(compose exec -T mysql sh -s <<'SH'
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot -N -B -e \
"SELECT GROUP_CONCAT(table_name ORDER BY table_name) FROM information_schema.tables WHERE table_schema='erp_seata'"
SH
)"
log "Seata schema tables: $seata_tables"
for table in global_table branch_table lock_table distributed_lock vgroup_table; do
    printf '%s' "$seata_tables" | grep -q "$table" || fail "Seata table missing: $table"
done

seata_jdbc="$(compose exec -T seata sh -c 'ls -1 /seata-server/libs 2>/dev/null | grep -i mysql || true')"
log "Seata JDBC jars: ${seata_jdbc:-none found}"
printf '%s' "$seata_jdbc" | grep -q 'mysql-connector-j-9.7.0.jar' \
    || fail "Seata is not using the supplied MySQL Connector/J 9.7.0 jar"

seata_logs="$(compose logs --no-color --tail=300 seata 2>&1 || true)"
printf '%s' "$seata_logs" | grep -qiE 'mysql|db store|store mode.*db|druid' \
    || log "warning: could not find a DB marker in recent Seata logs"

log "verifying Seata registration in Nacos namespace erp-local"
registered=0
for _ in $(seq 1 30); do
    service_list="$(compose exec -T nacos bash -s <<'SH'
set -euo pipefail
curl -sS -H "$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE" --get \
  'http://127.0.0.1:8848/nacos/v3/admin/ns/service/list' \
  --data-urlencode 'namespaceId=erp-local' \
  --data-urlencode 'groupNameParam=MOTO_ERP' \
  --data-urlencode 'serviceNameParam=seata-server' \
  --data-urlencode 'pageNo=1' \
  --data-urlencode 'pageSize=10' \
  --data-urlencode 'withInstances=true'
SH
)"
    if printf '%s' "$service_list" | grep -q 'seata-server'; then
        registered=1
        break
    fi
    sleep 2
done
[ "$registered" = "1" ] || fail "Seata did not register as seata-server in Nacos namespace erp-local"
log "Seata is registered in Nacos namespace erp-local, group MOTO_ERP"

log "starting Seata 2.5.0 console (official seata-naming-server image)"
compose up -d seata-console
wait_healthy seata-console 180
console_code="$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:7091/ || true)"
case "$console_code" in
    200|302) log "Seata console responds on http://127.0.0.1:7091" ;;
    *) fail "Seata console did not respond on 127.0.0.1:7091 (HTTP ${console_code:-none})" ;;
esac

compose ps

cat <<'EOF'
Infrastructure is running:
  MySQL    container mysql, internal 3306, named volume moto-erp-mysql-data
  Redis    container redis, internal 6379, named volume moto-erp-redis-data
  Nacos    console http://127.0.0.1:8848 (container 8080), server 8848 internal
  Seata    TC 8091 internal; console http://127.0.0.1:7091 (seata-console)
EOF
