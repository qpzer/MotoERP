ALTER TABLE outbox_event ADD COLUMN message_key VARCHAR(128) NULL AFTER topic;
UPDATE outbox_event SET message_key = aggregate_id WHERE message_key IS NULL;
ALTER TABLE outbox_event MODIFY COLUMN message_key VARCHAR(128) NOT NULL;
CREATE UNIQUE INDEX uk_inv_ledger_instruction ON inv_stock_ledger
    ((CASE WHEN biz_type IN ('SALES_SHIPMENT', 'PURCHASE_RECEIPT')
           THEN CONCAT(biz_type, ':', biz_id, ':', movement_type) ELSE NULL END));
