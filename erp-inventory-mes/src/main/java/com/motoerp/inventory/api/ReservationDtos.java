package com.motoerp.inventory.api;

import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.util.List;

public final class ReservationDtos {

    private ReservationDtos() {
    }

    public record ReservationLineRequest(@NotNull @Min(1) Long lineId,
                                         @NotNull @Min(1) Integer lineNo,
                                         @NotNull @Min(1) Long itemId,
                                         @NotNull @DecimalMin(value = "0", inclusive = false)
                                         @Digits(integer = 15, fraction = 3) BigDecimal quantity) {
    }

    public record ReserveRequest(@NotBlank @Size(min = 8, max = 128) String requestId,
                                 @NotBlank @Pattern(regexp = "SALES_ORDER") String ownerType,
                                 @NotNull @Min(1) Long ownerId,
                                 @NotNull @Min(1) Long warehouseId,
                                 @NotEmpty @Size(max = 200) @Valid
                                 List<ReservationLineRequest> lines) {
    }

    public record ReleaseRequest(@NotBlank @Size(min = 8, max = 128) String requestId,
                                 @NotBlank @Pattern(regexp = "SALES_ORDER") String ownerType,
                                 @NotNull @Min(1) Long ownerId) {
    }

    public record ReservationLineResponse(Long reservationId, Long lineId, Integer lineNo, Long itemId,
                                          Long warehouseId, BigDecimal quantity, String status) {
    }

    public record ReservationResult(String requestId, String ownerType, Long ownerId, String status,
                                    List<ReservationLineResponse> lines) {
    }
}
