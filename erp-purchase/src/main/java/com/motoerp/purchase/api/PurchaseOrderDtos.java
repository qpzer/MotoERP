package com.motoerp.purchase.api;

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

public final class PurchaseOrderDtos {

    private PurchaseOrderDtos() {
    }

    public record PurchaseOrderRequest(@NotNull @Min(1) Long supplierId,
                                       @NotNull @Min(1) Long warehouseId,
                                       @Min(0) Integer version,
                                       @NotEmpty @Valid @Size(max = 200) List<PurchaseOrderLineRequest> lines) {
    }

    public record PurchaseOrderLineRequest(@NotNull @Min(1) Long itemId,
                                           @NotNull @DecimalMin(value = "0", inclusive = false)
                                           @Digits(integer = 15, fraction = 3) BigDecimal quantity,
                                           @NotNull @DecimalMin("0")
                                           @Digits(integer = 16, fraction = 2) BigDecimal unitPrice) {
    }

    public record PurchaseOrderActionRequest(@Min(0) Integer version) {
    }

    public record PurchaseOrderActionCommand(Long id, Integer version) {
    }

    public record PurchaseOrderUpdateCommand(Long id, PurchaseOrderRequest request) {
    }

    public record PurchaseOrderResponse(Long id, String orderNo, Long supplierId, String supplierCode,
                                        String supplierName, Long warehouseId, Long currentReceiptId,
                                        String status, String lastError, BigDecimal totalAmount,
                                        String currency, Long createdBy, Integer version,
                                        LocalDateTime createdAt, LocalDateTime updatedAt,
                                        List<PurchaseOrderLineResponse> lines) {
    }

    public record PurchaseOrderLineResponse(Long id, Integer lineNo, Long itemId, String itemCode,
                                            String itemName, String unit, BigDecimal quantity,
                                            BigDecimal unitPrice, BigDecimal lineAmount) {
    }
}
