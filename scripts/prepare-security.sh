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
OLD_FRONTEND_ORIGINS='http://192.168.1.2:5173,http://10.13.13.5:5173'
NEW_FRONTEND_ORIGINS='http://192.168.1.20:5173,http://10.13.13.5:5173'
current_origins=''
while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
        ERP_FRONTEND_ORIGINS=*) current_origins="${line#ERP_FRONTEND_ORIGINS=}" ;;
    esac
done < "$ENV_FILE"
if [ "$current_origins" = "$OLD_FRONTEND_ORIGINS" ]; then
    ENV_FILE="$ENV_FILE" OLD_FRONTEND_ORIGINS="$OLD_FRONTEND_ORIGINS" \
        NEW_FRONTEND_ORIGINS="$NEW_FRONTEND_ORIGINS" python3 - <<'PY'
import os
from pathlib import Path

path = Path(os.environ["ENV_FILE"])
old = "ERP_FRONTEND_ORIGINS=" + os.environ["OLD_FRONTEND_ORIGINS"]
new = "ERP_FRONTEND_ORIGINS=" + os.environ["NEW_FRONTEND_ORIGINS"]
lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
updated = [new + ("\n" if line.endswith("\n") else "") if line.rstrip("\r\n") == old else line for line in lines]
if updated != lines:
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text("".join(updated), encoding="utf-8")
    os.chmod(temporary, 0o600)
    os.replace(temporary, path)
PY
    printf '[prepare-security] migrated the previous demo frontend origins to the fixed LAN address\n'
fi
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
printf '[prepare-security] local keys and demo secret variables are ready; existing secrets were preserved\n'
