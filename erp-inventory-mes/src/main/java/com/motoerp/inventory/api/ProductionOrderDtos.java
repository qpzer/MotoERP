package com.motoerp.inventory.api;

import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotNull;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.List;

public final class ProductionOrderDtos {

    private ProductionOrderDtos() {
    }

    public record ProductionOrderRequest(@NotNull @Min(1) Long productItemId,
                                         @NotNull @Min(1) Long warehouseId,
                                         @NotNull @DecimalMin(value = "0", inclusive = false)
                                         @Digits(integer = 15, fraction = 3) BigDecimal plannedQty,
                                         @NotNull @Min(1) Long bomId,
                                         @Min(0) Integer version) {
    }

    public record ProductionOrderActionRequest(@NotNull @Min(0) Integer version) {
    }

    public record ProductionOrderActionCommand(long id, Integer version) {
    }

    public record ProductionOrderUpdateCommand(long id, ProductionOrderRequest request) {
    }

    public record ProductionOrderResponse(Long id, String orderNo, Long productItemId, String productCode,
                                          String productName, String unit, Long warehouseId,
                                          String warehouseCode, String warehouseName, BigDecimal plannedQty,
                                          Long bomId, Integer bomVersion, String status, Integer version,
                                          LocalDateTime createdAt, LocalDateTime updatedAt,
                                          List<ProductionMaterialResponse> materials) {
    }

    public record ProductionMaterialResponse(Long id, Integer lineNo, Long componentItemId,
                                             String componentCode, String componentName, String unit,
                                             BigDecimal requiredQty, BigDecimal issuedQty) {
    }
}
