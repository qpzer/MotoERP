#!/bin/bash
set -euo pipefail

: "${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD is required}"

MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot \
    --database=erp_nacos --default-character-set=utf8mb4 \
    < /opt/moto-erp/nacos/mysql-schema.sql
