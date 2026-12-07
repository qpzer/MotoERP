#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="${COMPOSE_FILE:-$ROOT_DIR/deploy/compose/middleware.compose.yml}"
PROJECT="${COMPOSE_PROJECT_NAME:-moto-erp}"
BASE_URL="${SENTINEL_DASHBOARD_URL:-http://127.0.0.1:8858}"
EXPECTED_APPS="${EXPECTED_SENTINEL_APPS:-}"

log() { printf '[sentinel-smoke] %s\n' "$*"; }
fail() { printf '[sentinel-smoke] ERROR: %s\n' "$*" >&2; exit 1; }

compose() {
    docker compose -p "$PROJECT" -f "$COMPOSE_FILE" "$@"
}

[ -f "$COMPOSE_FILE" ] || fail "missing $COMPOSE_FILE"
command -v python3 >/dev/null || fail "python3 is required"

compose ps --status running --services | grep -qx sentinel \
    || fail "service sentinel is not running; start the middleware stack first"

published="$(compose port sentinel 8858)"
[ "$published" = "127.0.0.1:8858" ] \
    || fail "Sentinel is published as '$published', expected only 127.0.0.1:8858"

for address in 192.168.1.20 10.13.13.5; do
    if curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 \
        "http://$address:8858/login.html" >/dev/null 2>&1; then
        fail "Sentinel console is reachable through $address:8858; it must stay loopback-only"
    fi
done
log "console is bound to 127.0.0.1 only"

java_version="$(compose exec -T sentinel java -version 2>&1)" \
    || fail "could not read the Java runtime inside the Sentinel container"
printf '%s\n' "$java_version" | grep -q '1\.8\.' \
    || fail "Sentinel Dashboard is not running on the supported Java 8 runtime"

version_result="$(curl --noproxy '*' -fsS "$BASE_URL/version")"
printf '%s\n' "$version_result" | grep -q '1\.8\.9' \
    || fail "dashboard /version did not report 1.8.9"

bad_status="$(curl --noproxy '*' -sS -o /dev/null -w '%{http_code}' "$BASE_URL/app/briefinfos.json")"
[ "$bad_status" = "401" ] \
    || fail "unauthenticated dashboard API returned HTTP $bad_status, expected 401"

# The dashboard credentials live in the running container's environment. Read
# and use them only inside the container so they never appear in host output or
# command arguments. Both are required; the container refuses to start when
# either is missing or when the password is the sentinel default or a
# .env.example placeholder.
apps_result="$(compose exec -T sentinel sh -s <<'SH'
set -eu
base="http://127.0.0.1:8858"
user="${SENTINEL_DASHBOARD_USERNAME:?SENTINEL_DASHBOARD_USERNAME is required}"
password="${SENTINEL_DASHBOARD_PASSWORD:?SENTINEL_DASHBOARD_PASSWORD is required}"
case "$password" in
    sentinel|replace-with*)
        printf 'the container has a default or placeholder Sentinel password\n' >&2
        exit 1
        ;;
esac

default_login="$(curl -sS -X POST \
    --data-urlencode "username=sentinel" \
    --data-urlencode "password=sentinel" \
    "$base/auth/login")" || exit 1
if printf '%s' "$default_login" | grep -q '"success":true'; then
    printf 'the default sentinel/sentinel login was accepted\n' >&2
    exit 1
fi

cookie="$(mktemp)"
trap 'rm -f "$cookie"' EXIT
login="$(curl -sS -c "$cookie" -X POST \
    --data-urlencode "username=$user" \
    --data-urlencode "password=$password" \
    "$base/auth/login")" || exit 1
printf '%s' "$login" | grep -q '"success":true' || exit 1
session="$(curl -sS -b "$cookie" -X POST "$base/auth/check")" || exit 1
printf '%s' "$session" | grep -q '"success":true' || exit 1
curl -sS -b "$cookie" "$base/app/briefinfos.json"
SH
)" || fail "dashboard login, default-password rejection or session API failed; verify the container credentials without printing them"

app_count="$(printf '%s' "$apps_result" | EXPECTED_SENTINEL_APPS="$EXPECTED_APPS" python3 -c '
import json
import os
import sys

data = json.load(sys.stdin)
if data.get("success") is not True or not isinstance(data.get("data"), list):
    raise SystemExit("dashboard app API did not return a successful app list")
apps = {item.get("app") for item in data["data"]}
expected = {value for value in os.environ.get("EXPECTED_SENTINEL_APPS", "").split(",") if value}
missing = expected - apps
if missing:
    raise SystemExit("missing applications: " + ", ".join(sorted(missing)))
print(len(apps))
')" || fail "dashboard app API did not return the expected application list"

cat <<EOF
Sentinel smoke passed:
  dashboard     $BASE_URL (127.0.0.1 only)
  java          Java 8 (Sentinel Dashboard 1.8.9 supported runtime)
  auth          login and session API succeeded using container credentials
  auth default  sentinel/sentinel login rejected
  api           /app/briefinfos.json returned a successful app list
  app count     $app_count
EOF
