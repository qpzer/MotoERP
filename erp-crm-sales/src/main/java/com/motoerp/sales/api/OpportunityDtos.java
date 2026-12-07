package com.motoerp.sales.api;

import com.motoerp.sales.api.SalesOrderDtos.OrderLineRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.List;

public final class OpportunityDtos {

    private OpportunityDtos() {
    }

    public record OpportunityRequest(@NotBlank @Size(max = 64) String code,
                                     @NotNull @Min(1) Long customerId,
                                     @NotBlank @Size(max = 160) String name,
                                     @NotNull @DecimalMin("0") @Digits(integer = 16, fraction = 2)
                                     BigDecimal expectedAmount,
                                     @Min(0) Integer version) {
    }

    public record OpportunityResponse(Long id, String code, Long customerId, String name,
                                      BigDecimal expectedAmount, Long ownerId, String status,
                                      Integer version, LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record OpportunityActionRequest(@Min(0) Integer version) {
    }

    public record ConvertRequest(@NotNull @Min(1) Long warehouseId,
                                 @Min(0) Integer version,
                                 @NotEmpty @Valid @Size(max = 200) List<OrderLineRequest> lines) {
    }

    public record OpportunityActionCommand(Long id, Integer version) {
    }

    public record ConvertCommand(Long id, ConvertRequest request) {
    }
}
