package com.motoerp.purchase.api;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;

public final class SupplierDtos {
    private SupplierDtos() {
    }

    public record SupplierRequest(@NotBlank @Size(max = 64) String code,
                                  @NotBlank @Size(max = 160) String name,
                                  @Size(max = 100) String contactName,
                                  @Size(max = 64) String phone,
                                  @Email @Size(max = 160) String email,
                                  @Size(max = 500) String address,
                                  @NotBlank @Pattern(regexp = "ACTIVE|DISABLED") String status,
                                  @Min(0) Integer version) {
    }

    public record SupplierResponse(Long id, String code, String name, String contactName, String phone,
                                   String email, String address, String status, Integer version,
                                   LocalDateTime createdAt, LocalDateTime updatedAt) {
    }
}
