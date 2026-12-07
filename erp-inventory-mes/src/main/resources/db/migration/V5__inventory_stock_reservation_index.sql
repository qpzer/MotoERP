ALTER TABLE inv_stock_reservation
    DROP INDEX uk_inv_reservation_request,
    ADD UNIQUE KEY uk_inv_reservation_request_line (request_id, owner_line_id);

-- request_id lookups are served by the (request_id, owner_line_id) prefix.
-- Do not add a separate single-column request_id index.
