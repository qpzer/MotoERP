package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.FollowUpDtos.FollowUpRequest;
import com.motoerp.sales.api.FollowUpDtos.FollowUpResponse;
import com.motoerp.sales.service.FollowUpService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/follow-ups")
@PreAuthorize("hasAuthority('crm:follow-up:read')")
public class FollowUpController {

    private final FollowUpService followUps;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public FollowUpController(FollowUpService followUps, IdempotencyService idempotency,
                              ApiResponses responses) {
        this.followUps = followUps;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<FollowUpResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) Long customerId,
            @RequestParam(required = false) Long opportunityId,
            @RequestParam(defaultValue = "followedAt,desc")
            @Pattern(regexp = "(?i)(followedAt|createdAt),(asc|desc)") String sort) {
        return responses.ok(followUps.list(page, size, customerId, opportunityId, sort));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('crm:follow-up:write')")
    public ResponseEntity<ApiResponse<FollowUpResponse>> create(
            @Valid @RequestBody FollowUpRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<FollowUpResponse> result = idempotency.execute(userId,
                "CRM_FOLLOW_UP_CREATE", key, request, FollowUpResponse.class,
                value -> value.id().toString(), () -> followUps.create(request, userId));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }
}
