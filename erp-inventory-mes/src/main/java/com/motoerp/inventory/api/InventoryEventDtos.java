package com.motoerp.inventory.api;

import java.math.BigDecimal;
import java.util.List;

public final class InventoryEventDtos {

    private InventoryEventDtos() {
    }

    public record SalesShipmentCommand(Long shipmentId, String shipmentNo, Long salesOrderId, String salesOrderNo,
                                       Long customerId, String customerCode, String customerName, Long warehouseId,
                                       BigDecimal totalAmount, List<SalesShipmentLine> lines) {
    }

    public record SalesShipmentLine(Long salesOrderLineId, Integer lineNo, Long itemId, String itemCode,
                                    String itemName, String unit, BigDecimal quantity, BigDecimal unitPrice,
                                    BigDecimal lineAmount) {
    }

    public record PurchaseReceiptCommand(Long receiptId, String receiptNo, Long purchaseOrderId,
                                         String purchaseOrderNo, Long supplierId, String supplierCode,
                                         String supplierName, Long warehouseId, BigDecimal totalAmount,
                                         List<PurchaseReceiptLine> lines) {
    }

    public record PurchaseReceiptLine(Long purchaseOrderLineId, Integer lineNo, Long itemId, String itemCode,
                                      String itemName, String unit, BigDecimal quantity, BigDecimal unitPrice,
                                      BigDecimal lineAmount) {
    }
}
