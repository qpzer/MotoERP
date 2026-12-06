package com.motoerp.inventory.api;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;

public final class ItemDtos {

    private ItemDtos() {
    }

    public record ItemRequest(@NotBlank @Size(max = 64) String code,
                              @NotBlank @Size(max = 160) String name,
                              @NotBlank @Pattern(regexp = "RAW_MATERIAL|COMPONENT|FINISHED_GOOD") String itemType,
                              @NotBlank @Size(max = 16) String unit,
                              @NotBlank @Pattern(regexp = "ACTIVE|DISABLED") String status,
                              @Min(0) Integer version) {
    }

    public record ItemResponse(Long id, String code, String name, String itemType, String unit,
                               String status, Integer version, LocalDateTime createdAt,
                               LocalDateTime updatedAt) {
    }
}
