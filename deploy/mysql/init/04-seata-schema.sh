#!/bin/bash
set -euo pipefail

: "${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD is required}"

MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot \
    --database=erp_seata --default-character-set=utf8mb4 \
    < /opt/moto-erp/seata/mysql.sql

MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot \
    --database=erp_seata --default-character-set=utf8mb4 \
    < /opt/moto-erp/seata/vgroup-mapping.sql
