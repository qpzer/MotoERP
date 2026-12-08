#!/bin/bash
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
ENV_FILE="$COMPOSE_DIR/.env"
EXPECTED_MYSQL_DIGEST="sha256:1f2ca53a9e94ff9f1f313099fa7dc7fb2f72e180ca5b2ef83574031e451bbbf1"

failures=0
warnings=0

ok() { printf '[ ok ] %s\n' "$*"; }
warn() { printf '[warn] %s\n' "$*"; warnings=$((warnings + 1)); }
fail() { printf '[fail] %s\n' "$*" >&2; failures=$((failures + 1)); }

require_file() {
    if [ -f "$1" ]; then ok "file exists: ${1#"$ROOT_DIR"/}"; else fail "missing file: ${1#"$ROOT_DIR"/}"; fi
}

verify_sha256() {
    local file="$1"
    local dir base
    dir="$(dirname "$file")"
    base="$(basename "$file")"
    if [ ! -f "$file" ] || [ ! -f "$file.sha256" ]; then
        fail "cannot verify sha256 without $base and $base.sha256"
        return
    fi
    if (cd "$dir" && sha256sum -c "$base.sha256" >/dev/null 2>&1); then
        ok "sha256 verified: ${file#"$ROOT_DIR"/}"
    else
        fail "sha256 mismatch: ${file#"$ROOT_DIR"/}"
    fi
}

echo "== host baseline =="
. /etc/os-release 2>/dev/null || true
if [ "${ID:-}" = "ubuntu" ] && [ "${VERSION_ID:-}" = "24.04" ]; then
    ok "Ubuntu 24.04"
else
    warn "expected Ubuntu 24.04, detected ${PRETTY_NAME:-unknown}"
fi

arch="$(uname -m)"
[ "$arch" = "x86_64" ] && ok "architecture x86_64" || warn "expected x86_64, detected $arch"
cpus="$(nproc)"
[ "$cpus" -ge 4 ] && ok "CPU count $cpus" || warn "CPU count $cpus is below the 4 vCPU baseline"
mem_kib="$(awk '/MemTotal/ {print $2}' /proc/meminfo)"
mem_gib=$((mem_kib / 1024 / 1024))
[ "$mem_gib" -ge 7 ] && ok "memory ${mem_gib} GiB" || warn "memory ${mem_gib} GiB is below the 8 GiB baseline"
swap_kib="$(awk '/SwapTotal/ {print $2}' /proc/meminfo)"
[ "$swap_kib" -gt 0 ] && ok "swap configured" || warn "swap is not configured"
avail_kib="$(df -Pk / | awk 'NR==2 {print $4}')"
avail_gib=$((avail_kib / 1024 / 1024))
[ "$avail_gib" -ge 5 ] && ok "root filesystem free ${avail_gib} GiB" || fail "root filesystem free ${avail_gib} GiB is below 5 GiB"

echo "== network and time =="
if ip -brief addr show | grep -q '192\.168\.1\.20/'; then ok "192.168.1.20 is present"; else fail "192.168.1.20 is missing"; fi
if ip -brief addr show | grep -q '10\.13\.13\.5/'; then ok "10.13.13.5 is present"; else fail "10.13.13.5 is missing"; fi
if command -v timedatectl >/dev/null && [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = "yes" ]; then
    ok "system clock is NTP synchronized"
else
    warn "could not confirm NTP synchronization"
fi

echo "== docker =="
if docker info >/dev/null 2>&1; then ok "Docker daemon is reachable"; else fail "Docker daemon is not reachable"; fi
if docker compose version >/dev/null 2>&1; then ok "Docker Compose is available"; else fail "Docker Compose is not available"; fi

if docker image inspect mysql:9.7.4 >/dev/null 2>&1; then
    image_arch="$(docker image inspect --format '{{.Architecture}}' mysql:9.7.4)"
    image_digest="$(docker image inspect --format '{{index .RepoDigests 0}}' mysql:9.7.4 2>/dev/null | sed 's/^.*@//')"
    [ "$image_arch" = "amd64" ] && ok "mysql:9.7.4 architecture amd64" || fail "mysql:9.7.4 architecture is $image_arch"
    if [ "$image_digest" = "$EXPECTED_MYSQL_DIGEST" ]; then
        ok "mysql:9.7.4 digest matches the recorded baseline"
    else
        fail "mysql:9.7.4 digest differs from the recorded baseline: ${image_digest:-unknown}"
    fi
else
    fail "mysql:9.7.4 image is not present locally"
fi
for image in redis:8.2.2 nacos/nacos-server:v3.1.1 apache/seata-server:2.5.0 apache/seata-naming-server:2.5.0; do
    if docker image inspect "$image" >/dev/null 2>&1; then
        ok "image present: $image"
    else
        warn "image not present yet (Compose may pull it): $image"
    fi
done

echo "== ports and existing state =="
for port in 5173 8080; do
    if ss -ltn "sport = :$port" | grep -q LISTEN; then
        warn "host port $port is already listening"
    else
        ok "host port $port is free"
    fi
done
if ss -ltn 'sport = :3306' | grep -q LISTEN; then
    warn "host port 3306 is already listening (not published by this Compose file; verify it belongs to another project)"
fi
for volume in moto-erp-mysql-data moto-erp-redis-data moto-erp-seata-logs moto-erp-seata-console-logs; do
    if docker volume inspect "$volume" >/dev/null 2>&1; then
        warn "named volume $volume already exists; first-run initialization is skipped"
    else
        ok "named volume $volume does not exist yet"
    fi
done

echo "== deployment files =="
require_file "$COMPOSE_DIR/docker-compose.yml"
require_file "$COMPOSE_DIR/mysql-nacos-seata.compose.yml"
require_file "$COMPOSE_DIR/.env.example"
require_file "$ROOT_DIR/deploy/mysql/conf/moto-erp.cnf"
require_file "$ROOT_DIR/deploy/mysql/init/01-schemas.sql"
require_file "$ROOT_DIR/deploy/mysql/init/02-accounts.sh"
require_file "$ROOT_DIR/deploy/mysql/init/03-nacos-schema.sh"
require_file "$ROOT_DIR/deploy/mysql/init/04-seata-schema.sh"
require_file "$ROOT_DIR/deploy/mysql/checks/integrity.sql"
require_file "$ROOT_DIR/scripts/p6-integrity-smoke.sh"
require_file "$ROOT_DIR/scripts/reset-demo.sh"
require_file "$ROOT_DIR/deploy/nacos/init/mysql-schema.sql"
require_file "$ROOT_DIR/deploy/nacos/init/bootstrap.sh"
require_file "$ROOT_DIR/deploy/seata/init/mysql.sql"
require_file "$ROOT_DIR/deploy/seata/init/vgroup-mapping.sql"
require_file "$ROOT_DIR/deploy/seata/conf/application.yml"
require_file "$ROOT_DIR/deploy/seata/conf/console-application.yml"
require_file "$ROOT_DIR/deploy/seata/lib/mysql-connector-j-9.7.0.jar"
require_file "$ROOT_DIR/deploy/seata/lib/mysql-connector-j-9.7.0.jar.sha256"
require_file "$ROOT_DIR/deploy/sentinel/sentinel-dashboard-1.8.9.jar"
require_file "$ROOT_DIR/deploy/sentinel/sentinel-dashboard-1.8.9.jar.sha256"
require_file "$ROOT_DIR/deploy/sentinel/Dockerfile"
require_file "$ROOT_DIR/deploy/sentinel/docker-entrypoint.sh"
require_file "$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem"
require_file "$ROOT_DIR/deploy/security/keys/erp-jwt-public.pem"
command -v openssl >/dev/null || fail "openssl is required to verify the JWT RSA key pair"
if [ -f "$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem" ] && [ -f "$ROOT_DIR/deploy/security/keys/erp-jwt-public.pem" ]; then
    private_mode="$(stat -c '%a' "$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem")"
    [ "$private_mode" = "600" ] && ok "JWT private key permissions are 600" \
        || fail "JWT private key permissions must be 600, found $private_mode"
    openssl pkey -pubin -in "$ROOT_DIR/deploy/security/keys/erp-jwt-public.pem" -noout 2>/dev/null \
        || fail "JWT public key is invalid"
    openssl pkey -in "$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem" -noout -check 2>/dev/null \
        || fail "JWT private key is invalid"
    if cmp -s <(openssl pkey -in "$ROOT_DIR/deploy/security/keys/erp-jwt-private.pem" -pubout 2>/dev/null) \
        "$ROOT_DIR/deploy/security/keys/erp-jwt-public.pem"; then
        ok "JWT RSA key pair is valid and matching"
    else
        fail "JWT private/public key files do not match"
    fi
fi

command -v sha256sum >/dev/null || fail "sha256sum is required to verify vendor jars"
verify_sha256 "$ROOT_DIR/deploy/seata/lib/mysql-connector-j-9.7.0.jar"
verify_sha256 "$ROOT_DIR/deploy/sentinel/sentinel-dashboard-1.8.9.jar"

if [ -f "$ENV_FILE" ]; then
    ok "deploy/compose/.env exists"
    mode="$(stat -c '%a' "$ENV_FILE")"
    if [ $((8#$mode & 8#077)) -ne 0 ]; then
        warn "deploy/compose/.env permissions are $mode; 600 is recommended"
    else
        ok "deploy/compose/.env permissions are $mode"
    fi
else
    fail "deploy/compose/.env is missing; copy .env.example and fill every secret"
fi

echo "== compose service limits =="
command -v python3 >/dev/null || fail "python3 is required to inspect the rendered Compose configuration"
if ! compose_json="$(docker compose --env-file "$ENV_FILE" -p moto-erp \
    -f "$COMPOSE_DIR/docker-compose.yml" config --format json 2>/dev/null)"; then
    fail "could not render the Compose configuration; check .env and the compose fragments"
fi
if ! compose_issues="$(printf '%s' "$compose_json" | python3 -c '
import json
import sys

data = json.load(sys.stdin)
services = data.get("services") or {}
if not services:
    print("no services in rendered Compose configuration")
    raise SystemExit(0)
for name in sorted(services):
    service = services[name]
    logging = service.get("logging") or {}
    options = logging.get("options") or {}
    problems = []
    if not logging.get("driver"):
        problems.append("logging.driver")
    if not options.get("max-size"):
        problems.append("logging.options.max-size")
    if not options.get("max-file"):
        problems.append("logging.options.max-file")
    if not service.get("mem_limit"):
        problems.append("mem_limit")
    if not service.get("cpus"):
        problems.append("cpus")
    if not service.get("healthcheck"):
        problems.append("healthcheck")
    if problems:
        print(name + ": missing " + ", ".join(problems))
')"; then
    fail "could not inspect the rendered Compose configuration"
fi
if [ -n "$compose_issues" ]; then
    while IFS= read -r issue; do
        [ -n "$issue" ] && fail "compose resource/log/health gap: $issue"
    done <<<"$compose_issues"
else
    ok "all compose services define log rotation, memory/CPU limits and healthchecks"
fi

if git -C "$ROOT_DIR" config user.name >/dev/null && git -C "$ROOT_DIR" config user.email >/dev/null; then
    ok "Git author is configured"
else
    warn "Git author is not configured"
fi

echo
if [ "$failures" -ne 0 ]; then
    echo "Preflight failed with $failures failure(s) and $warnings warning(s)."
    exit 1
fi
echo "Preflight passed with $warnings warning(s)."
