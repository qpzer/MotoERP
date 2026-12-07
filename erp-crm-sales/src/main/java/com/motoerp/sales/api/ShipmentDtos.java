package com.motoerp.sales.api;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.List;

public final class ShipmentDtos {

    private ShipmentDtos() {
    }

    public record ShipmentResponse(Long id, String shipmentNo, Long salesOrderId, String salesOrderNo,
                                   Long warehouseId, String requestId, String eventId, String status,
                                   String failureReason, Integer version, LocalDateTime createdAt,
                                   LocalDateTime updatedAt) {
    }

    public record ShipmentCommand(Long orderId, Integer version) {
    }

    public record ShipmentPayload(Long shipmentId, String shipmentNo, Long salesOrderId, String salesOrderNo,
                                  Long customerId, String customerCode, String customerName, Long warehouseId,
                                  BigDecimal totalAmount, List<ShipmentLine> lines) {
    }

    public record ShipmentLine(Long salesOrderLineId, Integer lineNo, Long itemId, String itemCode,
                               String itemName, String unit, BigDecimal quantity, BigDecimal unitPrice,
                               BigDecimal lineAmount) {
    }

    public record ShipmentResult(Long shipmentId, Long salesOrderId, String errorCode, String errorMessage) {
    }
}
