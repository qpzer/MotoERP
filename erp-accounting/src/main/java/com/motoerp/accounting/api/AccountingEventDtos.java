package com.motoerp.accounting.api;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;

public final class AccountingEventDtos {

    private AccountingEventDtos() {
    }

    public record SalesShipmentCompletedPayload(Long shipmentId, String shipmentNo,
                                                Long salesOrderId, String salesOrderNo,
                                                Long customerId, String customerCode, String customerName,
                                                Long warehouseId, BigDecimal totalAmount,
                                                List<SalesCompletedLine> lines, Instant completedAt) {
    }

    public record SalesCompletedLine(Long salesOrderLineId, Integer lineNo, Long itemId,
                                     String itemCode, String itemName, String unit,
                                     BigDecimal quantity, BigDecimal unitPrice, BigDecimal lineAmount) {
    }

    public record PurchaseReceiptCompletedPayload(Long receiptId, String receiptNo,
                                                  Long purchaseOrderId, String purchaseOrderNo,
                                                  Long supplierId, String supplierCode, String supplierName,
                                                  Long warehouseId, BigDecimal totalAmount,
                                                  List<PurchaseCompletedLine> lines, Instant completedAt) {
    }

    public record PurchaseCompletedLine(Long purchaseOrderLineId, Integer lineNo, Long itemId,
                                        String itemCode, String itemName, String unit,
                                        BigDecimal quantity, BigDecimal unitPrice, BigDecimal lineAmount) {
    }
}
