package com.motoerp.sales.api;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.time.Instant;
import java.time.LocalDateTime;

public final class FollowUpDtos {

    private FollowUpDtos() {
    }

    public record FollowUpRequest(@NotNull @Min(1) Long customerId,
                                  @Min(1) Long opportunityId,
                                  @NotBlank @Size(max = 2000) String content,
                                  @NotNull Instant followedAt) {
    }

    public record FollowUpResponse(Long id, Long customerId, Long opportunityId, String content,
                                   Instant followedAt, Long createdBy, LocalDateTime createdAt) {
    }
}
