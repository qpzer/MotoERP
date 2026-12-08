#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="$ROOT_DIR/deploy/compose/docker-compose.yml"
ENV_FILE="$ROOT_DIR/deploy/compose/.env"
PROJECT="moto-erp"
SALES_CONFIG_FILE="$ROOT_DIR/deploy/nacos/config/erp-crm-sales.yaml"
TMP_DIR="$(mktemp -d)"

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

log() { printf '[p6-state] %s\n' "$*"; }
fail() {
    printf '[p6-state] ERROR: %s\n' "$1" >&2
    exit 1
}

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
[ -f "$SALES_CONFIG_FILE" ] || fail "missing $SALES_CONFIG_FILE"
command -v docker >/dev/null || fail "docker is not available"

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

nacos_read() {
    local data_id="$1"
    local destination="$2"
    compose exec -T nacos sh -c '
base="http://127.0.0.1:8848/nacos"
curl -sS -H "$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE" --get \
  "$base/v3/admin/cs/config" \
  --data-urlencode "dataId=$1" \
  --data-urlencode "groupName=MOTO_ERP" \
  --data-urlencode "namespaceId=erp-local"
' sh "$data_id" > "$destination"
}

nacos_read erp-gateway-sentinel-flow.json "$TMP_DIR/gateway-flow.json"
nacos_read erp-crm-sales-sentinel-degrade.json "$TMP_DIR/sales-degrade.json"
nacos_read erp-crm-sales.yaml "$TMP_DIR/sales-config.json"

python3 - "$TMP_DIR/gateway-flow.json" "$TMP_DIR/sales-degrade.json" "$TMP_DIR/sales-config.json" \
    "$SALES_CONFIG_FILE" <<'PY_P6_STATE' || fail "published Nacos rules or restored Sales config are unexpected"
import json
import re
import sys

gateway_envelope, degrade_envelope, config_envelope, config_file = sys.argv[1:5]


def content(path, label):
    with open(path, encoding="utf-8") as handle:
        body = json.load(handle)
    if body.get("code") != 0:
        raise SystemExit(label + " read did not return Nacos code 0")
    data = body.get("data")
    if not isinstance(data, dict) or not isinstance(data.get("content"), str):
        raise SystemExit(label + " read returned no content")
    return data["content"]


def rules(path, label):
    parsed = json.loads(content(path, label))
    if not isinstance(parsed, list) or len(parsed) != 1:
        raise SystemExit(label + " must contain exactly one rule")
    return parsed[0]


expected_gateway = {
    "resource": "erp-crm-customer-detail",
    "resourceMode": 0,
    "grade": 1,
    "count": 5,
    "intervalSec": 10,
    "controlBehavior": 0,
    "burst": 0,
    "maxQueueingTimeoutMs": 0,
}
expected_degrade = {
    "resource": "erp-sales:customer:query",
    "grade": 0,
    "count": 3000,
    "timeWindow": 10,
    "minRequestAmount": 3,
    "slowRatioThreshold": 0.1,
    "statIntervalMs": 10000,
}
gateway_rule = rules(gateway_envelope, "erp-gateway-sentinel-flow.json")
degrade_rule = rules(degrade_envelope, "erp-crm-sales-sentinel-degrade.json")
if gateway_rule != expected_gateway:
    raise SystemExit("published gateway flow rule differs: " + json.dumps(gateway_rule, sort_keys=True))
if degrade_rule != expected_degrade:
    raise SystemExit("published Sales degrade rule differs: " + json.dumps(degrade_rule, sort_keys=True))

live_config = content(config_envelope, "erp-crm-sales.yaml")
with open(config_file, encoding="utf-8") as handle:
    versioned_config = handle.read()
if live_config != versioned_config:
    raise SystemExit("live erp-crm-sales.yaml differs from " + config_file)
if not re.search(r"(?m)^\s*slow-query-delay-ms:\s*0\s*$", live_config):
    raise SystemExit("erp-crm-sales.yaml does not have slow-query-delay-ms: 0")

print("[p6-state] gateway flow rule: " + json.dumps(gateway_rule, separators=(",", ":")))
print("[p6-state] Sales degrade rule: " + json.dumps(degrade_rule, separators=(",", ":")))
print("[p6-state] live erp-crm-sales.yaml matches the versioned file with slow-query-delay-ms: 0")
PY_P6_STATE

log "PASS: two published Sentinel JSON rules and restored Sales delay config verified"
