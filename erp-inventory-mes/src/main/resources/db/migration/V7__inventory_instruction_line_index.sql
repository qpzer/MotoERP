ALTER TABLE inv_stock_ledger DROP INDEX uk_inv_ledger_instruction;
CREATE UNIQUE INDEX uk_inv_ledger_instruction ON inv_stock_ledger
    ((CASE WHEN biz_type IN ('SALES_SHIPMENT', 'PURCHASE_RECEIPT')
           THEN CONCAT(biz_type, ':', biz_id, ':', movement_type, ':', line_no) ELSE NULL END));
