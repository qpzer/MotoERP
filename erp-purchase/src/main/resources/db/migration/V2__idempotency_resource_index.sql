CREATE INDEX idx_idempotency_operation_resource ON idempotency_record (operation, resource_id);
DROP INDEX idx_idempotency_user ON idempotency_record;
