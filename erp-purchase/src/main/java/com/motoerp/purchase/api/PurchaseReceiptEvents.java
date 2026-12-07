package com.motoerp.purchase.api;

import java.math.BigDecimal;
import java.util.List;

public final class PurchaseReceiptEvents {

    private PurchaseReceiptEvents() {
    }

    public record Requested(Long receiptId, String receiptNo, Long purchaseOrderId, String purchaseOrderNo,
                            Long supplierId, String supplierCode, String supplierName, Long warehouseId,
                            BigDecimal totalAmount, List<RequestedLine> lines) {
    }

    public record RequestedLine(Long purchaseOrderLineId, Integer lineNo, Long itemId, String itemCode,
                                String itemName, String unit, BigDecimal quantity, BigDecimal unitPrice,
                                BigDecimal lineAmount) {
    }

    public record Completed(Long receiptId, String receiptNo, Long purchaseOrderId, String purchaseOrderNo,
                            Long supplierId, String supplierCode, String supplierName, Long warehouseId,
                            BigDecimal totalAmount, List<RequestedLine> lines, String completedAt) {
    }

    public record Failed(Long receiptId, String receiptNo, Long purchaseOrderId, String purchaseOrderNo,
                         String errorCode, String errorMessage, String failedAt) {
    }
}
