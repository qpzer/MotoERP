package com.motoerp.sales.api;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;

public final class CustomerDtos {
    private CustomerDtos() {
    }

    public record CustomerRequest(@NotBlank @Size(max = 64) String code,
                                  @NotBlank @Size(max = 160) String name,
                                  @Size(max = 64) String phone,
                                  @Email @Size(max = 160) String email,
                                  @Size(max = 500) String address,
                                  @NotBlank @Pattern(regexp = "ACTIVE|DISABLED") String status,
                                  @Min(0) Integer version) {
    }

    public record CustomerResponse(Long id, String code, String name, String phone, String email,
                                   String address, Long ownerId, String status, Integer version,
                                   LocalDateTime createdAt, LocalDateTime updatedAt) {
    }
}
