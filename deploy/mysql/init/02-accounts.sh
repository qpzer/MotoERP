#!/bin/bash
set -euo pipefail
umask 077

: "${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD is required}"

sql_escape() {
    local value="$1"
    printf '%s' "${value//\'/\'\'}"
}

create_account() {
    local user="$1"
    local password="$2"
    local schema="$3"
    local escaped
    escaped="$(sql_escape "$password")"

    MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot \
        --default-character-set=utf8mb4 <<SQL
CREATE USER IF NOT EXISTS '${user}'@'%' IDENTIFIED BY '${escaped}';
ALTER USER '${user}'@'%' IDENTIFIED BY '${escaped}';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM '${user}'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, DROP ON \`${schema}\`.* TO '${user}'@'%';
SQL
}

: "${MYSQL_SYSTEM_PASSWORD:?MYSQL_SYSTEM_PASSWORD is required}"
: "${MYSQL_SALES_PASSWORD:?MYSQL_SALES_PASSWORD is required}"
: "${MYSQL_PURCHASE_PASSWORD:?MYSQL_PURCHASE_PASSWORD is required}"
: "${MYSQL_INVENTORY_PASSWORD:?MYSQL_INVENTORY_PASSWORD is required}"
: "${MYSQL_ACCOUNTING_PASSWORD:?MYSQL_ACCOUNTING_PASSWORD is required}"
: "${MYSQL_NACOS_PASSWORD:?MYSQL_NACOS_PASSWORD is required}"
: "${MYSQL_SEATA_PASSWORD:?MYSQL_SEATA_PASSWORD is required}"

create_account erp_system "$MYSQL_SYSTEM_PASSWORD" erp_system
create_account erp_sales "$MYSQL_SALES_PASSWORD" erp_sales
create_account erp_purchase "$MYSQL_PURCHASE_PASSWORD" erp_purchase
create_account erp_inventory "$MYSQL_INVENTORY_PASSWORD" erp_inventory
create_account erp_accounting "$MYSQL_ACCOUNTING_PASSWORD" erp_accounting
create_account nacos "$MYSQL_NACOS_PASSWORD" erp_nacos
create_account seata "$MYSQL_SEATA_PASSWORD" erp_seata

# The MySQL image may create a remote root account; remove it so root remains
# local-only and every remote connection uses a schema-scoped account.
MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot \
    -e "DROP USER IF EXISTS 'root'@'%';"
