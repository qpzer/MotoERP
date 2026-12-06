package com.motoerp.inventory.api;

import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.List;

public final class BomDtos {

    private BomDtos() {
    }

    public record BomRequest(@NotNull @Min(1) Long productItemId,
                             @NotNull @Min(1) Integer bomVersion,
                             @Size(max = 500) String remark,
                             @Min(0) Integer version,
                             @Valid @Size(max = 200) List<BomLineRequest> lines) {
    }

    public record BomLineRequest(@NotNull @Min(1) Long componentItemId,
                                 @NotNull @DecimalMin(value = "0", inclusive = false)
                                 @Digits(integer = 15, fraction = 3) BigDecimal quantity) {
    }

    public record BomStateRequest(@Min(0) Integer version) {
    }

    public record BomStateCommand(Long id, Integer version) {
    }

    public record BomResponse(Long id, Long productItemId, String productCode, String productName,
                              Integer bomVersion, String status, String remark, Integer version,
                              LocalDateTime createdAt, LocalDateTime updatedAt, List<BomLineResponse> lines) {
    }

    public record BomLineResponse(Long id, Integer lineNo, Long componentItemId, String componentCode,
                                  String componentName, String unit, BigDecimal quantity) {
    }
}
