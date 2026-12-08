#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="$ROOT_DIR/deploy/compose/docker-compose.yml"
ENV_FILE="$ROOT_DIR/deploy/compose/.env"
PROJECT="moto-erp"
TMP_DIR="$(mktemp -d)"

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

log() { printf '[p6-log] %s\n' "$*"; }
fail() {
    printf '[p6-log] ERROR: %s\n' "$1" >&2
    exit 1
}

[ -f "$ENV_FILE" ] || fail "missing $ENV_FILE"
[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
command -v docker >/dev/null || fail "docker is not available"

compose() {
    docker compose --env-file "$ENV_FILE" -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

services=("$@")
if [ "${#services[@]}" -eq 0 ]; then
    services=(erp-gateway erp-system erp-crm-sales erp-purchase erp-inventory-mes erp-accounting \
        nacos sentinel)
fi

compose logs --no-color "${services[@]}" > "$TMP_DIR/all.log" 2>&1 || true

python3 - "$ENV_FILE" "$TMP_DIR/all.log" <<'PY_P6_LOG' \
    || fail "application, Nacos or Sentinel logs contain credentials or datasource configuration"
import os
import re
import sys

env_file, log_file = sys.argv[1:3]
values = {}
with open(env_file, encoding="utf-8") as handle:
    for raw in handle:
        line = raw.rstrip("\r\n")
        if line and not line.lstrip().startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            values[key.strip()] = value

with open(log_file, encoding="utf-8", errors="replace") as handle:
    text = handle.read()

allowed = {"", "******", "null", "NULL", "None", "<redacted>"}
assignments = []
for match in re.finditer(r"(?i)\bpassword\s*[=:]\s*([^\s,;}]+)", text):
    value = match.group(1).strip("\"'")
    if value in allowed or value.startswith("${"):
        continue
    assignments.append(text.count("\n", 0, match.start()) + 1)

secret_hits = []
secret_lines = []
for key, value in values.items():
    if not re.search(r"(PASSWORD|SECRET)", key):
        continue
    if len(value) < 8 or value.startswith("replace-with"):
        continue
    for match in re.finditer(re.escape(value), text):
        secret_hits.append(key)
        secret_lines.append(text.count("\n", 0, match.start()) + 1)

datasource_lines = []
for number, line in enumerate(text.splitlines(), 1):
    lowered = line.lower()
    if "nacosdatasource" in lowered or "sentinel datasource" in lowered:
        if any(token in lowered for token in ("serveraddr", "server-addr", "namespace",
                                              "dataid", "data-id", "username", "password")):
            datasource_lines.append(number)

if assignments:
    print("[p6-log] ERROR: retained logs contain " + str(len(assignments))
          + " unredacted password assignment(s) at line(s) "
          + ",".join(str(line) for line in assignments[:5]) + "; values are not printed",
          file=sys.stderr)
if secret_hits:
    print("[p6-log] ERROR: retained logs contain the value of " + ",".join(sorted(set(secret_hits)))
          + "; values are not printed", file=sys.stderr)
if datasource_lines:
    print("[p6-log] ERROR: retained logs contain Sentinel/Nacos datasource INFO configuration at line(s) "
          + ",".join(str(line) for line in datasource_lines[:5]), file=sys.stderr)
if assignments or secret_hits or datasource_lines:
    raise SystemExit(1)

print("[p6-log] passwordAssignments=0 knownSecretHits=0 datasourceConfigLines=0")
PY_P6_LOG

log "PASS: ${services[*]} retained logs contain no password assignment, known secret or datasource INFO configuration"
