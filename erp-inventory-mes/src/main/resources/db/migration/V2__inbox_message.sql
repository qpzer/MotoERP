CREATE TABLE IF NOT EXISTS inbox_message
(
    id            BIGINT      NOT NULL AUTO_INCREMENT,
    event_id      VARCHAR(36) NOT NULL,
    consumer_name VARCHAR(64) NOT NULL,
    payload_hash  CHAR(64)    NOT NULL,
    processed_at  DATETIME(6) NOT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uk_inbox_consumer_event (consumer_name, event_id),
    KEY idx_inbox_event_id (event_id),
    KEY idx_inbox_processed_at (processed_at)
) ENGINE = InnoDB
  DEFAULT CHARSET = utf8mb4;
