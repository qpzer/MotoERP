#!/bin/bash
set -euo pipefail
umask 077

BASE_URL="http://127.0.0.1:8848/nacos"
READY_URL="http://127.0.0.1:8080/v3/console/health/readiness"
NAMESPACE_ID="${NACOS_NAMESPACE_ID:-erp-local}"
GROUP="${NACOS_GROUP:-MOTO_ERP}"
CONFIG_DIR="${NACOS_CONFIG_DIR:-/opt/moto-erp/nacos-config}"

: "${NACOS_ADMIN_USERNAME:?NACOS_ADMIN_USERNAME is required}"
: "${NACOS_ADMIN_PASSWORD:?NACOS_ADMIN_PASSWORD is required}"
: "${NACOS_AUTH_IDENTITY_KEY:?NACOS_AUTH_IDENTITY_KEY is required}"
: "${NACOS_AUTH_IDENTITY_VALUE:?NACOS_AUTH_IDENTITY_VALUE is required}"

log() {
    printf '[nacos-bootstrap] %s\n' "$*"
}

fail() {
    printf '[nacos-bootstrap] ERROR: %s\n' "$*" >&2
    exit 1
}

for _ in $(seq 1 60); do
    if curl -fsS "$READY_URL" >/dev/null 2>&1; then
        break
    fi
    sleep 2
done
curl -fsS "$READY_URL" >/dev/null 2>&1 \
    || fail "Nacos readiness did not become available"

login() {
    printf '%s' "$NACOS_ADMIN_PASSWORD" | curl -sS \
        -X POST "$BASE_URL/v3/auth/user/login" \
        --data-urlencode "username=$NACOS_ADMIN_USERNAME" \
        --data-urlencode "password@-"
}

login_body="$(login)"
access_token="$(printf '%s' "$login_body" | sed -n 's/.*"accessToken"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
if [ -z "$access_token" ]; then
    admin_body="$(mktemp)"
    admin_code="$(printf '%s' "$NACOS_ADMIN_PASSWORD" | curl -sS -o "$admin_body" -w '%{http_code}' \
        -X POST "$BASE_URL/v3/auth/user/admin" --data-urlencode "password@-")"
    rm -f "$admin_body"
    case "$admin_code" in
        200)
            log "created initial Nacos admin user"
            ;;
        409)
            log "Nacos admin user already exists"
            ;;
        *)
            fail "could not create the initial Nacos admin user (HTTP $admin_code)"
            ;;
    esac
    login_body="$(login)"
    access_token="$(printf '%s' "$login_body" | sed -n 's/.*"accessToken"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
fi
[ -n "$access_token" ] || fail "Nacos login failed; verify NACOS_ADMIN_USERNAME/NACOS_ADMIN_PASSWORD for this volume"
log "authenticated to Nacos as $NACOS_ADMIN_USERNAME"

identity_header="$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE"
namespace_check="$(curl -sS -H "$identity_header" \
    "$BASE_URL/v3/admin/core/namespace/check?namespaceId=$NAMESPACE_ID")"
if printf '%s' "$namespace_check" | grep -q '"data":[[:space:]]*1'; then
    log "namespace $NAMESPACE_ID already exists"
else
    create_ns="$(curl -sS -X POST "$BASE_URL/v3/admin/core/namespace" \
        -H "$identity_header" \
        --data-urlencode "namespaceId=$NAMESPACE_ID" \
        --data-urlencode "namespaceName=$NAMESPACE_ID" \
        --data-urlencode "namespaceDesc=MotoERP local environment")"
    printf '%s' "$create_ns" | grep -q '"code":[[:space:]]*0' \
        || fail "namespace creation failed: $create_ns"
    log "created namespace $NAMESPACE_ID"
fi

shopt -s nullglob
config_files=("$CONFIG_DIR"/*.yaml "$CONFIG_DIR"/*.json)
[ "${#config_files[@]}" -gt 0 ] || fail "no Nacos YAML or JSON files found in $CONFIG_DIR"

for config_file in "${config_files[@]}"; do
    data_id="$(basename "$config_file")"
    case "$data_id" in
        *.json) config_type="json" ;;
        *) config_type="yaml" ;;
    esac
    publish_body="$(curl -sS -X POST "$BASE_URL/v3/admin/cs/config" \
        -H "$identity_header" \
        --data-urlencode "dataId=$data_id" \
        --data-urlencode "groupName=$GROUP" \
        --data-urlencode "namespaceId=$NAMESPACE_ID" \
        --data-urlencode "type=$config_type" \
        --data-urlencode "content@$config_file")"
    printf '%s' "$publish_body" | grep -q '"code":[[:space:]]*0' \
        || fail "publishing $data_id failed: $publish_body"

    read_body="$(curl -sS -H "$identity_header" \
        --get "$BASE_URL/v3/admin/cs/config" \
        --data-urlencode "dataId=$data_id" \
        --data-urlencode "groupName=$GROUP" \
        --data-urlencode "namespaceId=$NAMESPACE_ID")"
    printf '%s' "$read_body" | grep -q '"code":[[:space:]]*0' \
        || fail "reading back $data_id failed: $read_body"
    printf '%s' "$read_body" | grep -q "erp" \
        || fail "read-back $data_id has unexpected content"
    case "$data_id" in
        *sentinel*.json)
            printf '%s' "$read_body" | grep -q "resource" \
                || fail "read-back $data_id does not contain Sentinel rules"
            ;;
    esac
    log "published and read back $data_id (type $config_type, group $GROUP, namespace $NAMESPACE_ID)"
done

log "Nacos bootstrap complete"
