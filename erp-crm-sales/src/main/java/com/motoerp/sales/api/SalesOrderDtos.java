package com.motoerp.sales.api;

import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.List;

public final class SalesOrderDtos {

    private SalesOrderDtos() {
    }

    public record SalesOrderRequest(@NotNull @Min(1) Long customerId,
                                    @NotNull @Min(1) Long warehouseId,
                                    Long opportunityId,
                                    @Min(0) Integer version,
                                    @NotEmpty @Valid @Size(max = 200) List<OrderLineRequest> lines) {
    }

    public record OrderLineRequest(@NotNull @Min(1) Long itemId,
                                   @NotNull @DecimalMin(value = "0", inclusive = false)
                                   @Digits(integer = 15, fraction = 3) BigDecimal quantity,
                                   @NotNull @DecimalMin("0")
                                   @Digits(integer = 16, fraction = 2) BigDecimal unitPrice) {
    }

    public record OrderActionRequest(@Min(0) Integer version) {
    }

    public record SalesOrderActionCommand(Long id, Integer version) {
    }

    public record SalesOrderUpdateCommand(Long id, SalesOrderRequest request) {
    }

    public record SalesOrderResponse(Long id, String orderNo, Long customerId, String customerCode,
                                     String customerName, Long opportunityId, Long warehouseId,
                                     String status, String lastError, BigDecimal totalAmount,
                                     String currency, Long createdBy, Integer version,
                                     LocalDateTime createdAt, LocalDateTime updatedAt,
                                     List<OrderLineResponse> lines) {
    }

    public record OrderLineResponse(Long id, Integer lineNo, Long itemId, String itemCode,
                                    String itemName, String unit, BigDecimal quantity,
                                    BigDecimal unitPrice, BigDecimal lineAmount) {
    }
}
