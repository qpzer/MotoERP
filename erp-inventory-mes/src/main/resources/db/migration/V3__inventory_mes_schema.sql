CREATE TABLE inv_item (
    id BIGINT NOT NULL AUTO_INCREMENT,
    code VARCHAR(64) NOT NULL,
    name VARCHAR(160) NOT NULL,
    item_type VARCHAR(24) NOT NULL,
    unit VARCHAR(16) NOT NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE',
    version INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_inv_item_code (code),
    KEY idx_inv_item_type_status (item_type, status),
    CONSTRAINT chk_inv_item_type CHECK (item_type IN ('RAW_MATERIAL','COMPONENT','FINISHED_GOOD')),
    CONSTRAINT chk_inv_item_status CHECK (status IN ('ACTIVE', 'DISABLED'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE inv_warehouse (
    id BIGINT NOT NULL AUTO_INCREMENT,
    code VARCHAR(64) NOT NULL,
    name VARCHAR(160) NOT NULL,
    location VARCHAR(500) NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE',
    version INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_inv_warehouse_code (code),
    KEY idx_inv_warehouse_status (status),
    CONSTRAINT chk_inv_warehouse_status CHECK (status IN ('ACTIVE', 'DISABLED'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE inv_stock (
    id BIGINT NOT NULL AUTO_INCREMENT,
    item_id BIGINT NOT NULL,
    warehouse_id BIGINT NOT NULL,
    on_hand_qty DECIMAL(18,3) NOT NULL DEFAULT 0,
    reserved_qty DECIMAL(18,3) NOT NULL DEFAULT 0,
    version INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_inv_stock_item_warehouse (item_id, warehouse_id),
    KEY idx_inv_stock_warehouse (warehouse_id),
    CONSTRAINT chk_inv_stock_quantity CHECK (on_hand_qty >= 0 AND reserved_qty >= 0 AND on_hand_qty >= reserved_qty)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE inv_stock_reservation (
    id BIGINT NOT NULL AUTO_INCREMENT,
    request_id VARCHAR(128) NOT NULL,
    owner_type VARCHAR(32) NOT NULL,
    owner_id BIGINT NOT NULL,
    owner_line_id BIGINT NOT NULL,
    item_id BIGINT NOT NULL,
    warehouse_id BIGINT NOT NULL,
    quantity DECIMAL(18,3) NOT NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'RESERVED',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_inv_reservation_request (request_id),
    UNIQUE KEY uk_inv_reservation_owner (owner_type, owner_id, owner_line_id),
    KEY idx_inv_reservation_item (item_id),
    KEY idx_inv_reservation_warehouse (warehouse_id),
    KEY idx_inv_reservation_owner_id (owner_id),
    CONSTRAINT chk_inv_reservation_type CHECK (owner_type IN ('SALES_ORDER','MANUFACTURING_ORDER')),
    CONSTRAINT chk_inv_reservation_status CHECK (status IN ('RESERVED','CONSUMED','RELEASED')),
    CONSTRAINT chk_inv_reservation_quantity CHECK (quantity > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE inv_stock_ledger (
    id BIGINT NOT NULL AUTO_INCREMENT,
    movement_no VARCHAR(64) NOT NULL,
    request_id VARCHAR(128) NOT NULL,
    movement_type VARCHAR(32) NOT NULL,
    line_no INT NOT NULL,
    biz_type VARCHAR(32) NOT NULL,
    biz_id BIGINT NOT NULL,
    biz_line_id BIGINT NULL,
    item_id BIGINT NOT NULL,
    warehouse_id BIGINT NOT NULL,
    on_hand_delta DECIMAL(18,3) NOT NULL,
    reserved_delta DECIMAL(18,3) NOT NULL,
    occurred_at DATETIME(6) NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_inv_ledger_movement_no (movement_no),
    UNIQUE KEY uk_inv_ledger_request (request_id, movement_type, line_no),
    KEY idx_inv_ledger_biz (biz_type, biz_id, biz_line_id),
    KEY idx_inv_ledger_item (item_id),
    KEY idx_inv_ledger_warehouse (warehouse_id),
    CONSTRAINT chk_inv_ledger_type CHECK (movement_type IN ('SALES_RESERVE','SALES_RELEASE','SALES_SHIP','PURCHASE_RECEIVE','PRODUCTION_RESERVE','PRODUCTION_RELEASE','PRODUCTION_ISSUE','PRODUCTION_COMPLETE','OPENING_BALANCE'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE mes_bom (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_item_id BIGINT NOT NULL,
    bom_version INT NOT NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'DRAFT',
    remark VARCHAR(500) NULL,
    version INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_mes_bom_product_version (product_item_id, bom_version),
    KEY idx_mes_bom_product_status (product_item_id, status),
    CONSTRAINT chk_mes_bom_status CHECK (status IN ('DRAFT','ACTIVE','OBSOLETE')),
    CONSTRAINT chk_mes_bom_version CHECK (bom_version > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE mes_bom_line (
    id BIGINT NOT NULL AUTO_INCREMENT,
    bom_id BIGINT NOT NULL,
    line_no INT NOT NULL,
    component_item_id BIGINT NOT NULL,
    quantity DECIMAL(18,3) NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_mes_bom_line_number (bom_id, line_no),
    UNIQUE KEY uk_mes_bom_line_component (bom_id, component_item_id),
    KEY idx_mes_bom_line_component (component_item_id),
    CONSTRAINT chk_mes_bom_line_quantity CHECK (quantity > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE mes_production_order (
    id BIGINT NOT NULL AUTO_INCREMENT,
    order_no VARCHAR(64) NOT NULL,
    product_item_id BIGINT NOT NULL,
    warehouse_id BIGINT NOT NULL,
    planned_qty DECIMAL(18,3) NOT NULL,
    bom_id BIGINT NOT NULL,
    bom_version INT NOT NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'DRAFT',
    version INT NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_mes_production_order_no (order_no),
    KEY idx_mes_production_product (product_item_id),
    KEY idx_mes_production_warehouse (warehouse_id),
    KEY idx_mes_production_bom (bom_id),
    CONSTRAINT chk_mes_production_status CHECK (status IN ('DRAFT','RELEASED','IN_PROGRESS','COMPLETED','CANCELLED')),
    CONSTRAINT chk_mes_production_quantity CHECK (planned_qty > 0),
    CONSTRAINT chk_mes_production_bom_version CHECK (bom_version > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE mes_production_material (
    id BIGINT NOT NULL AUTO_INCREMENT,
    production_order_id BIGINT NOT NULL,
    line_no INT NOT NULL,
    component_item_id BIGINT NOT NULL,
    required_qty DECIMAL(18,3) NOT NULL,
    issued_qty DECIMAL(18,3) NOT NULL DEFAULT 0,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_mes_material_order_component (production_order_id, component_item_id),
    UNIQUE KEY uk_mes_material_order_line (production_order_id, line_no),
    KEY idx_mes_material_component (component_item_id),
    CONSTRAINT chk_mes_material_quantity CHECK (required_qty > 0 AND issued_qty >= 0 AND issued_qty <= required_qty)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE outbox_event (
    id BIGINT NOT NULL AUTO_INCREMENT,
    event_id VARCHAR(36) NOT NULL,
    aggregate_type VARCHAR(32) NOT NULL,
    aggregate_id VARCHAR(64) NOT NULL,
    event_type VARCHAR(100) NOT NULL,
    event_version INT NOT NULL,
    topic VARCHAR(100) NOT NULL,
    payload JSON NOT NULL,
    trace_id CHAR(32) NOT NULL,
    traceparent VARCHAR(64) NOT NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'NEW',
    retry_count INT NOT NULL DEFAULT 0,
    next_retry_at DATETIME(6) NOT NULL,
    published_at DATETIME(6) NULL,
    last_error VARCHAR(1000) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_outbox_event_id (event_id),
    KEY idx_outbox_aggregate (aggregate_type, aggregate_id),
    KEY idx_outbox_trace (trace_id),
    KEY idx_outbox_publish (status, next_retry_at),
    CONSTRAINT chk_outbox_status CHECK (status IN ('NEW', 'PUBLISHED'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE idempotency_record (
    id BIGINT NOT NULL AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    operation VARCHAR(64) NOT NULL,
    idem_key VARCHAR(128) NOT NULL,
    request_hash CHAR(64) NOT NULL,
    status VARCHAR(16) NOT NULL,
    resource_id VARCHAR(64) NULL,
    response_snapshot JSON NULL,
    expires_at DATETIME(6) NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uk_idempotency_user_operation_key (user_id, operation, idem_key),
    KEY idx_idempotency_expiry (expires_at),
    KEY idx_idempotency_user (user_id),
    CONSTRAINT chk_idempotency_status CHECK (status IN ('IN_PROGRESS', 'COMPLETED', 'FAILED'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
