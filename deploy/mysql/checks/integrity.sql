-- MotoERP P6-02 read-only integrity audit.
--
-- Every block below returns ONLY anomalous rows. A clean result is zero rows.
-- The session is explicitly READ ONLY; this file never inserts, updates,
-- deletes or repairs data. Run it as the local MySQL root account inside the
-- mysql container (the p6-integrity-smoke.sh wrapper does that).
--
-- The checks are administrator-only cross-schema audit queries. Application
-- code still owns validation; this file must not be used as a business query.
--
-- Marker lines beginning with "-- check:" are counted by the wrapper so the
-- operator can see how many independent invariants were evaluated.

START TRANSACTION READ ONLY;

-- check: system.user_role.user_orphan
SELECT 'system.user_role.user_orphan' AS check_name,
       CONCAT('sys_user_role.id=', ur.id, ' user_id=', ur.user_id) AS detail
FROM erp_system.sys_user_role ur
LEFT JOIN erp_system.sys_user u ON u.id = ur.user_id
WHERE u.id IS NULL

UNION ALL
-- check: system.user_role.role_orphan
SELECT 'system.user_role.role_orphan',
       CONCAT('sys_user_role.id=', ur.id, ' role_id=', ur.role_id)
FROM erp_system.sys_user_role ur
LEFT JOIN erp_system.sys_role r ON r.id = ur.role_id
WHERE r.id IS NULL

UNION ALL
-- check: system.role_permission.role_orphan
SELECT 'system.role_permission.role_orphan',
       CONCAT('sys_role_permission.id=', rp.id, ' role_id=', rp.role_id)
FROM erp_system.sys_role_permission rp
LEFT JOIN erp_system.sys_role r ON r.id = rp.role_id
WHERE r.id IS NULL

UNION ALL
-- check: system.role_permission.permission_orphan
SELECT 'system.role_permission.permission_orphan',
       CONCAT('sys_role_permission.id=', rp.id, ' permission_id=', rp.permission_id)
FROM erp_system.sys_role_permission rp
LEFT JOIN erp_system.sys_permission p ON p.id = rp.permission_id
WHERE p.id IS NULL

UNION ALL
-- check: system.permission.parent_orphan
SELECT 'system.permission.parent_orphan',
       CONCAT('sys_permission.id=', p.id, ' parent_id=', p.parent_id)
FROM erp_system.sys_permission p
LEFT JOIN erp_system.sys_permission parent ON parent.id = p.parent_id
WHERE p.parent_id IS NOT NULL AND parent.id IS NULL

UNION ALL
-- check: system.permission.parent_self
SELECT 'system.permission.parent_self',
       CONCAT('sys_permission.id=', p.id)
FROM erp_system.sys_permission p
WHERE p.parent_id = p.id

UNION ALL
-- check: sales.contact.customer_orphan
SELECT 'sales.contact.customer_orphan',
       CONCAT('crm_contact.id=', c.id, ' customer_id=', c.customer_id)
FROM erp_sales.crm_contact c
LEFT JOIN erp_sales.crm_customer customer ON customer.id = c.customer_id
WHERE customer.id IS NULL

UNION ALL
-- check: sales.contact.multiple_primary
SELECT 'sales.contact.multiple_primary',
       CONCAT('customer_id=', c.customer_id, ' primary_count=', COUNT(*))
FROM erp_sales.crm_contact c
WHERE c.is_primary = TRUE
GROUP BY c.customer_id
HAVING COUNT(*) > 1

UNION ALL
-- check: sales.opportunity.customer_orphan
SELECT 'sales.opportunity.customer_orphan',
       CONCAT('crm_opportunity.id=', o.id, ' customer_id=', o.customer_id)
FROM erp_sales.crm_opportunity o
LEFT JOIN erp_sales.crm_customer customer ON customer.id = o.customer_id
WHERE customer.id IS NULL

UNION ALL
-- check: sales.follow_up.customer_orphan
SELECT 'sales.follow_up.customer_orphan',
       CONCAT('crm_follow_up.id=', f.id, ' customer_id=', f.customer_id)
FROM erp_sales.crm_follow_up f
LEFT JOIN erp_sales.crm_customer customer ON customer.id = f.customer_id
WHERE customer.id IS NULL

UNION ALL
-- check: sales.follow_up.opportunity_orphan
SELECT 'sales.follow_up.opportunity_orphan',
       CONCAT('crm_follow_up.id=', f.id, ' opportunity_id=', f.opportunity_id)
FROM erp_sales.crm_follow_up f
LEFT JOIN erp_sales.crm_opportunity o ON o.id = f.opportunity_id
WHERE f.opportunity_id IS NOT NULL AND o.id IS NULL

UNION ALL
-- check: sales.follow_up.opportunity_customer_mismatch
SELECT 'sales.follow_up.opportunity_customer_mismatch',
       CONCAT('crm_follow_up.id=', f.id, ' customer_id=', f.customer_id,
              ' opportunity_customer_id=', o.customer_id)
FROM erp_sales.crm_follow_up f
JOIN erp_sales.crm_opportunity o ON o.id = f.opportunity_id
WHERE o.customer_id <> f.customer_id

UNION ALL
-- check: sales.order.customer_orphan
SELECT 'sales.order.customer_orphan',
       CONCAT('sales_order.id=', o.id, ' customer_id=', o.customer_id)
FROM erp_sales.sales_order o
LEFT JOIN erp_sales.crm_customer customer ON customer.id = o.customer_id
WHERE customer.id IS NULL

UNION ALL
-- check: sales.order.opportunity_orphan
SELECT 'sales.order.opportunity_orphan',
       CONCAT('sales_order.id=', o.id, ' opportunity_id=', o.opportunity_id)
FROM erp_sales.sales_order o
LEFT JOIN erp_sales.crm_opportunity opportunity ON opportunity.id = o.opportunity_id
WHERE o.opportunity_id IS NOT NULL AND opportunity.id IS NULL

UNION ALL
-- check: sales.order.opportunity_customer_mismatch
SELECT 'sales.order.opportunity_customer_mismatch',
       CONCAT('sales_order.id=', o.id, ' customer_id=', o.customer_id,
              ' opportunity_customer_id=', opportunity.customer_id)
FROM erp_sales.sales_order o
JOIN erp_sales.crm_opportunity opportunity ON opportunity.id = o.opportunity_id
WHERE opportunity.customer_id <> o.customer_id

UNION ALL
-- check: sales.order.opportunity_not_won
SELECT 'sales.order.opportunity_not_won',
       CONCAT('sales_order.id=', o.id, ' opportunity_id=', o.opportunity_id,
              ' opportunity_status=', opportunity.status)
FROM erp_sales.sales_order o
JOIN erp_sales.crm_opportunity opportunity ON opportunity.id = o.opportunity_id
WHERE opportunity.status <> 'WON'

UNION ALL
-- check: sales.order.current_shipment_orphan
SELECT 'sales.order.current_shipment_orphan',
       CONCAT('sales_order.id=', o.id, ' current_shipment_id=', o.current_shipment_id)
FROM erp_sales.sales_order o
LEFT JOIN erp_sales.shipment_instruction s ON s.id = o.current_shipment_id
WHERE o.current_shipment_id IS NOT NULL AND s.id IS NULL

UNION ALL
-- check: sales.order.current_shipment_owner_mismatch
SELECT 'sales.order.current_shipment_owner_mismatch',
       CONCAT('sales_order.id=', o.id, ' current_shipment_id=', o.current_shipment_id,
              ' shipment_sales_order_id=', s.sales_order_id)
FROM erp_sales.sales_order o
JOIN erp_sales.shipment_instruction s ON s.id = o.current_shipment_id
WHERE s.sales_order_id <> o.id

UNION ALL
-- check: sales.order.current_shipment_warehouse_mismatch
SELECT 'sales.order.current_shipment_warehouse_mismatch',
       CONCAT('sales_order.id=', o.id, ' warehouse_id=', o.warehouse_id,
              ' shipment_warehouse_id=', s.warehouse_id)
FROM erp_sales.sales_order o
JOIN erp_sales.shipment_instruction s ON s.id = o.current_shipment_id
WHERE s.warehouse_id <> o.warehouse_id

UNION ALL
-- check: sales.order.state_shipment_mismatch
SELECT 'sales.order.state_shipment_mismatch',
       CONCAT('sales_order.id=', o.id, ' status=', o.status,
              ' current_shipment_id=', IFNULL(o.current_shipment_id, 'NULL'),
              ' shipment_status=', IFNULL(s.status, 'NULL'))
FROM erp_sales.sales_order o
LEFT JOIN erp_sales.shipment_instruction s ON s.id = o.current_shipment_id
WHERE (o.status = 'SHIPPING' AND (s.id IS NULL OR s.status <> 'PROCESSING'))
   OR (o.status = 'SHIPPED' AND (s.id IS NULL OR s.status <> 'SUCCEEDED'))
   OR (o.status = 'CONFIRMED' AND s.status IN ('PROCESSING', 'SUCCEEDED'))
   OR (o.status = 'CANCELLED' AND s.status IN ('PROCESSING', 'SUCCEEDED'))
   OR (o.status = 'DRAFT' AND o.current_shipment_id IS NOT NULL)

UNION ALL
-- check: sales.order.multiple_processing_shipments
SELECT 'sales.order.multiple_processing_shipments',
       CONCAT('sales_order_id=', s.sales_order_id, ' processing_count=', COUNT(*))
FROM erp_sales.shipment_instruction s
WHERE s.status = 'PROCESSING'
GROUP BY s.sales_order_id
HAVING COUNT(*) > 1

UNION ALL
-- check: sales.order_line.order_orphan
SELECT 'sales.order_line.order_orphan',
       CONCAT('sales_order_line.id=', l.id, ' order_id=', l.order_id)
FROM erp_sales.sales_order_line l
LEFT JOIN erp_sales.sales_order o ON o.id = l.order_id
WHERE o.id IS NULL

UNION ALL
-- check: sales.order.line_count_zero
SELECT 'sales.order.line_count_zero',
       CONCAT('sales_order.id=', o.id, ' order_no=', o.order_no)
FROM erp_sales.sales_order o
LEFT JOIN erp_sales.sales_order_line l ON l.order_id = o.id
GROUP BY o.id, o.order_no
HAVING COUNT(l.id) = 0

UNION ALL
-- check: sales.order_line.amount_mismatch
SELECT 'sales.order_line.amount_mismatch',
       CONCAT('sales_order_line.id=', l.id, ' line_amount=', l.line_amount,
              ' expected=', ROUND(l.quantity * l.unit_price, 2))
FROM erp_sales.sales_order_line l
WHERE l.line_amount <> ROUND(l.quantity * l.unit_price, 2)

UNION ALL
-- check: sales.order.total_amount_mismatch
SELECT 'sales.order.total_amount_mismatch',
       CONCAT('sales_order.id=', o.id, ' total_amount=', o.total_amount,
              ' line_sum=', COALESCE(line_totals.total, 0))
FROM erp_sales.sales_order o
LEFT JOIN (
    SELECT order_id, SUM(line_amount) AS total
    FROM erp_sales.sales_order_line
    GROUP BY order_id
) line_totals ON line_totals.order_id = o.id
WHERE o.total_amount <> COALESCE(line_totals.total, 0)

UNION ALL
-- check: sales.shipment.order_orphan
SELECT 'sales.shipment.order_orphan',
       CONCAT('shipment_instruction.id=', s.id, ' sales_order_id=', s.sales_order_id)
FROM erp_sales.shipment_instruction s
LEFT JOIN erp_sales.sales_order o ON o.id = s.sales_order_id
WHERE o.id IS NULL

UNION ALL
-- check: sales.shipment.warehouse_mismatch
SELECT 'sales.shipment.warehouse_mismatch',
       CONCAT('shipment_instruction.id=', s.id, ' warehouse_id=', s.warehouse_id,
              ' order_warehouse_id=', o.warehouse_id)
FROM erp_sales.shipment_instruction s
JOIN erp_sales.sales_order o ON o.id = s.sales_order_id
WHERE s.warehouse_id <> o.warehouse_id

UNION ALL
-- check: sales.order.shipped_ledger_mismatch
SELECT 'sales.order.shipped_ledger_mismatch',
       CONCAT('sales_order.id=', so.id, ' current_shipment_id=', so.current_shipment_id,
              ' order_lines=', COALESCE(line_counts.line_count, 0),
              ' shipped_ledger_rows=', COALESCE(l.ledger_count, 0))
FROM erp_sales.sales_order so
LEFT JOIN (
    SELECT order_id, COUNT(*) AS line_count
    FROM erp_sales.sales_order_line
    GROUP BY order_id
) line_counts ON line_counts.order_id = so.id
LEFT JOIN (
    SELECT l.biz_id, COUNT(*) AS ledger_count
    FROM erp_inventory.inv_stock_ledger l
    WHERE l.movement_type = 'SALES_SHIP' AND l.biz_type = 'SALES_SHIPMENT'
    GROUP BY l.biz_id
) l ON l.biz_id = so.current_shipment_id
WHERE so.status = 'SHIPPED'
  AND COALESCE(l.ledger_count, 0) <> COALESCE(line_counts.line_count, 0)

UNION ALL
-- check: sales.cross_ref.user_orphan
SELECT 'sales.cross_ref.user_orphan',
       CONCAT('table=', refs.source_table, ' id=', refs.source_id, ' user_id=', refs.user_id)
FROM (
    SELECT 'crm_customer.owner_id' AS source_table, id AS source_id, owner_id AS user_id
    FROM erp_sales.crm_customer
    UNION ALL
    SELECT 'crm_opportunity.owner_id', id, owner_id FROM erp_sales.crm_opportunity
    UNION ALL
    SELECT 'crm_follow_up.created_by', id, created_by FROM erp_sales.crm_follow_up
    UNION ALL
    SELECT 'sales_order.created_by', id, created_by FROM erp_sales.sales_order
) refs
LEFT JOIN erp_system.sys_user u ON u.id = refs.user_id
WHERE u.id IS NULL

UNION ALL
-- check: sales.cross_ref.warehouse_orphan
SELECT 'sales.cross_ref.warehouse_orphan',
       CONCAT('table=', refs.source_table, ' id=', refs.source_id, ' warehouse_id=', refs.warehouse_id)
FROM (
    SELECT 'sales_order.warehouse_id' AS source_table, id AS source_id, warehouse_id
    FROM erp_sales.sales_order
    UNION ALL
    SELECT 'shipment_instruction.warehouse_id', id, warehouse_id
    FROM erp_sales.shipment_instruction
) refs
LEFT JOIN erp_inventory.inv_warehouse w ON w.id = refs.warehouse_id
WHERE w.id IS NULL

UNION ALL
-- check: sales.cross_ref.item_orphan
SELECT 'sales.cross_ref.item_orphan',
       CONCAT('sales_order_line.id=', l.id, ' item_id=', l.item_id)
FROM erp_sales.sales_order_line l
LEFT JOIN erp_inventory.inv_item i ON i.id = l.item_id
WHERE i.id IS NULL

UNION ALL
-- check: sales.outbox.aggregate_type_invalid
SELECT 'sales.outbox.aggregate_type_invalid',
       CONCAT('outbox_event.id=', o.id, ' aggregate_type=', o.aggregate_type,
              ' event_type=', o.event_type)
FROM erp_sales.outbox_event o
WHERE o.aggregate_type <> 'SHIPMENT'

UNION ALL
-- check: sales.outbox.aggregate_orphan
SELECT 'sales.outbox.aggregate_orphan',
       CONCAT('outbox_event.id=', o.id, ' aggregate_id=', o.aggregate_id)
FROM erp_sales.outbox_event o
LEFT JOIN erp_sales.shipment_instruction s ON s.id = CAST(o.aggregate_id AS UNSIGNED)
WHERE s.id IS NULL

UNION ALL
-- check: sales.outbox.event_type_topic_mismatch
SELECT 'sales.outbox.event_type_topic_mismatch',
       CONCAT('outbox_event.id=', o.id, ' event_type=', o.event_type, ' topic=', o.topic)
FROM erp_sales.outbox_event o
WHERE o.event_type <> 'SalesShipmentRequestedV1'
   OR o.topic <> 'erp-sales-shipment-requested'

UNION ALL
-- check: sales.outbox.message_key_mismatch
SELECT 'sales.outbox.message_key_mismatch',
       CONCAT('outbox_event.id=', o.id, ' message_key=', o.message_key,
              ' shipment_no=', IFNULL(s.shipment_no, 'NULL'))
FROM erp_sales.outbox_event o
LEFT JOIN erp_sales.shipment_instruction s ON s.id = CAST(o.aggregate_id AS UNSIGNED)
WHERE s.id IS NULL OR o.message_key <> s.shipment_no

UNION ALL
-- check: sales.outbox.identity_format
SELECT 'sales.outbox.identity_format',
       CONCAT('outbox_event.id=', o.id, ' event_id=', o.event_id,
              ' aggregate_id=', o.aggregate_id, ' event_version=', o.event_version)
FROM erp_sales.outbox_event o
WHERE o.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR o.aggregate_id NOT REGEXP '^[1-9][0-9]*$'
   OR o.event_version <> 1

UNION ALL
-- check: sales.outbox.envelope_mismatch
SELECT 'sales.outbox.envelope_mismatch',
       CONCAT('outbox_event.id=', o.id, ' event_id=', o.event_id)
FROM erp_sales.outbox_event o
WHERE COALESCE(o.payload->>'$.eventId', '') <> o.event_id
   OR COALESCE(o.payload->>'$.eventType', '') <> o.event_type
   OR COALESCE(o.payload->>'$.eventVersion', '') <> CAST(o.event_version AS CHAR)
   OR COALESCE(o.payload->>'$.aggregateType', '') <> o.aggregate_type
   OR COALESCE(o.payload->>'$.aggregateId', '') <> o.aggregate_id
   OR COALESCE(o.payload->>'$.traceId', '') <> o.trace_id
   OR COALESCE(o.payload->>'$.occurredAt', '') = ''

UNION ALL
-- check: sales.outbox.trace_context_invalid
SELECT 'sales.outbox.trace_context_invalid',
       CONCAT('outbox_event.id=', o.id, ' trace_id=', o.trace_id,
              ' traceparent=', o.traceparent)
FROM erp_sales.outbox_event o
WHERE o.trace_id NOT REGEXP '^[0-9a-f]{32}$'
   OR o.traceparent NOT REGEXP '^00-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}$'

UNION ALL
-- check: sales.outbox.status_published_at_mismatch
SELECT 'sales.outbox.status_published_at_mismatch',
       CONCAT('outbox_event.id=', o.id, ' status=', o.status,
              ' published_at=', IFNULL(o.published_at, 'NULL'))
FROM erp_sales.outbox_event o
WHERE (o.status = 'PUBLISHED' AND o.published_at IS NULL)
   OR (o.status = 'NEW' AND o.published_at IS NOT NULL)

UNION ALL
-- check: sales.outbox.duplicate_event_identity
SELECT 'sales.outbox.duplicate_event_identity',
       CONCAT('aggregate_type=', d.aggregate_type, ' aggregate_id=', d.aggregate_id,
              ' event_type=', d.event_type, ' count=', d.row_count)
FROM (
    SELECT aggregate_type, aggregate_id, event_type, COUNT(*) AS row_count
    FROM erp_sales.outbox_event
    GROUP BY aggregate_type, aggregate_id, event_type
    HAVING COUNT(*) > 1
) d

UNION ALL
-- check: sales.inbox.consumer_event_mismatch
-- An inbox event that has no producer outbox row is treated as an operator or
-- acceptance-test injection (for example the late-result replay in p4-smoke).
-- When the same event id exists in any producer schema, the producer, consumer
-- and event type must match exactly.
SELECT 'sales.inbox.consumer_event_mismatch',
       CONCAT('inbox_message.id=', i.id, ' consumer_name=', i.consumer_name,
              ' event_id=', i.event_id)
FROM erp_sales.inbox_message i
WHERE (EXISTS (SELECT 1 FROM erp_sales.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_purchase.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_inventory.outbox_event o WHERE o.event_id = i.event_id))
  AND NOT (
    (i.consumer_name = 'erp-crm-sales-shipment-completed' AND EXISTS (
        SELECT 1 FROM erp_inventory.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'SalesShipmentCompletedV1'))
    OR (i.consumer_name = 'erp-crm-sales-shipment-failed' AND EXISTS (
        SELECT 1 FROM erp_inventory.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'SalesShipmentFailedV1'))
)

UNION ALL
-- check: sales.inbox.event_id_format
SELECT 'sales.inbox.event_id_format',
       CONCAT('inbox_message.id=', i.id, ' event_id=', i.event_id)
FROM erp_sales.inbox_message i
WHERE i.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

UNION ALL
-- check: sales.inbox.payload_hash_invalid
SELECT 'sales.inbox.payload_hash_invalid',
       CONCAT('inbox_message.id=', i.id, ' payload_hash=', i.payload_hash)
FROM erp_sales.inbox_message i
WHERE i.payload_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: sales.idempotency.user_orphan
SELECT 'sales.idempotency.user_orphan',
       CONCAT('idempotency_record.id=', r.id, ' user_id=', r.user_id)
FROM erp_sales.idempotency_record r
LEFT JOIN erp_system.sys_user u ON u.id = r.user_id
WHERE u.id IS NULL

UNION ALL
-- check: sales.idempotency.status_snapshot_mismatch
SELECT 'sales.idempotency.status_snapshot_mismatch',
       CONCAT('idempotency_record.id=', r.id, ' status=', r.status)
FROM erp_sales.idempotency_record r
WHERE (r.status = 'COMPLETED' AND r.response_snapshot IS NULL)
   OR (r.status IN ('IN_PROGRESS', 'FAILED') AND r.response_snapshot IS NOT NULL)

UNION ALL
-- check: sales.idempotency.hash_format
SELECT 'sales.idempotency.hash_format',
       CONCAT('idempotency_record.id=', r.id, ' request_hash=', r.request_hash)
FROM erp_sales.idempotency_record r
WHERE r.request_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: purchase.order.supplier_orphan
SELECT 'purchase.order.supplier_orphan',
       CONCAT('purchase_order.id=', o.id, ' supplier_id=', o.supplier_id)
FROM erp_purchase.purchase_order o
LEFT JOIN erp_purchase.pur_supplier s ON s.id = o.supplier_id
WHERE s.id IS NULL

UNION ALL
-- check: purchase.order.current_receipt_orphan
SELECT 'purchase.order.current_receipt_orphan',
       CONCAT('purchase_order.id=', o.id, ' current_receipt_id=', o.current_receipt_id)
FROM erp_purchase.purchase_order o
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = o.current_receipt_id
WHERE o.current_receipt_id IS NOT NULL AND r.id IS NULL

UNION ALL
-- check: purchase.order.current_receipt_owner_mismatch
SELECT 'purchase.order.current_receipt_owner_mismatch',
       CONCAT('purchase_order.id=', o.id, ' current_receipt_id=', o.current_receipt_id,
              ' receipt_purchase_order_id=', r.purchase_order_id)
FROM erp_purchase.purchase_order o
JOIN erp_purchase.receipt_instruction r ON r.id = o.current_receipt_id
WHERE r.purchase_order_id <> o.id

UNION ALL
-- check: purchase.order.current_receipt_warehouse_mismatch
SELECT 'purchase.order.current_receipt_warehouse_mismatch',
       CONCAT('purchase_order.id=', o.id, ' warehouse_id=', o.warehouse_id,
              ' receipt_warehouse_id=', r.warehouse_id)
FROM erp_purchase.purchase_order o
JOIN erp_purchase.receipt_instruction r ON r.id = o.current_receipt_id
WHERE r.warehouse_id <> o.warehouse_id

UNION ALL
-- check: purchase.order.state_receipt_mismatch
SELECT 'purchase.order.state_receipt_mismatch',
       CONCAT('purchase_order.id=', o.id, ' status=', o.status,
              ' current_receipt_id=', IFNULL(o.current_receipt_id, 'NULL'),
              ' receipt_status=', IFNULL(r.status, 'NULL'))
FROM erp_purchase.purchase_order o
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = o.current_receipt_id
WHERE (o.status = 'RECEIVING' AND (r.id IS NULL OR r.status <> 'PROCESSING'))
   OR (o.status = 'RECEIVED' AND (r.id IS NULL OR r.status <> 'SUCCEEDED'))
   OR (o.status = 'APPROVED' AND r.status IN ('PROCESSING', 'SUCCEEDED'))
   OR (o.status = 'CANCELLED' AND r.status IN ('PROCESSING', 'SUCCEEDED'))
   OR (o.status = 'DRAFT' AND o.current_receipt_id IS NOT NULL)

UNION ALL
-- check: purchase.order.multiple_processing_receipts
SELECT 'purchase.order.multiple_processing_receipts',
       CONCAT('purchase_order_id=', r.purchase_order_id, ' processing_count=', COUNT(*))
FROM erp_purchase.receipt_instruction r
WHERE r.status = 'PROCESSING'
GROUP BY r.purchase_order_id
HAVING COUNT(*) > 1

UNION ALL
-- check: purchase.order.line_count_zero
SELECT 'purchase.order.line_count_zero',
       CONCAT('purchase_order.id=', o.id, ' order_no=', o.order_no)
FROM erp_purchase.purchase_order o
LEFT JOIN erp_purchase.purchase_order_line l ON l.order_id = o.id
GROUP BY o.id, o.order_no
HAVING COUNT(l.id) = 0

UNION ALL
-- check: purchase.order_line.order_orphan
SELECT 'purchase.order_line.order_orphan',
       CONCAT('purchase_order_line.id=', l.id, ' order_id=', l.order_id)
FROM erp_purchase.purchase_order_line l
LEFT JOIN erp_purchase.purchase_order o ON o.id = l.order_id
WHERE o.id IS NULL

UNION ALL
-- check: purchase.order_line.amount_mismatch
SELECT 'purchase.order_line.amount_mismatch',
       CONCAT('purchase_order_line.id=', l.id, ' line_amount=', l.line_amount,
              ' expected=', ROUND(l.quantity * l.unit_price, 2))
FROM erp_purchase.purchase_order_line l
WHERE l.line_amount <> ROUND(l.quantity * l.unit_price, 2)

UNION ALL
-- check: purchase.order.total_amount_mismatch
SELECT 'purchase.order.total_amount_mismatch',
       CONCAT('purchase_order.id=', o.id, ' total_amount=', o.total_amount,
              ' line_sum=', COALESCE(line_totals.total, 0))
FROM erp_purchase.purchase_order o
LEFT JOIN (
    SELECT order_id, SUM(line_amount) AS total
    FROM erp_purchase.purchase_order_line
    GROUP BY order_id
) line_totals ON line_totals.order_id = o.id
WHERE o.total_amount <> COALESCE(line_totals.total, 0)

UNION ALL
-- check: purchase.receipt.order_orphan
SELECT 'purchase.receipt.order_orphan',
       CONCAT('receipt_instruction.id=', r.id, ' purchase_order_id=', r.purchase_order_id)
FROM erp_purchase.receipt_instruction r
LEFT JOIN erp_purchase.purchase_order o ON o.id = r.purchase_order_id
WHERE o.id IS NULL

UNION ALL
-- check: purchase.receipt.warehouse_mismatch
SELECT 'purchase.receipt.warehouse_mismatch',
       CONCAT('receipt_instruction.id=', r.id, ' warehouse_id=', r.warehouse_id,
              ' order_warehouse_id=', o.warehouse_id)
FROM erp_purchase.receipt_instruction r
JOIN erp_purchase.purchase_order o ON o.id = r.purchase_order_id
WHERE r.warehouse_id <> o.warehouse_id

UNION ALL
-- check: purchase.order.received_ledger_mismatch
SELECT 'purchase.order.received_ledger_mismatch',
       CONCAT('purchase_order.id=', po.id, ' current_receipt_id=', po.current_receipt_id,
              ' order_lines=', COALESCE(line_counts.line_count, 0),
              ' received_ledger_rows=', COALESCE(l.ledger_count, 0))
FROM erp_purchase.purchase_order po
LEFT JOIN (
    SELECT order_id, COUNT(*) AS line_count
    FROM erp_purchase.purchase_order_line
    GROUP BY order_id
) line_counts ON line_counts.order_id = po.id
LEFT JOIN (
    SELECT l.biz_id, COUNT(*) AS ledger_count
    FROM erp_inventory.inv_stock_ledger l
    WHERE l.movement_type = 'PURCHASE_RECEIVE' AND l.biz_type = 'PURCHASE_RECEIPT'
    GROUP BY l.biz_id
) l ON l.biz_id = po.current_receipt_id
WHERE po.status = 'RECEIVED'
  AND COALESCE(l.ledger_count, 0) <> COALESCE(line_counts.line_count, 0)

UNION ALL
-- check: purchase.cross_ref.user_orphan
SELECT 'purchase.cross_ref.user_orphan',
       CONCAT('purchase_order.id=', o.id, ' created_by=', o.created_by)
FROM erp_purchase.purchase_order o
LEFT JOIN erp_system.sys_user u ON u.id = o.created_by
WHERE u.id IS NULL

UNION ALL
-- check: purchase.cross_ref.warehouse_orphan
SELECT 'purchase.cross_ref.warehouse_orphan',
       CONCAT('table=', refs.source_table, ' id=', refs.source_id, ' warehouse_id=', refs.warehouse_id)
FROM (
    SELECT 'purchase_order.warehouse_id' AS source_table, id AS source_id, warehouse_id
    FROM erp_purchase.purchase_order
    UNION ALL
    SELECT 'receipt_instruction.warehouse_id', id, warehouse_id
    FROM erp_purchase.receipt_instruction
) refs
LEFT JOIN erp_inventory.inv_warehouse w ON w.id = refs.warehouse_id
WHERE w.id IS NULL

UNION ALL
-- check: purchase.cross_ref.item_orphan
SELECT 'purchase.cross_ref.item_orphan',
       CONCAT('purchase_order_line.id=', l.id, ' item_id=', l.item_id)
FROM erp_purchase.purchase_order_line l
LEFT JOIN erp_inventory.inv_item i ON i.id = l.item_id
WHERE i.id IS NULL

UNION ALL
-- check: purchase.outbox.aggregate_type_invalid
SELECT 'purchase.outbox.aggregate_type_invalid',
       CONCAT('outbox_event.id=', o.id, ' aggregate_type=', o.aggregate_type,
              ' event_type=', o.event_type)
FROM erp_purchase.outbox_event o
WHERE o.aggregate_type <> 'RECEIPT'

UNION ALL
-- check: purchase.outbox.aggregate_orphan
SELECT 'purchase.outbox.aggregate_orphan',
       CONCAT('outbox_event.id=', o.id, ' aggregate_id=', o.aggregate_id)
FROM erp_purchase.outbox_event o
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = CAST(o.aggregate_id AS UNSIGNED)
WHERE r.id IS NULL

UNION ALL
-- check: purchase.outbox.event_type_topic_mismatch
SELECT 'purchase.outbox.event_type_topic_mismatch',
       CONCAT('outbox_event.id=', o.id, ' event_type=', o.event_type, ' topic=', o.topic)
FROM erp_purchase.outbox_event o
WHERE o.event_type <> 'PurchaseReceiptRequestedV1'
   OR o.topic <> 'erp-purchase-receipt-requested'

UNION ALL
-- check: purchase.outbox.message_key_mismatch
SELECT 'purchase.outbox.message_key_mismatch',
       CONCAT('outbox_event.id=', o.id, ' message_key=', o.message_key,
              ' receipt_no=', IFNULL(r.receipt_no, 'NULL'))
FROM erp_purchase.outbox_event o
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = CAST(o.aggregate_id AS UNSIGNED)
WHERE r.id IS NULL OR o.message_key <> r.receipt_no

UNION ALL
-- check: purchase.outbox.identity_format
SELECT 'purchase.outbox.identity_format',
       CONCAT('outbox_event.id=', o.id, ' event_id=', o.event_id,
              ' aggregate_id=', o.aggregate_id, ' event_version=', o.event_version)
FROM erp_purchase.outbox_event o
WHERE o.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR o.aggregate_id NOT REGEXP '^[1-9][0-9]*$'
   OR o.event_version <> 1

UNION ALL
-- check: purchase.outbox.envelope_mismatch
SELECT 'purchase.outbox.envelope_mismatch',
       CONCAT('outbox_event.id=', o.id, ' event_id=', o.event_id)
FROM erp_purchase.outbox_event o
WHERE COALESCE(o.payload->>'$.eventId', '') <> o.event_id
   OR COALESCE(o.payload->>'$.eventType', '') <> o.event_type
   OR COALESCE(o.payload->>'$.eventVersion', '') <> CAST(o.event_version AS CHAR)
   OR COALESCE(o.payload->>'$.aggregateType', '') <> o.aggregate_type
   OR COALESCE(o.payload->>'$.aggregateId', '') <> o.aggregate_id
   OR COALESCE(o.payload->>'$.traceId', '') <> o.trace_id
   OR COALESCE(o.payload->>'$.occurredAt', '') = ''

UNION ALL
-- check: purchase.outbox.trace_context_invalid
SELECT 'purchase.outbox.trace_context_invalid',
       CONCAT('outbox_event.id=', o.id, ' trace_id=', o.trace_id,
              ' traceparent=', o.traceparent)
FROM erp_purchase.outbox_event o
WHERE o.trace_id NOT REGEXP '^[0-9a-f]{32}$'
   OR o.traceparent NOT REGEXP '^00-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}$'

UNION ALL
-- check: purchase.outbox.status_published_at_mismatch
SELECT 'purchase.outbox.status_published_at_mismatch',
       CONCAT('outbox_event.id=', o.id, ' status=', o.status,
              ' published_at=', IFNULL(o.published_at, 'NULL'))
FROM erp_purchase.outbox_event o
WHERE (o.status = 'PUBLISHED' AND o.published_at IS NULL)
   OR (o.status = 'NEW' AND o.published_at IS NOT NULL)

UNION ALL
-- check: purchase.outbox.duplicate_event_identity
SELECT 'purchase.outbox.duplicate_event_identity',
       CONCAT('aggregate_type=', d.aggregate_type, ' aggregate_id=', d.aggregate_id,
              ' event_type=', d.event_type, ' count=', d.row_count)
FROM (
    SELECT aggregate_type, aggregate_id, event_type, COUNT(*) AS row_count
    FROM erp_purchase.outbox_event
    GROUP BY aggregate_type, aggregate_id, event_type
    HAVING COUNT(*) > 1
) d

UNION ALL
-- check: purchase.inbox.consumer_event_mismatch
SELECT 'purchase.inbox.consumer_event_mismatch',
       CONCAT('inbox_message.id=', i.id, ' consumer_name=', i.consumer_name,
              ' event_id=', i.event_id)
FROM erp_purchase.inbox_message i
WHERE (EXISTS (SELECT 1 FROM erp_sales.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_purchase.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_inventory.outbox_event o WHERE o.event_id = i.event_id))
  AND NOT (
    (i.consumer_name = 'erp-purchase-receipt-completed-purchase' AND EXISTS (
        SELECT 1 FROM erp_inventory.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'PurchaseReceiptCompletedV1'))
    OR (i.consumer_name = 'erp-purchase-receipt-failed-purchase' AND EXISTS (
        SELECT 1 FROM erp_inventory.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'PurchaseReceiptFailedV1'))
)

UNION ALL
-- check: purchase.inbox.event_id_format
SELECT 'purchase.inbox.event_id_format',
       CONCAT('inbox_message.id=', i.id, ' event_id=', i.event_id)
FROM erp_purchase.inbox_message i
WHERE i.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

UNION ALL
-- check: purchase.inbox.payload_hash_invalid
SELECT 'purchase.inbox.payload_hash_invalid',
       CONCAT('inbox_message.id=', i.id, ' payload_hash=', i.payload_hash)
FROM erp_purchase.inbox_message i
WHERE i.payload_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: purchase.idempotency.user_orphan
SELECT 'purchase.idempotency.user_orphan',
       CONCAT('idempotency_record.id=', r.id, ' user_id=', r.user_id)
FROM erp_purchase.idempotency_record r
LEFT JOIN erp_system.sys_user u ON u.id = r.user_id
WHERE u.id IS NULL

UNION ALL
-- check: purchase.idempotency.status_snapshot_mismatch
SELECT 'purchase.idempotency.status_snapshot_mismatch',
       CONCAT('idempotency_record.id=', r.id, ' status=', r.status)
FROM erp_purchase.idempotency_record r
WHERE (r.status = 'COMPLETED' AND r.response_snapshot IS NULL)
   OR (r.status IN ('IN_PROGRESS', 'FAILED') AND r.response_snapshot IS NOT NULL)

UNION ALL
-- check: purchase.idempotency.hash_format
SELECT 'purchase.idempotency.hash_format',
       CONCAT('idempotency_record.id=', r.id, ' request_hash=', r.request_hash)
FROM erp_purchase.idempotency_record r
WHERE r.request_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: inventory.stock.item_orphan
SELECT 'inventory.stock.item_orphan',
       CONCAT('inv_stock.id=', s.id, ' item_id=', s.item_id)
FROM erp_inventory.inv_stock s
LEFT JOIN erp_inventory.inv_item i ON i.id = s.item_id
WHERE i.id IS NULL

UNION ALL
-- check: inventory.stock.warehouse_orphan
SELECT 'inventory.stock.warehouse_orphan',
       CONCAT('inv_stock.id=', s.id, ' warehouse_id=', s.warehouse_id)
FROM erp_inventory.inv_stock s
LEFT JOIN erp_inventory.inv_warehouse w ON w.id = s.warehouse_id
WHERE w.id IS NULL

UNION ALL
-- check: inventory.stock.quantity_invalid
SELECT 'inventory.stock.quantity_invalid',
       CONCAT('inv_stock.id=', s.id, ' item_id=', s.item_id, ' warehouse_id=', s.warehouse_id,
              ' on_hand=', s.on_hand_qty, ' reserved=', s.reserved_qty,
              ' available=', s.on_hand_qty - s.reserved_qty)
FROM erp_inventory.inv_stock s
WHERE s.on_hand_qty < 0
   OR s.reserved_qty < 0
   OR s.on_hand_qty - s.reserved_qty < 0

UNION ALL
-- check: inventory.stock.on_hand_ledger_mismatch
SELECT 'inventory.stock.on_hand_ledger_mismatch',
       CONCAT('inv_stock.id=', s.id, ' item_id=', s.item_id, ' warehouse_id=', s.warehouse_id,
              ' on_hand=', s.on_hand_qty, ' ledger_sum=', COALESCE(ledger.on_hand_sum, 0))
FROM erp_inventory.inv_stock s
LEFT JOIN (
    SELECT item_id, warehouse_id, SUM(on_hand_delta) AS on_hand_sum
    FROM erp_inventory.inv_stock_ledger
    GROUP BY item_id, warehouse_id
) ledger ON ledger.item_id = s.item_id AND ledger.warehouse_id = s.warehouse_id
WHERE s.on_hand_qty <> COALESCE(ledger.on_hand_sum, 0)

UNION ALL
-- check: inventory.stock.reserved_ledger_mismatch
SELECT 'inventory.stock.reserved_ledger_mismatch',
       CONCAT('inv_stock.id=', s.id, ' item_id=', s.item_id, ' warehouse_id=', s.warehouse_id,
              ' reserved=', s.reserved_qty, ' ledger_sum=', COALESCE(ledger.reserved_sum, 0))
FROM erp_inventory.inv_stock s
LEFT JOIN (
    SELECT item_id, warehouse_id, SUM(reserved_delta) AS reserved_sum
    FROM erp_inventory.inv_stock_ledger
    GROUP BY item_id, warehouse_id
) ledger ON ledger.item_id = s.item_id AND ledger.warehouse_id = s.warehouse_id
WHERE s.reserved_qty <> COALESCE(ledger.reserved_sum, 0)

UNION ALL
-- check: inventory.stock.reserved_reservation_mismatch
SELECT 'inventory.stock.reserved_reservation_mismatch',
       CONCAT('inv_stock.id=', s.id, ' item_id=', s.item_id, ' warehouse_id=', s.warehouse_id,
              ' reserved=', s.reserved_qty, ' reservation_sum=', COALESCE(reserved.total, 0))
FROM erp_inventory.inv_stock s
LEFT JOIN (
    SELECT item_id, warehouse_id, SUM(quantity) AS total
    FROM erp_inventory.inv_stock_reservation
    WHERE status = 'RESERVED'
    GROUP BY item_id, warehouse_id
) reserved ON reserved.item_id = s.item_id AND reserved.warehouse_id = s.warehouse_id
WHERE s.reserved_qty <> COALESCE(reserved.total, 0)

UNION ALL
-- check: inventory.ledger.stock_row_missing
SELECT 'inventory.ledger.stock_row_missing',
       CONCAT('item_id=', ledger.item_id, ' warehouse_id=', ledger.warehouse_id,
              ' ledger_rows=', ledger.row_count)
FROM (
    SELECT item_id, warehouse_id, COUNT(*) AS row_count
    FROM erp_inventory.inv_stock_ledger
    GROUP BY item_id, warehouse_id
) ledger
LEFT JOIN erp_inventory.inv_stock s ON s.item_id = ledger.item_id AND s.warehouse_id = ledger.warehouse_id
WHERE s.id IS NULL

UNION ALL
-- check: inventory.reservation.item_orphan
SELECT 'inventory.reservation.item_orphan',
       CONCAT('inv_stock_reservation.id=', r.id, ' item_id=', r.item_id)
FROM erp_inventory.inv_stock_reservation r
LEFT JOIN erp_inventory.inv_item i ON i.id = r.item_id
WHERE i.id IS NULL

UNION ALL
-- check: inventory.reservation.warehouse_orphan
SELECT 'inventory.reservation.warehouse_orphan',
       CONCAT('inv_stock_reservation.id=', r.id, ' warehouse_id=', r.warehouse_id)
FROM erp_inventory.inv_stock_reservation r
LEFT JOIN erp_inventory.inv_warehouse w ON w.id = r.warehouse_id
WHERE w.id IS NULL

UNION ALL
-- check: inventory.reservation.owner_type_invalid
SELECT 'inventory.reservation.owner_type_invalid',
       CONCAT('inv_stock_reservation.id=', r.id, ' owner_type=', r.owner_type)
FROM erp_inventory.inv_stock_reservation r
WHERE r.owner_type NOT IN ('SALES_ORDER', 'MANUFACTURING_ORDER')

UNION ALL
-- check: inventory.reservation.sales_owner_mismatch
SELECT 'inventory.reservation.sales_owner_mismatch',
       CONCAT('inv_stock_reservation.id=', r.id, ' owner_id=', r.owner_id,
              ' owner_line_id=', r.owner_line_id, ' request_id=', r.request_id)
FROM erp_inventory.inv_stock_reservation r
LEFT JOIN erp_sales.sales_order o ON r.owner_type = 'SALES_ORDER' AND o.id = r.owner_id
LEFT JOIN erp_sales.sales_order_line l ON r.owner_type = 'SALES_ORDER' AND l.id = r.owner_line_id
WHERE r.owner_type = 'SALES_ORDER'
  AND (o.id IS NULL
       OR l.id IS NULL
       OR l.order_id <> o.id
       OR l.item_id <> r.item_id
       OR o.warehouse_id <> r.warehouse_id
       OR l.quantity <> r.quantity
       OR r.request_id <> CONCAT('SO-CONFIRM:', o.id))

UNION ALL
-- check: inventory.reservation.manufacturing_owner_mismatch
SELECT 'inventory.reservation.manufacturing_owner_mismatch',
       CONCAT('inv_stock_reservation.id=', r.id, ' owner_id=', r.owner_id,
              ' owner_line_id=', r.owner_line_id, ' request_id=', r.request_id)
FROM erp_inventory.inv_stock_reservation r
LEFT JOIN erp_inventory.mes_production_order o
    ON r.owner_type = 'MANUFACTURING_ORDER' AND o.id = r.owner_id
LEFT JOIN erp_inventory.mes_production_material m
    ON r.owner_type = 'MANUFACTURING_ORDER' AND m.id = r.owner_line_id
WHERE r.owner_type = 'MANUFACTURING_ORDER'
  AND (o.id IS NULL
       OR m.id IS NULL
       OR m.production_order_id <> o.id
       OR m.component_item_id <> r.item_id
       OR o.warehouse_id <> r.warehouse_id
       OR m.required_qty <> r.quantity
       OR r.request_id <> CONCAT('MO-RELEASE:', o.id))

UNION ALL
-- check: inventory.reservation.reserved_status_owner_mismatch
SELECT 'inventory.reservation.reserved_status_owner_mismatch',
       CONCAT('inv_stock_reservation.id=', r.id, ' owner_type=', r.owner_type,
              ' owner_id=', r.owner_id)
FROM erp_inventory.inv_stock_reservation r
LEFT JOIN erp_sales.sales_order so
    ON r.owner_type = 'SALES_ORDER' AND so.id = r.owner_id
LEFT JOIN erp_inventory.mes_production_order mo
    ON r.owner_type = 'MANUFACTURING_ORDER' AND mo.id = r.owner_id
WHERE r.status = 'RESERVED'
  AND ((r.owner_type = 'SALES_ORDER' AND (so.id IS NULL OR so.status NOT IN ('CONFIRMED', 'SHIPPING')))
       OR (r.owner_type = 'MANUFACTURING_ORDER'
           AND (mo.id IS NULL OR mo.status NOT IN ('RELEASED', 'IN_PROGRESS'))))

UNION ALL
-- check: inventory.reservation.status_owner_mismatch
SELECT 'inventory.reservation.status_owner_mismatch',
       CONCAT('inv_stock_reservation.id=', r.id, ' owner_type=', r.owner_type,
              ' owner_id=', r.owner_id, ' status=', r.status)
FROM erp_inventory.inv_stock_reservation r
LEFT JOIN erp_sales.sales_order so
    ON r.owner_type = 'SALES_ORDER' AND so.id = r.owner_id
LEFT JOIN erp_inventory.mes_production_order mo
    ON r.owner_type = 'MANUFACTURING_ORDER' AND mo.id = r.owner_id
WHERE (r.owner_type = 'SALES_ORDER' AND (
          (r.status = 'CONSUMED' AND so.status NOT IN ('SHIPPING', 'SHIPPED'))
          OR (r.status = 'RELEASED' AND so.status <> 'CANCELLED')))
   OR (r.owner_type = 'MANUFACTURING_ORDER' AND (
          (r.status = 'CONSUMED' AND mo.status NOT IN ('IN_PROGRESS', 'COMPLETED'))
          OR (r.status = 'RELEASED' AND mo.status <> 'CANCELLED')))

UNION ALL
-- check: inventory.ledger.item_or_warehouse_orphan
SELECT 'inventory.ledger.item_or_warehouse_orphan',
       CONCAT('inv_stock_ledger.id=', l.id, ' item_id=', l.item_id,
              ' warehouse_id=', l.warehouse_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_inventory.inv_item i ON i.id = l.item_id
LEFT JOIN erp_inventory.inv_warehouse w ON w.id = l.warehouse_id
WHERE i.id IS NULL OR w.id IS NULL

UNION ALL
-- check: inventory.ledger.biz_type_mismatch
SELECT 'inventory.ledger.biz_type_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' movement_type=', l.movement_type,
              ' biz_type=', l.biz_type)
FROM erp_inventory.inv_stock_ledger l
WHERE (l.movement_type IN ('SALES_RESERVE', 'SALES_RELEASE') AND l.biz_type <> 'SALES_ORDER')
   OR (l.movement_type = 'SALES_SHIP' AND l.biz_type <> 'SALES_SHIPMENT')
   OR (l.movement_type = 'PURCHASE_RECEIVE' AND l.biz_type <> 'PURCHASE_RECEIPT')
   OR (l.movement_type IN ('PRODUCTION_RESERVE', 'PRODUCTION_RELEASE',
                           'PRODUCTION_ISSUE', 'PRODUCTION_COMPLETE')
       AND l.biz_type <> 'MANUFACTURING_ORDER')
   OR (l.movement_type = 'OPENING_BALANCE' AND l.biz_type <> 'OPENING_BALANCE')

UNION ALL
-- check: inventory.ledger.sales_order_biz_orphan
SELECT 'inventory.ledger.sales_order_biz_orphan',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_sales.sales_order o ON o.id = CAST(l.biz_id AS UNSIGNED)
WHERE l.movement_type IN ('SALES_RESERVE', 'SALES_RELEASE') AND o.id IS NULL

UNION ALL
-- check: inventory.ledger.sales_order_line_mismatch
SELECT 'inventory.ledger.sales_order_line_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' movement_type=', l.movement_type,
              ' request_id=', l.request_id, ' biz_id=', l.biz_id,
              ' biz_line_id=', IFNULL(l.biz_line_id, 'NULL'))
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_sales.sales_order o ON o.id = CAST(l.biz_id AS UNSIGNED)
LEFT JOIN erp_sales.sales_order_line line
    ON line.id = l.biz_line_id AND line.order_id = o.id
WHERE l.movement_type IN ('SALES_RESERVE', 'SALES_RELEASE')
  AND (o.id IS NULL
       OR line.id IS NULL
       OR line.item_id <> l.item_id
       OR o.warehouse_id <> l.warehouse_id
       OR (l.movement_type = 'SALES_RESERVE'
           AND (l.request_id <> CONCAT('SO-CONFIRM:', o.id)
                OR l.on_hand_delta <> 0
                OR l.reserved_delta <> line.quantity))
       OR (l.movement_type = 'SALES_RELEASE'
           AND (l.request_id <> CONCAT('SO-CANCEL:', o.id)
                OR l.on_hand_delta <> 0
                OR l.reserved_delta <> -line.quantity)))

UNION ALL
-- check: inventory.ledger.sales_shipment_biz_orphan
SELECT 'inventory.ledger.sales_shipment_biz_orphan',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_sales.shipment_instruction s ON s.id = CAST(l.biz_id AS UNSIGNED)
WHERE l.movement_type = 'SALES_SHIP' AND s.id IS NULL

UNION ALL
-- check: inventory.ledger.sales_shipment_line_mismatch
SELECT 'inventory.ledger.sales_shipment_line_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id,
              ' biz_line_id=', IFNULL(l.biz_line_id, 'NULL'))
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_sales.shipment_instruction s ON s.id = CAST(l.biz_id AS UNSIGNED)
LEFT JOIN erp_sales.sales_order_line line
    ON line.id = l.biz_line_id AND line.order_id = s.sales_order_id
WHERE l.movement_type = 'SALES_SHIP'
  AND (s.id IS NULL
       OR line.id IS NULL
       OR line.item_id <> l.item_id
       OR s.warehouse_id <> l.warehouse_id
       OR l.on_hand_delta <> -line.quantity
       OR l.reserved_delta <> -line.quantity)

UNION ALL
-- check: inventory.ledger.purchase_receipt_biz_orphan
SELECT 'inventory.ledger.purchase_receipt_biz_orphan',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = CAST(l.biz_id AS UNSIGNED)
WHERE l.movement_type = 'PURCHASE_RECEIVE' AND r.id IS NULL

UNION ALL
-- check: inventory.ledger.purchase_receipt_line_mismatch
SELECT 'inventory.ledger.purchase_receipt_line_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id,
              ' biz_line_id=', IFNULL(l.biz_line_id, 'NULL'))
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = CAST(l.biz_id AS UNSIGNED)
LEFT JOIN erp_purchase.purchase_order_line line
    ON line.id = l.biz_line_id AND line.order_id = r.purchase_order_id
WHERE l.movement_type = 'PURCHASE_RECEIVE'
  AND (r.id IS NULL
       OR line.id IS NULL
       OR line.item_id <> l.item_id
       OR r.warehouse_id <> l.warehouse_id
       OR l.on_hand_delta <> line.quantity
       OR l.reserved_delta <> 0)

UNION ALL
-- check: inventory.ledger.production_biz_orphan
SELECT 'inventory.ledger.production_biz_orphan',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_inventory.mes_production_order o ON o.id = CAST(l.biz_id AS UNSIGNED)
WHERE l.movement_type IN ('PRODUCTION_RESERVE', 'PRODUCTION_RELEASE',
                          'PRODUCTION_ISSUE', 'PRODUCTION_COMPLETE')
  AND o.id IS NULL

UNION ALL
-- check: inventory.ledger.production_material_mismatch
SELECT 'inventory.ledger.production_material_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' movement_type=', l.movement_type,
              ' biz_id=', l.biz_id, ' biz_line_id=', IFNULL(l.biz_line_id, 'NULL'))
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_inventory.mes_production_order o ON o.id = CAST(l.biz_id AS UNSIGNED)
LEFT JOIN erp_inventory.mes_production_material m
    ON m.id = l.biz_line_id AND m.production_order_id = o.id
WHERE l.movement_type IN ('PRODUCTION_RESERVE', 'PRODUCTION_RELEASE', 'PRODUCTION_ISSUE')
  AND (o.id IS NULL
       OR m.id IS NULL
       OR m.component_item_id <> l.item_id
       OR o.warehouse_id <> l.warehouse_id
       OR (l.movement_type = 'PRODUCTION_RESERVE'
           AND (l.request_id <> CONCAT('MO-RELEASE:', o.id)
                OR l.on_hand_delta <> 0
                OR l.reserved_delta <> m.required_qty))
       OR (l.movement_type = 'PRODUCTION_RELEASE'
           AND (l.request_id <> CONCAT('MO-CANCEL:', o.id)
                OR l.on_hand_delta <> 0
                OR l.reserved_delta <> -m.required_qty))
       OR (l.movement_type = 'PRODUCTION_ISSUE'
           AND (l.request_id <> CONCAT('MO-ISSUE:', o.id)
                OR l.on_hand_delta <> -m.required_qty
                OR l.reserved_delta <> -m.required_qty)))

UNION ALL
-- check: inventory.ledger.production_complete_mismatch
SELECT 'inventory.ledger.production_complete_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_inventory.mes_production_order o ON o.id = CAST(l.biz_id AS UNSIGNED)
WHERE l.movement_type = 'PRODUCTION_COMPLETE'
  AND (o.id IS NULL
       OR l.biz_line_id IS NOT NULL
       OR l.item_id <> o.product_item_id
       OR l.warehouse_id <> o.warehouse_id
       OR l.on_hand_delta <> o.planned_qty
       OR l.reserved_delta <> 0
       OR l.line_no <> 1
       OR l.request_id <> CONCAT('MO-COMPLETE:', o.id))

UNION ALL
-- check: inventory.ledger.opening_balance_mismatch
SELECT 'inventory.ledger.opening_balance_mismatch',
       CONCAT('inv_stock_ledger.id=', l.id, ' biz_id=', l.biz_id)
FROM erp_inventory.inv_stock_ledger l
LEFT JOIN erp_inventory.inv_stock s ON s.id = CAST(l.biz_id AS UNSIGNED)
WHERE l.movement_type = 'OPENING_BALANCE'
  AND (s.id IS NULL
       OR l.biz_line_id IS NOT NULL
       OR s.item_id <> l.item_id
       OR s.warehouse_id <> l.warehouse_id
       OR l.reserved_delta <> 0
       OR l.on_hand_delta <= 0)

UNION ALL
-- check: inventory.bom.product_orphan
SELECT 'inventory.bom.product_orphan',
       CONCAT('mes_bom.id=', b.id, ' product_item_id=', b.product_item_id)
FROM erp_inventory.mes_bom b
LEFT JOIN erp_inventory.inv_item i ON i.id = b.product_item_id
WHERE i.id IS NULL

UNION ALL
-- check: inventory.bom.product_type_invalid
SELECT 'inventory.bom.product_type_invalid',
       CONCAT('mes_bom.id=', b.id, ' product_item_id=', b.product_item_id,
              ' item_type=', i.item_type)
FROM erp_inventory.mes_bom b
JOIN erp_inventory.inv_item i ON i.id = b.product_item_id
WHERE i.item_type NOT IN ('COMPONENT', 'FINISHED_GOOD')

UNION ALL
-- check: inventory.bom_line.bom_orphan
SELECT 'inventory.bom_line.bom_orphan',
       CONCAT('mes_bom_line.id=', l.id, ' bom_id=', l.bom_id)
FROM erp_inventory.mes_bom_line l
LEFT JOIN erp_inventory.mes_bom b ON b.id = l.bom_id
WHERE b.id IS NULL

UNION ALL
-- check: inventory.bom_line.component_orphan
SELECT 'inventory.bom_line.component_orphan',
       CONCAT('mes_bom_line.id=', l.id, ' component_item_id=', l.component_item_id)
FROM erp_inventory.mes_bom_line l
LEFT JOIN erp_inventory.inv_item i ON i.id = l.component_item_id
WHERE i.id IS NULL

UNION ALL
-- check: inventory.bom_line.component_type_invalid
SELECT 'inventory.bom_line.component_type_invalid',
       CONCAT('mes_bom_line.id=', l.id, ' component_item_id=', l.component_item_id,
              ' item_type=', i.item_type)
FROM erp_inventory.mes_bom_line l
JOIN erp_inventory.inv_item i ON i.id = l.component_item_id
WHERE i.item_type NOT IN ('RAW_MATERIAL', 'COMPONENT')

UNION ALL
-- check: inventory.bom_line.self_component
SELECT 'inventory.bom_line.self_component',
       CONCAT('mes_bom_line.id=', l.id, ' bom_id=', l.bom_id,
              ' component_item_id=', l.component_item_id)
FROM erp_inventory.mes_bom_line l
JOIN erp_inventory.mes_bom b ON b.id = l.bom_id
WHERE l.component_item_id = b.product_item_id

UNION ALL
-- check: inventory.bom.active_without_lines
SELECT 'inventory.bom.active_without_lines',
       CONCAT('mes_bom.id=', b.id, ' product_item_id=', b.product_item_id)
FROM erp_inventory.mes_bom b
LEFT JOIN erp_inventory.mes_bom_line l ON l.bom_id = b.id
WHERE b.status = 'ACTIVE'
GROUP BY b.id, b.product_item_id
HAVING COUNT(l.id) = 0

UNION ALL
-- check: inventory.production_order.product_orphan
SELECT 'inventory.production_order.product_orphan',
       CONCAT('mes_production_order.id=', o.id, ' product_item_id=', o.product_item_id)
FROM erp_inventory.mes_production_order o
LEFT JOIN erp_inventory.inv_item i ON i.id = o.product_item_id
WHERE i.id IS NULL

UNION ALL
-- check: inventory.production_order.warehouse_orphan
SELECT 'inventory.production_order.warehouse_orphan',
       CONCAT('mes_production_order.id=', o.id, ' warehouse_id=', o.warehouse_id)
FROM erp_inventory.mes_production_order o
LEFT JOIN erp_inventory.inv_warehouse w ON w.id = o.warehouse_id
WHERE w.id IS NULL

UNION ALL
-- check: inventory.production_order.bom_mismatch
SELECT 'inventory.production_order.bom_mismatch',
       CONCAT('mes_production_order.id=', o.id, ' bom_id=', o.bom_id,
              ' bom_version=', o.bom_version)
FROM erp_inventory.mes_production_order o
LEFT JOIN erp_inventory.mes_bom b ON b.id = o.bom_id
WHERE b.id IS NULL
   OR b.product_item_id <> o.product_item_id
   OR b.bom_version <> o.bom_version

UNION ALL
-- check: inventory.production_order.non_draft_without_materials
SELECT 'inventory.production_order.non_draft_without_materials',
       CONCAT('mes_production_order.id=', o.id, ' status=', o.status)
FROM erp_inventory.mes_production_order o
LEFT JOIN erp_inventory.mes_production_material m ON m.production_order_id = o.id
WHERE o.status IN ('RELEASED', 'IN_PROGRESS', 'COMPLETED')
GROUP BY o.id, o.status
HAVING COUNT(m.id) = 0

UNION ALL
-- check: inventory.production_order.completed_ledger_missing
SELECT 'inventory.production_order.completed_ledger_missing',
       CONCAT('mes_production_order.id=', o.id, ' complete_ledger_rows=', COUNT(l.id))
FROM erp_inventory.mes_production_order o
LEFT JOIN erp_inventory.inv_stock_ledger l
    ON l.movement_type = 'PRODUCTION_COMPLETE'
   AND l.biz_type = 'MANUFACTURING_ORDER'
   AND l.biz_id = o.id
WHERE o.status = 'COMPLETED'
GROUP BY o.id
HAVING COUNT(l.id) <> 1

UNION ALL
-- check: inventory.production_material.order_orphan
SELECT 'inventory.production_material.order_orphan',
       CONCAT('mes_production_material.id=', m.id,
              ' production_order_id=', m.production_order_id)
FROM erp_inventory.mes_production_material m
LEFT JOIN erp_inventory.mes_production_order o ON o.id = m.production_order_id
WHERE o.id IS NULL

UNION ALL
-- check: inventory.production_material.component_orphan
SELECT 'inventory.production_material.component_orphan',
       CONCAT('mes_production_material.id=', m.id,
              ' component_item_id=', m.component_item_id)
FROM erp_inventory.mes_production_material m
LEFT JOIN erp_inventory.inv_item i ON i.id = m.component_item_id
WHERE i.id IS NULL

UNION ALL
-- check: inventory.production_material.component_type_invalid
SELECT 'inventory.production_material.component_type_invalid',
       CONCAT('mes_production_material.id=', m.id, ' component_item_id=', m.component_item_id,
              ' item_type=', i.item_type)
FROM erp_inventory.mes_production_material m
JOIN erp_inventory.inv_item i ON i.id = m.component_item_id
WHERE i.item_type NOT IN ('RAW_MATERIAL', 'COMPONENT')

UNION ALL
-- check: inventory.production_material.bom_line_missing
SELECT 'inventory.production_material.bom_line_missing',
       CONCAT('mes_production_material.id=', m.id, ' order_id=', m.production_order_id,
              ' component_item_id=', m.component_item_id)
FROM erp_inventory.mes_production_material m
JOIN erp_inventory.mes_production_order o ON o.id = m.production_order_id
LEFT JOIN erp_inventory.mes_bom_line bl
    ON bl.bom_id = o.bom_id AND bl.component_item_id = m.component_item_id
WHERE bl.id IS NULL

UNION ALL
-- check: inventory.production_material.snapshot_quantity_mismatch
SELECT 'inventory.production_material.snapshot_quantity_mismatch',
       CONCAT('mes_production_material.id=', m.id, ' required_qty=', m.required_qty,
              ' expected=', bl.quantity * o.planned_qty)
FROM erp_inventory.mes_production_material m
JOIN erp_inventory.mes_production_order o ON o.id = m.production_order_id
JOIN erp_inventory.mes_bom_line bl
    ON bl.bom_id = o.bom_id AND bl.component_item_id = m.component_item_id
WHERE m.required_qty <> bl.quantity * o.planned_qty

UNION ALL
-- check: inventory.production_material.issued_quantity_invalid
SELECT 'inventory.production_material.issued_quantity_invalid',
       CONCAT('mes_production_material.id=', m.id, ' required_qty=', m.required_qty,
              ' issued_qty=', m.issued_qty)
FROM erp_inventory.mes_production_material m
WHERE m.issued_qty NOT IN (0, m.required_qty)

UNION ALL
-- check: inventory.production_order.bom_line_without_material
SELECT 'inventory.production_order.bom_line_without_material',
       CONCAT('mes_production_order.id=', o.id, ' bom_line_id=', bl.id,
              ' component_item_id=', bl.component_item_id)
FROM erp_inventory.mes_production_order o
JOIN erp_inventory.mes_bom_line bl ON bl.bom_id = o.bom_id
LEFT JOIN erp_inventory.mes_production_material m
    ON m.production_order_id = o.id AND m.component_item_id = bl.component_item_id
WHERE o.status IN ('RELEASED', 'IN_PROGRESS', 'COMPLETED') AND m.id IS NULL

UNION ALL
-- check: inventory.outbox.aggregate_type_invalid
SELECT 'inventory.outbox.aggregate_type_invalid',
       CONCAT('outbox_event.id=', o.id, ' aggregate_type=', o.aggregate_type,
              ' event_type=', o.event_type)
FROM erp_inventory.outbox_event o
WHERE o.aggregate_type NOT IN ('SHIPMENT', 'RECEIPT')

UNION ALL
-- check: inventory.outbox.aggregate_orphan
SELECT 'inventory.outbox.aggregate_orphan',
       CONCAT('outbox_event.id=', o.id, ' aggregate_type=', o.aggregate_type,
              ' aggregate_id=', o.aggregate_id)
FROM erp_inventory.outbox_event o
LEFT JOIN erp_sales.shipment_instruction s
    ON o.aggregate_type = 'SHIPMENT' AND s.id = CAST(o.aggregate_id AS UNSIGNED)
LEFT JOIN erp_purchase.receipt_instruction r
    ON o.aggregate_type = 'RECEIPT' AND r.id = CAST(o.aggregate_id AS UNSIGNED)
WHERE (o.aggregate_type = 'SHIPMENT' AND s.id IS NULL)
   OR (o.aggregate_type = 'RECEIPT' AND r.id IS NULL)

UNION ALL
-- check: inventory.outbox.event_type_topic_mismatch
SELECT 'inventory.outbox.event_type_topic_mismatch',
       CONCAT('outbox_event.id=', o.id, ' event_type=', o.event_type,
              ' aggregate_type=', o.aggregate_type, ' topic=', o.topic)
FROM erp_inventory.outbox_event o
WHERE NOT (
    (o.event_type = 'SalesShipmentCompletedV1' AND o.aggregate_type = 'SHIPMENT'
        AND o.topic = 'erp-sales-shipment-completed')
    OR (o.event_type = 'SalesShipmentFailedV1' AND o.aggregate_type = 'SHIPMENT'
        AND o.topic = 'erp-sales-shipment-failed')
    OR (o.event_type = 'PurchaseReceiptCompletedV1' AND o.aggregate_type = 'RECEIPT'
        AND o.topic = 'erp-purchase-receipt-completed')
    OR (o.event_type = 'PurchaseReceiptFailedV1' AND o.aggregate_type = 'RECEIPT'
        AND o.topic = 'erp-purchase-receipt-failed')
)

UNION ALL
-- check: inventory.outbox.message_key_mismatch
SELECT 'inventory.outbox.message_key_mismatch',
       CONCAT('outbox_event.id=', o.id, ' aggregate_type=', o.aggregate_type,
              ' message_key=', o.message_key)
FROM erp_inventory.outbox_event o
LEFT JOIN erp_sales.shipment_instruction s
    ON o.aggregate_type = 'SHIPMENT' AND s.id = CAST(o.aggregate_id AS UNSIGNED)
LEFT JOIN erp_purchase.receipt_instruction r
    ON o.aggregate_type = 'RECEIPT' AND r.id = CAST(o.aggregate_id AS UNSIGNED)
WHERE (o.aggregate_type = 'SHIPMENT' AND (s.id IS NULL OR o.message_key <> s.shipment_no))
   OR (o.aggregate_type = 'RECEIPT' AND (r.id IS NULL OR o.message_key <> r.receipt_no))

UNION ALL
-- check: inventory.outbox.identity_format
SELECT 'inventory.outbox.identity_format',
       CONCAT('outbox_event.id=', o.id, ' event_id=', o.event_id,
              ' aggregate_id=', o.aggregate_id, ' event_version=', o.event_version)
FROM erp_inventory.outbox_event o
WHERE o.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR o.aggregate_id NOT REGEXP '^[1-9][0-9]*$'
   OR o.event_version <> 1

UNION ALL
-- check: inventory.outbox.envelope_mismatch
SELECT 'inventory.outbox.envelope_mismatch',
       CONCAT('outbox_event.id=', o.id, ' event_id=', o.event_id)
FROM erp_inventory.outbox_event o
WHERE COALESCE(o.payload->>'$.eventId', '') <> o.event_id
   OR COALESCE(o.payload->>'$.eventType', '') <> o.event_type
   OR COALESCE(o.payload->>'$.eventVersion', '') <> CAST(o.event_version AS CHAR)
   OR COALESCE(o.payload->>'$.aggregateType', '') <> o.aggregate_type
   OR COALESCE(o.payload->>'$.aggregateId', '') <> o.aggregate_id
   OR COALESCE(o.payload->>'$.traceId', '') <> o.trace_id
   OR COALESCE(o.payload->>'$.occurredAt', '') = ''

UNION ALL
-- check: inventory.outbox.trace_context_invalid
SELECT 'inventory.outbox.trace_context_invalid',
       CONCAT('outbox_event.id=', o.id, ' trace_id=', o.trace_id,
              ' traceparent=', o.traceparent)
FROM erp_inventory.outbox_event o
WHERE o.trace_id NOT REGEXP '^[0-9a-f]{32}$'
   OR o.traceparent NOT REGEXP '^00-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}$'

UNION ALL
-- check: inventory.outbox.status_published_at_mismatch
SELECT 'inventory.outbox.status_published_at_mismatch',
       CONCAT('outbox_event.id=', o.id, ' status=', o.status,
              ' published_at=', IFNULL(o.published_at, 'NULL'))
FROM erp_inventory.outbox_event o
WHERE (o.status = 'PUBLISHED' AND o.published_at IS NULL)
   OR (o.status = 'NEW' AND o.published_at IS NOT NULL)

UNION ALL
-- check: inventory.outbox.duplicate_event_identity
SELECT 'inventory.outbox.duplicate_event_identity',
       CONCAT('aggregate_type=', d.aggregate_type, ' aggregate_id=', d.aggregate_id,
              ' event_type=', d.event_type, ' count=', d.row_count)
FROM (
    SELECT aggregate_type, aggregate_id, event_type, COUNT(*) AS row_count
    FROM erp_inventory.outbox_event
    GROUP BY aggregate_type, aggregate_id, event_type
    HAVING COUNT(*) > 1
) d

UNION ALL
-- check: inventory.inbox.consumer_event_mismatch
SELECT 'inventory.inbox.consumer_event_mismatch',
       CONCAT('inbox_message.id=', i.id, ' consumer_name=', i.consumer_name,
              ' event_id=', i.event_id)
FROM erp_inventory.inbox_message i
WHERE (EXISTS (SELECT 1 FROM erp_sales.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_purchase.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_inventory.outbox_event o WHERE o.event_id = i.event_id))
  AND NOT (
    (i.consumer_name = 'erp-inventory-sales-shipment' AND EXISTS (
        SELECT 1 FROM erp_sales.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'SalesShipmentRequestedV1'))
    OR (i.consumer_name = 'erp-inventory-purchase-receipt' AND EXISTS (
        SELECT 1 FROM erp_purchase.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'PurchaseReceiptRequestedV1'))
)

UNION ALL
-- check: inventory.inbox.event_id_format
SELECT 'inventory.inbox.event_id_format',
       CONCAT('inbox_message.id=', i.id, ' event_id=', i.event_id)
FROM erp_inventory.inbox_message i
WHERE i.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

UNION ALL
-- check: inventory.inbox.payload_hash_invalid
SELECT 'inventory.inbox.payload_hash_invalid',
       CONCAT('inbox_message.id=', i.id, ' payload_hash=', i.payload_hash)
FROM erp_inventory.inbox_message i
WHERE i.payload_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: inventory.idempotency.user_orphan
SELECT 'inventory.idempotency.user_orphan',
       CONCAT('idempotency_record.id=', r.id, ' user_id=', r.user_id)
FROM erp_inventory.idempotency_record r
LEFT JOIN erp_system.sys_user u ON u.id = r.user_id
WHERE u.id IS NULL

UNION ALL
-- check: inventory.idempotency.status_snapshot_mismatch
SELECT 'inventory.idempotency.status_snapshot_mismatch',
       CONCAT('idempotency_record.id=', r.id, ' status=', r.status)
FROM erp_inventory.idempotency_record r
WHERE (r.status = 'COMPLETED' AND r.response_snapshot IS NULL)
   OR (r.status IN ('IN_PROGRESS', 'FAILED') AND r.response_snapshot IS NOT NULL)

UNION ALL
-- check: inventory.idempotency.hash_format
SELECT 'inventory.idempotency.hash_format',
       CONCAT('idempotency_record.id=', r.id, ' request_hash=', r.request_hash)
FROM erp_inventory.idempotency_record r
WHERE r.request_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: accounting.receivable.source_shipment_orphan
SELECT 'accounting.receivable.source_shipment_orphan',
       CONCAT('fin_receivable.id=', r.id, ' source_shipment_id=', r.source_shipment_id)
FROM erp_accounting.fin_receivable r
LEFT JOIN erp_sales.shipment_instruction s ON s.id = r.source_shipment_id
WHERE s.id IS NULL

UNION ALL
-- check: accounting.receivable.source_shipment_mismatch
SELECT 'accounting.receivable.source_shipment_mismatch',
       CONCAT('fin_receivable.id=', r.id, ' source_shipment_id=', r.source_shipment_id,
              ' shipment_status=', IFNULL(s.status, 'NULL'),
              ' shipment_order_id=', IFNULL(s.sales_order_id, 'NULL'))
FROM erp_accounting.fin_receivable r
LEFT JOIN erp_sales.shipment_instruction s ON s.id = r.source_shipment_id
WHERE s.id IS NULL
   OR s.status <> 'SUCCEEDED'
   OR s.sales_order_id <> r.sales_order_id

UNION ALL
-- check: accounting.receivable.source_event_mismatch
SELECT 'accounting.receivable.source_event_mismatch',
       CONCAT('fin_receivable.id=', r.id, ' source_event_id=', r.source_event_id)
FROM erp_accounting.fin_receivable r
LEFT JOIN erp_inventory.outbox_event o ON o.event_id = r.source_event_id
WHERE o.id IS NULL
   OR o.event_type <> 'SalesShipmentCompletedV1'
   OR o.aggregate_type <> 'SHIPMENT'
   OR o.aggregate_id <> CAST(r.source_shipment_id AS CHAR)

UNION ALL
-- check: accounting.receivable.snapshot_orphan
SELECT 'accounting.receivable.snapshot_orphan',
       CONCAT('fin_receivable.id=', r.id, ' sales_order_id=', r.sales_order_id,
              ' customer_id=', r.customer_id)
FROM erp_accounting.fin_receivable r
LEFT JOIN erp_sales.sales_order o ON o.id = r.sales_order_id
LEFT JOIN erp_sales.crm_customer c ON c.id = r.customer_id
WHERE o.id IS NULL OR c.id IS NULL

UNION ALL
-- check: accounting.receivable.amount_snapshot_mismatch
SELECT 'accounting.receivable.amount_snapshot_mismatch',
       CONCAT('fin_receivable.id=', r.id, ' original_amount=', r.original_amount,
              ' sales_order_total=', o.total_amount)
FROM erp_accounting.fin_receivable r
JOIN erp_sales.sales_order o ON o.id = r.sales_order_id
WHERE r.original_amount <> o.total_amount

UNION ALL
-- check: accounting.receivable.customer_snapshot_mismatch
SELECT 'accounting.receivable.customer_snapshot_mismatch',
       CONCAT('fin_receivable.id=', r.id, ' customer_id=', r.customer_id,
              ' sales_order_customer_id=', o.customer_id)
FROM erp_accounting.fin_receivable r
JOIN erp_sales.sales_order o ON o.id = r.sales_order_id
WHERE r.customer_id <> o.customer_id

UNION ALL
-- check: accounting.receivable.amount_invalid
SELECT 'accounting.receivable.amount_invalid',
       CONCAT('fin_receivable.id=', r.id, ' original_amount=', r.original_amount,
              ' settled_amount=', r.settled_amount)
FROM erp_accounting.fin_receivable r
WHERE r.original_amount < 0
   OR r.settled_amount < 0
   OR r.settled_amount > r.original_amount

UNION ALL
-- check: accounting.receivable.status_amount_mismatch
SELECT 'accounting.receivable.status_amount_mismatch',
       CONCAT('fin_receivable.id=', r.id, ' status=', r.status,
              ' original_amount=', r.original_amount, ' settled_amount=', r.settled_amount)
FROM erp_accounting.fin_receivable r
WHERE (r.settled_amount = 0 AND r.status <> 'OPEN')
   OR (r.settled_amount > 0 AND r.settled_amount < r.original_amount
       AND r.status <> 'PARTIALLY_SETTLED')
   OR (r.settled_amount = r.original_amount AND r.status <> 'SETTLED')

UNION ALL
-- check: accounting.receivable.settled_sum_mismatch
SELECT 'accounting.receivable.settled_sum_mismatch',
       CONCAT('fin_receivable.id=', r.id, ' settled_amount=', r.settled_amount,
              ' settlement_sum=', COALESCE(s.total, 0))
FROM erp_accounting.fin_receivable r
LEFT JOIN (
    SELECT target_id, SUM(amount) AS total
    FROM erp_accounting.fin_settlement
    WHERE settlement_type = 'RECEIPT'
    GROUP BY target_id
) s ON s.target_id = r.id
WHERE r.settled_amount <> COALESCE(s.total, 0)

UNION ALL
-- check: accounting.payable.source_receipt_orphan
SELECT 'accounting.payable.source_receipt_orphan',
       CONCAT('fin_payable.id=', p.id, ' source_receipt_id=', p.source_receipt_id)
FROM erp_accounting.fin_payable p
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = p.source_receipt_id
WHERE r.id IS NULL

UNION ALL
-- check: accounting.payable.source_receipt_mismatch
SELECT 'accounting.payable.source_receipt_mismatch',
       CONCAT('fin_payable.id=', p.id, ' source_receipt_id=', p.source_receipt_id,
              ' receipt_status=', IFNULL(r.status, 'NULL'),
              ' receipt_order_id=', IFNULL(r.purchase_order_id, 'NULL'))
FROM erp_accounting.fin_payable p
LEFT JOIN erp_purchase.receipt_instruction r ON r.id = p.source_receipt_id
WHERE r.id IS NULL
   OR r.status <> 'SUCCEEDED'
   OR r.purchase_order_id <> p.purchase_order_id

UNION ALL
-- check: accounting.payable.source_event_mismatch
SELECT 'accounting.payable.source_event_mismatch',
       CONCAT('fin_payable.id=', p.id, ' source_event_id=', p.source_event_id)
FROM erp_accounting.fin_payable p
LEFT JOIN erp_inventory.outbox_event o ON o.event_id = p.source_event_id
WHERE o.id IS NULL
   OR o.event_type <> 'PurchaseReceiptCompletedV1'
   OR o.aggregate_type <> 'RECEIPT'
   OR o.aggregate_id <> CAST(p.source_receipt_id AS CHAR)

UNION ALL
-- check: accounting.payable.snapshot_orphan
SELECT 'accounting.payable.snapshot_orphan',
       CONCAT('fin_payable.id=', p.id, ' purchase_order_id=', p.purchase_order_id,
              ' supplier_id=', p.supplier_id)
FROM erp_accounting.fin_payable p
LEFT JOIN erp_purchase.purchase_order o ON o.id = p.purchase_order_id
LEFT JOIN erp_purchase.pur_supplier s ON s.id = p.supplier_id
WHERE o.id IS NULL OR s.id IS NULL

UNION ALL
-- check: accounting.payable.amount_snapshot_mismatch
SELECT 'accounting.payable.amount_snapshot_mismatch',
       CONCAT('fin_payable.id=', p.id, ' original_amount=', p.original_amount,
              ' purchase_order_total=', o.total_amount)
FROM erp_accounting.fin_payable p
JOIN erp_purchase.purchase_order o ON o.id = p.purchase_order_id
WHERE p.original_amount <> o.total_amount

UNION ALL
-- check: accounting.payable.supplier_snapshot_mismatch
SELECT 'accounting.payable.supplier_snapshot_mismatch',
       CONCAT('fin_payable.id=', p.id, ' supplier_id=', p.supplier_id,
              ' purchase_order_supplier_id=', o.supplier_id)
FROM erp_accounting.fin_payable p
JOIN erp_purchase.purchase_order o ON o.id = p.purchase_order_id
WHERE p.supplier_id <> o.supplier_id

UNION ALL
-- check: accounting.payable.amount_invalid
SELECT 'accounting.payable.amount_invalid',
       CONCAT('fin_payable.id=', p.id, ' original_amount=', p.original_amount,
              ' settled_amount=', p.settled_amount)
FROM erp_accounting.fin_payable p
WHERE p.original_amount < 0
   OR p.settled_amount < 0
   OR p.settled_amount > p.original_amount

UNION ALL
-- check: accounting.payable.status_amount_mismatch
SELECT 'accounting.payable.status_amount_mismatch',
       CONCAT('fin_payable.id=', p.id, ' status=', p.status,
              ' original_amount=', p.original_amount, ' settled_amount=', p.settled_amount)
FROM erp_accounting.fin_payable p
WHERE (p.settled_amount = 0 AND p.status <> 'OPEN')
   OR (p.settled_amount > 0 AND p.settled_amount < p.original_amount
       AND p.status <> 'PARTIALLY_SETTLED')
   OR (p.settled_amount = p.original_amount AND p.status <> 'SETTLED')

UNION ALL
-- check: accounting.payable.settled_sum_mismatch
SELECT 'accounting.payable.settled_sum_mismatch',
       CONCAT('fin_payable.id=', p.id, ' settled_amount=', p.settled_amount,
              ' settlement_sum=', COALESCE(s.total, 0))
FROM erp_accounting.fin_payable p
LEFT JOIN (
    SELECT target_id, SUM(amount) AS total
    FROM erp_accounting.fin_settlement
    WHERE settlement_type = 'PAYMENT'
    GROUP BY target_id
) s ON s.target_id = p.id
WHERE p.settled_amount <> COALESCE(s.total, 0)

UNION ALL
-- check: accounting.settlement.target_orphan
SELECT 'accounting.settlement.target_orphan',
       CONCAT('fin_settlement.id=', s.id, ' settlement_type=', s.settlement_type,
              ' target_id=', s.target_id)
FROM erp_accounting.fin_settlement s
LEFT JOIN erp_accounting.fin_receivable r
    ON s.settlement_type = 'RECEIPT' AND r.id = s.target_id
LEFT JOIN erp_accounting.fin_payable p
    ON s.settlement_type = 'PAYMENT' AND p.id = s.target_id
WHERE (s.settlement_type = 'RECEIPT' AND r.id IS NULL)
   OR (s.settlement_type = 'PAYMENT' AND p.id IS NULL)

UNION ALL
-- check: accounting.settlement.creator_orphan
SELECT 'accounting.settlement.creator_orphan',
       CONCAT('fin_settlement.id=', s.id, ' created_by=', s.created_by)
FROM erp_accounting.fin_settlement s
LEFT JOIN erp_system.sys_user u ON u.id = s.created_by
WHERE u.id IS NULL

UNION ALL
-- check: accounting.inbox.consumer_event_mismatch
SELECT 'accounting.inbox.consumer_event_mismatch',
       CONCAT('inbox_message.id=', i.id, ' consumer_name=', i.consumer_name,
              ' event_id=', i.event_id)
FROM erp_accounting.inbox_message i
WHERE (EXISTS (SELECT 1 FROM erp_sales.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_purchase.outbox_event o WHERE o.event_id = i.event_id)
    OR EXISTS (SELECT 1 FROM erp_inventory.outbox_event o WHERE o.event_id = i.event_id))
  AND NOT (
    (i.consumer_name = 'erp-accounting-sales-shipment-completed' AND EXISTS (
        SELECT 1 FROM erp_inventory.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'SalesShipmentCompletedV1'))
    OR (i.consumer_name = 'erp-accounting-purchase-receipt-completed' AND EXISTS (
        SELECT 1 FROM erp_inventory.outbox_event o
        WHERE o.event_id = i.event_id AND o.event_type = 'PurchaseReceiptCompletedV1'))
)

UNION ALL
-- check: accounting.inbox.event_id_format
SELECT 'accounting.inbox.event_id_format',
       CONCAT('inbox_message.id=', i.id, ' event_id=', i.event_id)
FROM erp_accounting.inbox_message i
WHERE i.event_id NOT REGEXP '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

UNION ALL
-- check: accounting.inbox.payload_hash_invalid
SELECT 'accounting.inbox.payload_hash_invalid',
       CONCAT('inbox_message.id=', i.id, ' payload_hash=', i.payload_hash)
FROM erp_accounting.inbox_message i
WHERE i.payload_hash NOT REGEXP '^[0-9a-f]{64}$'

UNION ALL
-- check: accounting.idempotency.user_orphan
SELECT 'accounting.idempotency.user_orphan',
       CONCAT('idempotency_record.id=', r.id, ' user_id=', r.user_id)
FROM erp_accounting.idempotency_record r
LEFT JOIN erp_system.sys_user u ON u.id = r.user_id
WHERE u.id IS NULL

UNION ALL
-- check: accounting.idempotency.status_snapshot_mismatch
SELECT 'accounting.idempotency.status_snapshot_mismatch',
       CONCAT('idempotency_record.id=', r.id, ' status=', r.status)
FROM erp_accounting.idempotency_record r
WHERE (r.status = 'COMPLETED' AND r.response_snapshot IS NULL)
   OR (r.status IN ('IN_PROGRESS', 'FAILED') AND r.response_snapshot IS NOT NULL)

UNION ALL
-- check: accounting.idempotency.hash_format
SELECT 'accounting.idempotency.hash_format',
       CONCAT('idempotency_record.id=', r.id, ' request_hash=', r.request_hash)
FROM erp_accounting.idempotency_record r
WHERE r.request_hash NOT REGEXP '^[0-9a-f]{64}$';

COMMIT;
