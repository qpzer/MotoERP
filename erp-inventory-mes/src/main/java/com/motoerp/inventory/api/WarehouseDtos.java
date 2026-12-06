package com.motoerp.inventory.api;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;

public final class WarehouseDtos {

    private WarehouseDtos() {
    }

    public record WarehouseRequest(@NotBlank @Size(max = 64) String code,
                                   @NotBlank @Size(max = 160) String name,
                                   @Size(max = 500) String location,
                                   @NotBlank @Pattern(regexp = "ACTIVE|DISABLED") String status,
                                   @Min(0) Integer version) {
    }

    public record WarehouseResponse(Long id, String code, String name, String location,
                                    String status, Integer version, LocalDateTime createdAt,
                                    LocalDateTime updatedAt) {
    }
}
