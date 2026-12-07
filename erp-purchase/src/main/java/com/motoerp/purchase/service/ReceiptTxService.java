package com.motoerp.purchase.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.common.event.OutboxService;
import com.motoerp.purchase.api.PurchaseReceiptEvents;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptResponse;
import com.motoerp.purchase.client.InventoryService;
import com.motoerp.purchase.domain.PurSupplier;
import com.motoerp.purchase.domain.PurchaseOrder;
import com.motoerp.purchase.domain.PurchaseOrderLine;
import com.motoerp.purchase.domain.ReceiptInstruction;
import com.motoerp.purchase.mapper.PurchaseOrderMapper;
import com.motoerp.purchase.mapper.ReceiptInstructionMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.Locale;
import java.util.UUID;

@Service
public class ReceiptTxService {

    private static final DateTimeFormatter RECEIPT_TIME =
            DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);
    private static final String TOPIC = "erp-purchase-receipt-requested";

    private final ReceiptInstructionMapper receipts;
    private final PurchaseOrderMapper orders;
    private final PurchaseOrderService purchases;
    private final ReceiptService receiptQueries;
    private final InventoryService inventory;
    private final OutboxService outbox;

    public ReceiptTxService(ReceiptInstructionMapper receipts, PurchaseOrderMapper orders,
                            PurchaseOrderService purchases, ReceiptService receiptQueries,
                            InventoryService inventory, OutboxService outbox) {
        this.receipts = receipts;
        this.orders = orders;
        this.purchases = purchases;
        this.receiptQueries = receiptQueries;
        this.inventory = inventory;
        this.outbox = outbox;
    }

    @Transactional(rollbackFor = Exception.class)
    public ReceiptResponse create(long orderId, Integer version) {
        PurchaseOrder order = orders.selectForUpdate(orderId);
        if (order == null) {
            throw BusinessException.notFound("采购订单不存在");
        }
        if (!"APPROVED".equals(order.getStatus())) {
            throw BusinessException.conflict("PUR_ORDER_NOT_RECEIVABLE", "只有已审批的采购订单可以创建收货指令");
        }
        if (version != null && !version.equals(order.getVersion())) {
            throw BusinessException.conflict("COMMON_STATE_CONFLICT", "订单已被其他请求修改，请刷新后重试");
        }
        PurSupplier supplier = purchases.requireActiveSupplierForTransition(order.getSupplierId());
        inventory.requireWarehouse(order.getWarehouseId());
        List<PurchaseOrderLine> orderLines = purchases.lines(orderId);
        if (orderLines.isEmpty()) {
            throw BusinessException.conflict("PUR_ORDER_NOT_RECEIVABLE", "采购订单至少需要一行");
        }

        ReceiptInstruction receipt = new ReceiptInstruction();
        receipt.setReceiptNo(newReceiptNo());
        receipt.setPurchaseOrderId(orderId);
        receipt.setWarehouseId(order.getWarehouseId());
        receipt.setRequestId(UUID.randomUUID().toString());
        receipt.setStatus("PROCESSING");
        receipt.setVersion(0);
        receipts.insert(receipt);

        if (orders.markReceiving(orderId, receipt.getId(), version) != 1) {
            throw BusinessException.conflict("PUR_ORDER_NOT_RECEIVABLE", "订单已被其他请求修改，请刷新后重试");
        }

        PurchaseReceiptEvents.Requested payload = new PurchaseReceiptEvents.Requested(
                receipt.getId(), receipt.getReceiptNo(), order.getId(), order.getOrderNo(),
                supplier.getId(), supplier.getCode(), supplier.getName(), order.getWarehouseId(),
                order.getTotalAmount(), orderLines.stream()
                .map(line -> new PurchaseReceiptEvents.RequestedLine(line.getId(), line.getLineNo(),
                        line.getItemId(), line.getItemCode(), line.getItemName(), line.getUnit(),
                        line.getQuantity(), line.getUnitPrice(), line.getLineAmount()))
                .toList());
        outbox.append(ReceiptService.RECEIPT_AGGREGATE, receipt.getId(),
                ReceiptService.RECEIPT_REQUESTED_EVENT, TOPIC, receipt.getReceiptNo(), payload);

        return receiptQueries.get(receipt.getId());
    }

    private String newReceiptNo() {
        return "RC-" + RECEIPT_TIME.format(Instant.now()) + "-"
                + UUID.randomUUID().toString().substring(0, 8).toUpperCase(Locale.ROOT);
    }
}
