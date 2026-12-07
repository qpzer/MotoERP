package com.motoerp.inventory.api;

import java.math.BigDecimal;
import java.time.Instant;

public final class InventoryQueryDtos {

    private InventoryQueryDtos() {
    }

    public record StockResponse(Long id, Long itemId, String itemCode, String itemName, String unit,
                                Long warehouseId, String warehouseCode, String warehouseName,
                                BigDecimal onHandQty, BigDecimal reservedQty, BigDecimal availableQty,
                                Integer version, Instant updatedAt) {
    }

    public record StockSummaryResponse(BigDecimal onHandQty, BigDecimal reservedQty, BigDecimal availableQty) {
    }

    public record ReservationResponse(Long id, String requestId, String ownerType, Long ownerId,
                                      Long ownerLineId, Integer lineNo, Long itemId, String itemCode,
                                      String itemName, String unit, Long warehouseId, String warehouseCode,
                                      String warehouseName, BigDecimal quantity, String status,
                                      Instant createdAt, Instant updatedAt) {
    }

    public record LedgerResponse(Long id, String movementNo, String requestId, String movementType,
                                 Integer lineNo, String bizType, Long bizId, Long bizLineId, Long itemId,
                                 String itemCode, String itemName, String unit, Long warehouseId,
                                 String warehouseCode, String warehouseName, BigDecimal onHandDelta,
                                 BigDecimal reservedDelta, Instant occurredAt, Instant createdAt,
                                 Instant updatedAt) {
    }
}
