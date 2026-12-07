package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.OpportunityDtos.ConvertCommand;
import com.motoerp.sales.api.OpportunityDtos.ConvertRequest;
import com.motoerp.sales.api.OpportunityDtos.OpportunityActionCommand;
import com.motoerp.sales.api.OpportunityDtos.OpportunityActionRequest;
import com.motoerp.sales.api.OpportunityDtos.OpportunityRequest;
import com.motoerp.sales.api.OpportunityDtos.OpportunityResponse;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import com.motoerp.sales.service.OpportunityService;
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
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/opportunities")
@PreAuthorize("hasAuthority('crm:opportunity:read')")
public class OpportunityController {

    private final OpportunityService opportunities;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public OpportunityController(OpportunityService opportunities, IdempotencyService idempotency,
                                 ApiResponses responses) {
        this.opportunities = opportunities;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<OpportunityResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) Long customerId,
            @RequestParam(required = false) @Pattern(regexp = "OPEN|WON|LOST") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|code|name|expectedAmount|status),(asc|desc)")
            String sort) {
        return responses.ok(opportunities.list(page, size, keyword, customerId, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<OpportunityResponse>> get(@PathVariable long id) {
        return responses.ok(opportunities.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('crm:opportunity:write')")
    public ResponseEntity<ApiResponse<OpportunityResponse>> create(
            @Valid @RequestBody OpportunityRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<OpportunityResponse> result = idempotency.execute(userId,
                "CRM_OPPORTUNITY_CREATE", key, request, OpportunityResponse.class,
                value -> value.id().toString(), () -> opportunities.create(request, userId));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('crm:opportunity:write')")
    public ResponseEntity<ApiResponse<OpportunityResponse>> update(
            @PathVariable long id, @Valid @RequestBody OpportunityRequest request) {
        return responses.ok(opportunities.update(id, request));
    }

    @PostMapping("/{id}/win")
    @PreAuthorize("hasAuthority('crm:opportunity:write')")
    public ResponseEntity<ApiResponse<OpportunityResponse>> win(
            @PathVariable long id, @Valid @RequestBody(required = false) OpportunityActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        OpportunityActionCommand command = new OpportunityActionCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<OpportunityResponse> result = idempotency.execute(userId,
                "CRM_OPPORTUNITY_WIN", key, command, OpportunityResponse.class,
                value -> value.id().toString(), () -> opportunities.win(id, command.version()));
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/lose")
    @PreAuthorize("hasAuthority('crm:opportunity:write')")
    public ResponseEntity<ApiResponse<OpportunityResponse>> lose(
            @PathVariable long id, @Valid @RequestBody(required = false) OpportunityActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        OpportunityActionCommand command = new OpportunityActionCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<OpportunityResponse> result = idempotency.execute(userId,
                "CRM_OPPORTUNITY_LOSE", key, command, OpportunityResponse.class,
                value -> value.id().toString(), () -> opportunities.lose(id, command.version()));
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/convert")
    @PreAuthorize("hasAuthority('crm:opportunity:write')")
    public ResponseEntity<ApiResponse<SalesOrderResponse>> convert(
            @PathVariable long id, @Valid @RequestBody ConvertRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        ConvertCommand command = new ConvertCommand(id, request);
        IdempotencyResult<SalesOrderResponse> result = idempotency.execute(userId,
                "CRM_OPPORTUNITY_CONVERT", key, command, SalesOrderResponse.class,
                value -> value.id().toString(), () -> opportunities.convert(id, request, userId));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }
}
