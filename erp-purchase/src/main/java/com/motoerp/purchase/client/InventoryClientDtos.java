package com.motoerp.purchase.client;

import java.math.BigDecimal;
import java.util.List;

public final class InventoryClientDtos {

    private InventoryClientDtos() {
    }

    public record ItemView(Long id, String code, String name, String itemType, String unit,
                           String status, Integer version) {
    }

    public record WarehouseView(Long id, String code, String name, String location,
                                String status, Integer version) {
    }

    public record ReservationLine(Long lineId, Integer lineNo, Long itemId, BigDecimal quantity) {
    }

    public record ReservationRequest(String requestId, String ownerType, Long ownerId,
                                     Long warehouseId, List<ReservationLine> lines) {
    }

    public record ReleaseRequest(String requestId, String ownerType, Long ownerId) {
    }
}
