#!/bin/bash
set -euo pipefail
umask 077
export PYTHONUNBUFFERED=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_DIR="$ROOT_DIR/deploy/compose"
ENV_FILE="$COMPOSE_DIR/.env"
COMPOSE_FILE="$COMPOSE_DIR/docker-compose.yml"
PROJECT="moto-erp"

export P6_ROOT_DIR="$ROOT_DIR"
export P6_COMPOSE_FILE="${P6_COMPOSE_FILE:-$COMPOSE_FILE}"
export P6_ENV_FILE="${P6_ENV_FILE:-$ENV_FILE}"
export P6_PROJECT="${P6_PROJECT:-$PROJECT}"
export P6_GATEWAY_URL="${P6_GATEWAY_URL:-http://192.168.1.20:8080}"
export P6_RESTART_SERVICES="${P6_RESTART_SERVICES:-0}"
export P6_BUILD_IMAGES="${P6_BUILD_IMAGES:-0}"
export P6R_ROOT_DIR="$ROOT_DIR"
export P6R_COMPOSE_FILE="${P6R_COMPOSE_FILE:-$P6_COMPOSE_FILE}"
export P6R_ENV_FILE="${P6R_ENV_FILE:-$P6_ENV_FILE}"
export P6R_PROJECT="${P6R_PROJECT:-$P6_PROJECT}"
export P6R_GATEWAY_URL="${P6R_GATEWAY_URL:-$P6_GATEWAY_URL}"
export P6R_FRONTEND_URL="${P6R_FRONTEND_URL:-http://192.168.1.20:5173}"

log() { printf '[p6] %s\n' "$*"; }
fail() {
    printf '[p6] ERROR: %s\n' "$1" >&2
    exit 1
}

refresh_nginx_upstream() {
    local url="${P6R_FRONTEND_URL%/}/api/health"
    local attempt code
    for attempt in $(seq 1 45); do
        code="$(curl --noproxy '*' -sS --connect-timeout 2 --max-time 5 -o /dev/null \
            -w '%{http_code}' "$url" 2>/dev/null || true)"
        if [ "$code" = "200" ] && curl --noproxy '*' -sS --connect-timeout 2 --max-time 5 \
            "$url" 2>/dev/null | grep -q '"status"[[:space:]]*:[[:space:]]*"UP"'; then
            return 0
        fi
        sleep 1
    done
    fail "Nginx /api/health did not recover through Docker DNS within 45s; reload is not used as a fallback"
}

run_stage() {
    local label="$1"
    local script="$2"
    shift 2
    [ -x "$script" ] || fail "stage \"$label\": $script is missing or not executable"
    log "stage: $label"
    if "$script" "$@"; then
        log "stage: $label: PASS"
    else
        local status=$?
        printf '[p6] FAILED stage: %s; script: %s; exit=%s\n' "$label" "$script" "$status" >&2
        exit "$status"
    fi
}

final_probe() {
    python3 - <<'PY_P6_FINAL'
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.request

BASE = os.environ["P6_GATEWAY_URL"].rstrip("/")
ENV_FILE = os.environ["P6_ENV_FILE"]
COMPOSE = ["docker", "compose", "--env-file", ENV_FILE, "-p", os.environ["P6_PROJECT"],
           "-f", os.environ["P6_COMPOSE_FILE"]]
ASSERTIONS = 0
REQUESTS = 0
LAST = {}


def check(condition, label):
    global ASSERTIONS
    ASSERTIONS += 1
    if not condition:
        raise SystemExit(label)


def load_env():
    values = {}
    with open(ENV_FILE, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\r\n")
            if line and not line.lstrip().startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                values[key.strip()] = value
    return values


def password():
    value = os.environ.get("ERP_DEMO_ADMIN_PASSWORD") or load_env().get("ERP_DEMO_ADMIN_PASSWORD")
    if not value or len(value) < 8 or value.startswith("replace-with"):
        raise SystemExit("missing local demo password for admin")
    return value


def request(method, path, body=None, token=None):
    global REQUESTS
    REQUESTS += 1
    trace_id = secrets.token_hex(16)
    headers = {"Accept": "application/json",
               "traceparent": "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    started = time.monotonic()
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req, timeout=30) as response:
            status, raw = response.status, response.read()
    except urllib.error.HTTPError as ex:
        status, raw = ex.code, ex.read()
    except (urllib.error.URLError, TimeoutError):
        raise SystemExit(method + " " + path + ": gateway unreachable") from None
    elapsed = time.monotonic() - started
    try:
        payload = json.loads(raw.decode("utf-8")) if raw else None
    except (UnicodeDecodeError, json.JSONDecodeError):
        payload = None
    LAST.clear()
    LAST.update({"method": method, "path": path, "status": status})
    return status, payload, trace_id, elapsed


def last():
    return " last=" + LAST.get("method", "") + " " + LAST.get("path", "") + " HTTP " \
        + str(LAST.get("status", "none"))


def login():
    status, payload, trace_id, _ = request("POST", "/api/auth/login",
                                          {"username": "admin", "password": password()})
    check(status == 200, "final login HTTP " + str(status) + last())
    check(isinstance(payload, dict) and payload.get("code") == "OK", "final login failed")
    check(payload.get("traceId") == trace_id, "final login trace propagation")
    token = (payload.get("data") or {}).get("accessToken")
    check(isinstance(token, str) and token.count(".") == 2, "final login token missing")
    return token


def wait_gateway_trace(trace_id, label, timeout=30):
    deadline = time.time() + timeout
    while time.time() < deadline:
        result = subprocess.run(COMPOSE + ["logs", "--no-color", "--since", "10m", "erp-gateway"],
                                text=True, capture_output=True, timeout=30)
        if trace_id in result.stdout:
            return
        time.sleep(2)
    raise SystemExit(label + ": traceId was not found in the gateway log")


def main():
    token = login()
    customer = None
    list_trace = None
    for index in range(3):
        status, payload, trace_id, elapsed = request(
            "GET", "/api/crm/customers?page=1&size=1", token=token)
        check(status == 200, "final customer query " + str(index + 1) + " HTTP "
              + str(status) + last())
        check(isinstance(payload, dict) and payload.get("code") == "OK",
              "final customer query " + str(index + 1) + " did not return OK")
        check(payload.get("traceId") == trace_id,
              "final customer query " + str(index + 1) + " trace propagation")
        check(elapsed <= 2.5, "final customer query " + str(index + 1) + " took "
              + str(round(elapsed, 3)) + "s; the slow-call circuit may still be open")
        content = (payload.get("data") or {}).get("content")
        check(isinstance(content, list) and content, "final customer query returned no rows")
        customer = content[0]
        list_trace = trace_id
    wait_gateway_trace(list_trace, "final customer query")

    status, payload, trace_id, elapsed = request(
        "GET", "/api/crm/customers/" + str(customer["id"]), token=token)
    check(status == 200, "final customer detail HTTP " + str(status) + last())
    check(isinstance(payload, dict) and payload.get("code") == "OK",
          "final customer detail did not return OK")
    check(payload.get("traceId") == trace_id, "final customer detail trace propagation")
    check(elapsed <= 2.5, "final customer detail took " + str(round(elapsed, 3)) + "s")
    wait_gateway_trace(trace_id, "final customer detail")
    print("[p6] final sentinel state: 3 fast customer queries and a detail query returned 200 "
          "with matching traceIds; gateway logs contain both traceIds")
    print("[p6] final probe assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS))


try:
    main()
except SystemExit as ex:
    if ex.code not in (0, None):
        print("[p6] ERROR final sentinel/runtime probe: " + str(ex.code) + last(), file=sys.stderr)
    raise
PY_P6_FINAL
}

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE; start the stack with ./scripts/start.sh"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
command -v docker >/dev/null || fail "docker is not available"
command -v python3 >/dev/null || fail "python3 is required"

log "gateway $P6_GATEWAY_URL; integrity, real Sentinel acceptance and six-service recovery"
log "gateway and Sales are restarted by the recovery drill, so Sentinel rules are validated after"
log "a real restart without a second cold start; P6_RESTART_SERVICES=$P6_RESTART_SERVICES, "
log "P6_BUILD_IMAGES=$P6_BUILD_IMAGES (reset is never invoked here)"

run_stage "read-only data integrity" "$ROOT_DIR/scripts/p6-integrity-smoke.sh"
run_stage "illegal logical-reference write negatives" "$ROOT_DIR/scripts/p6-reference-smoke.sh"
run_stage "six single-service stop/start recovery drills" "$ROOT_DIR/scripts/p6-recovery-smoke.sh"
run_stage "real Sentinel flow, slow-call fuse and rate limit" "$ROOT_DIR/scripts/p6-sentinel-smoke.sh"
log "stage: Nginx gateway upstream after the Sentinel run"
if refresh_nginx_upstream; then
    log "stage: Nginx gateway upstream after the Sentinel run: PASS"
else
    status=$?
    printf '[p6] FAILED stage: Nginx gateway upstream after the Sentinel run; check: %s (inline); exit=%s\n' \
        "$0" "$status" >&2
    exit "$status"
fi
run_stage "application and Nacos/Sentinel log hygiene" "$ROOT_DIR/scripts/p6-log-check.sh"
run_stage "published Nacos JSON rules and restored Sales config" "$ROOT_DIR/scripts/p6-state-check.sh"
log "stage: final Sentinel recovery probe"
if final_probe; then
    log "stage: final Sentinel recovery probe: PASS"
else
    status=$?
    printf '[p6] FAILED stage: final Sentinel recovery probe; check: %s (inline Python); exit=%s\n' \
        "$0" "$status" >&2
    exit "$status"
fi

if [ -n "${SMOKE_P6_SUMMARY:-}" ]; then
    printf '%s\n' "integrity=pass reference=pass sentinel=pass rules=2 slow-query=0 log-hygiene=pass recovery=6-services" \
        > "$SMOKE_P6_SUMMARY"
    chmod 600 "$SMOKE_P6_SUMMARY"
fi

cat <<EOF
MotoERP P6 smoke passed:
  Integrity    read-only audit in 5 business schemas; no anomalies
  Reference    real Gateway/API writes with missing supplier, warehouse, product, settlement
               targets and an invalid production product failed without business rows
  Sentinel     versioned gateway flow and Sales degrade rules; circuit and rate limit recovered
  Sales config slow-query-delay-ms=0 and live YAML matches the versioned file
  Logs         no password assignment, known secret or datasource INFO configuration output in
               retained application, Nacos and Sentinel logs
  Recovery     erp-system, erp-crm-sales, erp-purchase, erp-inventory-mes, erp-accounting and
               erp-gateway stopped and restarted with real 503/Nginx errors and real recovery calls
EOF
