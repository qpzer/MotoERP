package com.motoerp.sales.api;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDateTime;

public final class ContactDtos {

    private ContactDtos() {
    }

    public record ContactRequest(@NotBlank @Size(max = 100) String name,
                                 @Size(max = 64) String phone,
                                 @Email @Size(max = 160) String email,
                                 @Size(max = 100) String position,
                                 Boolean isPrimary) {
    }

    public record ContactResponse(Long id, Long customerId, String name, String phone, String email,
                                  String position, Boolean isPrimary, LocalDateTime createdAt,
                                  LocalDateTime updatedAt) {
    }

    public record ContactCreateCommand(Long customerId, ContactRequest request) {
    }
}
