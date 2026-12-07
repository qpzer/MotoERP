#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
ENV_FILE="$COMPOSE_DIR/.env"
PROJECT="moto-erp"

MAVEN_TIMEOUT="${ERP_MAVEN_TIMEOUT:-1800}"
MAVEN_MODE="${ERP_MAVEN_MODE:-package}"
IMAGE_BUILD_TIMEOUT="${ERP_IMAGE_BUILD_TIMEOUT:-1800}"
BUILDKIT_TIMEOUT="${ERP_BUILDKIT_TIMEOUT:-600}"
INFRA_TIMEOUT="${ERP_INFRA_TIMEOUT:-1800}"
COMPOSE_UP_TIMEOUT="${ERP_COMPOSE_UP_TIMEOUT:-300}"
COMPOSE_PARALLEL_LIMIT="${ERP_COMPOSE_PARALLEL_LIMIT:-1}"
APP_HEALTH_TIMEOUT="${ERP_APP_HEALTH_TIMEOUT:-420}"
MIDDLEWARE_HEALTH_TIMEOUT="${ERP_MIDDLEWARE_HEALTH_TIMEOUT:-240}"

APP_SERVICES=(
    erp-gateway
    erp-system
    erp-crm-sales
    erp-purchase
    erp-inventory-mes
    erp-accounting
    erp-frontend
)
MIDDLEWARE_SERVICES=(
    rocketmq-nameserver
    rocketmq-broker
    rocketmq-proxy
    sentinel
)

log() { printf '[start] %s\n' "$*"; }
warn() { printf '[start] WARN: %s\n' "$*" >&2; }

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

compose_timed() {
    local seconds="$1"
    shift
    COMPOSE_PARALLEL_LIMIT="$COMPOSE_PARALLEL_LIMIT" \
        timeout "$seconds" docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

fail() {
    local service="${2:-}"
    printf '[start] ERROR: %s\n' "$1" >&2
    if [ -n "$service" ]; then
        printf '[start] inspect: docker compose --env-file %s -p %s -f %s logs --tail=200 %s\n' \
            "$ENV_FILE" "$PROJECT" "$COMPOSE_FILE" "$service" >&2
    fi
    exit 1
}

run_timed() {
    local seconds="$1"
    shift
    timeout "$seconds" "$@"
}

wait_for_service() {
    local service="$1"
    local timeout_seconds="${2:-$APP_HEALTH_TIMEOUT}"
    local allow_functional="${3:-no}"
    local tolerate_unhealthy="${4:-no}"
    local deadline=$((SECONDS + timeout_seconds))
    local cid status
    while [ "$SECONDS" -lt "$deadline" ]; do
        cid="$(compose ps -q "$service" 2>/dev/null || true)"
        if [ -n "$cid" ]; then
            status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}no-health{{end}}' "$cid" 2>/dev/null || true)"
            case "$status" in
                healthy)
                    log "$service is healthy"
                    return 0
                    ;;
                no-health)
                    log "$service is running without a health check"
                    return 0
                    ;;
                unhealthy|exited|dead)
                    if [ "$status" = "unhealthy" ] && [ "$tolerate_unhealthy" = "yes" ]; then
                        sleep 2
                        continue
                    fi
                    if [ "$allow_functional" = "yes" ] && [ "$status" = "unhealthy" ]; then
                        if nameserver_functional; then
                            warn "$service healthcheck is unhealthy, but clusterList succeeds; continuing with functional MQ check"
                            return 0
                        fi
                        # The NameServer health check uses a JVM admin client whose
                        # startup can exceed the Compose healthcheck timeout on
                        # this 4 vCPU VM. Keep waiting and re-check instead of
                        # failing while the broker is already serving traffic.
                        sleep 2
                        continue
                    fi
                    fail "$service became $status" "$service"
                    ;;
            esac
        fi
        sleep 2
    done
    fail "$service did not become healthy within ${timeout_seconds}s" "$service"
}

nameserver_functional() {
    compose_timed 40 exec -T rocketmq-nameserver sh -c \
        'java -Drmq.logback.configurationFile=$ROCKETMQ_HOME/conf/rmq.logback.xml \
           -Xms32m -Xmx96m -XX:MaxMetaspaceSize=64m \
           -cp ".:$ROCKETMQ_HOME/conf:$ROCKETMQ_HOME/lib/*" \
           org.apache.rocketmq.tools.command.MQAdminStartup clusterList -n 127.0.0.1:9876' \
        >/dev/null 2>&1
}

case "$MAVEN_MODE" in
    package) MAVEN_GOALS=(-B -DskipTests package) ;;
    verify) MAVEN_GOALS=(-B verify) ;;
    clean-verify) MAVEN_GOALS=(-B clean verify) ;;
    *) fail "ERP_MAVEN_MODE must be package, verify or clean-verify" ;;
esac

LOCK_FILE="${TMPDIR:-/tmp}/moto-erp-start.lock"
command -v flock >/dev/null || fail "flock is required to serialize start.sh; install util-linux"
exec 9>"$LOCK_FILE"
flock -n 9 || fail "another scripts/start.sh is already running; wait for it to finish before retrying"

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE; prepare deploy/compose/.env before starting"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
[ -x "$ROOT_DIR/scripts/preflight.sh" ] || fail "scripts/preflight.sh is missing or not executable"
[ -x "$ROOT_DIR/scripts/start-infrastructure.sh" ] || fail "scripts/start-infrastructure.sh is missing or not executable"
[ -x "$ROOT_DIR/mvnw" ] || fail "Maven wrapper ./mvnw is missing or not executable"
command -v java >/dev/null || fail "java is not available"
command -v timeout >/dev/null || fail "timeout command is not available"

java_version="$(java -version 2>&1 | awk -F'"' '/version/ {print $2; exit}')"
case "$java_version" in
    25.*) log "JDK $java_version detected" ;;
    *) fail "JDK 25 is required, found '${java_version:-unknown}'" ;;
esac

[ -x "$ROOT_DIR/scripts/prepare-security.sh" ] || fail "scripts/prepare-security.sh is missing or not executable"
[ -x "$ROOT_DIR/scripts/init-demo.sh" ] || fail "scripts/init-demo.sh is missing or not executable"
"$ROOT_DIR/scripts/prepare-security.sh"

log "running host and deployment preflight"
"$ROOT_DIR/scripts/preflight.sh"

log "building all Maven modules with JDK 25 in mode $MAVEN_MODE (timeout ${MAVEN_TIMEOUT}s)"
if ! run_timed "$MAVEN_TIMEOUT" "$ROOT_DIR/mvnw" "${MAVEN_GOALS[@]}"; then
    printf '[start] ERROR: Maven build failed or exceeded %ss\n' "$MAVEN_TIMEOUT" >&2
    exit 1
fi
for module in erp-common erp-gateway erp-system erp-crm-sales erp-purchase erp-inventory-mes erp-accounting; do
    compgen -G "$ROOT_DIR/$module/target/*.jar" >/dev/null \
        || fail "Maven build did not produce a jar for $module"
done
log "Maven build completed"

log "building Compose images (timeout ${IMAGE_BUILD_TIMEOUT}s)"
buildkit_ready=no
if command -v curl >/dev/null 2>&1; then
    auth_code="$(timeout 8 curl -sS -o /dev/null -w '%{http_code}' \
        'https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/node:pull' \
        2>/dev/null || true)"
    if [ "$auth_code" = "200" ]; then
        buildkit_ready=yes
    fi
fi
built=no
if [ "$buildkit_ready" = "yes" ]; then
    if compose_timed "$BUILDKIT_TIMEOUT" build "${MIDDLEWARE_SERVICES[@]}" "${APP_SERVICES[@]}"; then
        built=yes
    else
        warn "Compose build failed with BuildKit; falling back to the legacy builder with local base images"
    fi
else
    warn "Docker registry auth endpoint is unreachable; using the legacy builder with local base images"
fi
if [ "$built" != "yes" ]; then
    if ! run_timed "$IMAGE_BUILD_TIMEOUT" env DOCKER_BUILDKIT=0 COMPOSE_PARALLEL_LIMIT="$COMPOSE_PARALLEL_LIMIT" \
        docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" \
        build "${MIDDLEWARE_SERVICES[@]}" "${APP_SERVICES[@]}"; then
        fail "Compose image build failed or exceeded ${IMAGE_BUILD_TIMEOUT}s"
    fi
fi
log "Compose images built"

log "starting MySQL, Redis, Nacos and Seata through scripts/start-infrastructure.sh"
if ! timeout "$INFRA_TIMEOUT" "$ROOT_DIR/scripts/start-infrastructure.sh"; then
    fail "infrastructure startup failed or exceeded ${INFRA_TIMEOUT}s"
fi

log "starting RocketMQ and Sentinel"
if ! compose_timed "$COMPOSE_UP_TIMEOUT" up -d --no-deps --no-build "${MIDDLEWARE_SERVICES[@]}"; then
    fail "RocketMQ/Sentinel containers could not be started within ${COMPOSE_UP_TIMEOUT}s"
fi
wait_for_service rocketmq-nameserver "$MIDDLEWARE_HEALTH_TIMEOUT" yes
wait_for_service rocketmq-broker "$MIDDLEWARE_HEALTH_TIMEOUT"
wait_for_service rocketmq-proxy "$MIDDLEWARE_HEALTH_TIMEOUT"
wait_for_service sentinel "$MIDDLEWARE_HEALTH_TIMEOUT"

log "starting application services one by one"
for service in "${APP_SERVICES[@]}"; do
    log "starting $service"
    if ! compose_timed "$COMPOSE_UP_TIMEOUT" up -d --no-deps --no-build "$service"; then
        fail "$service could not be started within ${COMPOSE_UP_TIMEOUT}s" "$service"
    fi
    wait_for_service "$service" "$APP_HEALTH_TIMEOUT" no yes
done

log "checking published entry points"
frontend_ports="$(ss -ltn 'sport = :5173')"
printf '%s\n' "$frontend_ports" | grep -q '192\.168\.1\.20:5173' \
    || fail "frontend is not bound to 192.168.1.20:5173"
printf '%s\n' "$frontend_ports" | grep -q '10\.13\.13\.5:5173' \
    || fail "frontend is not bound to 10.13.13.5:5173"
gateway_ports="$(ss -ltn 'sport = :8080')"
printf '%s\n' "$gateway_ports" | grep -q '192\.168\.1\.20:8080' \
    || fail "gateway is not bound to 192.168.1.20:8080"
printf '%s\n' "$gateway_ports" | grep -q '10\.13\.13\.5:8080' \
    || fail "gateway is not bound to 10.13.13.5:8080"

log "initializing demo master data through authenticated Gateway APIs"
"$ROOT_DIR/scripts/init-demo.sh"

compose ps

cat <<'EOF'
MotoERP stack is running:
  frontend   http://192.168.1.20:5173 and http://10.13.13.5:5173
  gateway    http://192.168.1.20:8080 and http://10.13.13.5:8080
  consoles   Nacos/Seata/Sentinel are loopback-only; use deploy/security/README.md
Next:
  ./scripts/smoke.sh        permanent infrastructure acceptance smoke
  ./scripts/stop.sh         stop containers, keep named volumes
Optional:
  ERP_MAVEN_MODE=clean-verify ./scripts/start.sh   serial clean verify instead of package
EOF
