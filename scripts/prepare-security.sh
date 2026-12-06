#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT_DIR/deploy/compose/.env"
KEY_DIR="$ROOT_DIR/deploy/security/keys"
PRIVATE_KEY="$KEY_DIR/erp-jwt-private.pem"
PUBLIC_KEY="$KEY_DIR/erp-jwt-public.pem"

fail() {
    printf '[prepare-security] ERROR: %s\n' "$*" >&2
    exit 1
}

[ -f "$ENV_FILE" ] || fail "missing deploy/compose/.env; copy .env.example and fill the infrastructure passwords"
command -v openssl >/dev/null || fail "openssl is required"
chmod 600 "$ENV_FILE"
mkdir -p "$KEY_DIR"
chmod 700 "$KEY_DIR"

if [ ! -f "$PRIVATE_KEY" ] || [ ! -f "$PUBLIC_KEY" ]; then
    [ ! -f "$PRIVATE_KEY" ] && [ ! -f "$PUBLIC_KEY" ] \
        || fail "only one JWT key file exists; remove neither key blindly—restore the matching local pair"
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$PRIVATE_KEY" 2>/dev/null
    openssl pkey -in "$PRIVATE_KEY" -pubout -out "$PUBLIC_KEY" 2>/dev/null
    printf '[prepare-security] generated a new local RSA key pair\n'
fi
chmod 600 "$PRIVATE_KEY"
chmod 644 "$PUBLIC_KEY"

for account in ADMIN SALES PURCHASE WAREHOUSE PRODUCTION FINANCE; do
    variable="ERP_DEMO_${account}_PASSWORD"
    if ! grep -q "^${variable}=" "$ENV_FILE"; then
        password="$(openssl rand -hex 24)"
        printf '%s=%s\n' "$variable" "$password" >> "$ENV_FILE"
        printf '[prepare-security] added local secret variable %s\n' "$variable"
    fi
done
for variable in ERP_SYSTEM_UID ERP_SYSTEM_GID; do
    if ! grep -q "^${variable}=" "$ENV_FILE"; then
        if [ "$variable" = "ERP_SYSTEM_UID" ]; then
            printf '%s=%s\n' "$variable" "$(id -u)" >> "$ENV_FILE"
        else
            printf '%s=%s\n' "$variable" "$(id -g)" >> "$ENV_FILE"
        fi
    fi
done
printf '[prepare-security] local keys and demo secret variables are ready; existing values were preserved\n'
