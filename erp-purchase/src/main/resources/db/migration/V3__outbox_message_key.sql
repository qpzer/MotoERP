ALTER TABLE outbox_event ADD COLUMN message_key VARCHAR(128) NULL AFTER topic;
UPDATE outbox_event SET message_key = aggregate_id WHERE message_key IS NULL;
ALTER TABLE outbox_event MODIFY COLUMN message_key VARCHAR(128) NOT NULL;
