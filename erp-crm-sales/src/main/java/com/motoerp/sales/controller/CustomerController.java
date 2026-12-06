package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.CustomerDtos.CustomerRequest;
import com.motoerp.sales.api.CustomerDtos.CustomerResponse;
import com.motoerp.sales.service.CustomerService;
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
@RequestMapping("/customers")
@PreAuthorize("hasAuthority('crm:customer:read')")
public class CustomerController {

    private final CustomerService customers;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public CustomerController(CustomerService customers, IdempotencyService idempotency, ApiResponses responses) {
        this.customers = customers;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<CustomerResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) @Pattern(regexp = "ACTIVE|DISABLED") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|code|name),(asc|desc)") String sort) {
        return responses.ok(customers.list(page, size, keyword, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<CustomerResponse>> get(@PathVariable long id) {
        return responses.ok(customers.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('crm:customer:write')")
    public ResponseEntity<ApiResponse<CustomerResponse>> create(
            @Valid @RequestBody CustomerRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<CustomerResponse> result = idempotency.execute(userId, "CRM_CUSTOMER_CREATE", key,
                request, CustomerResponse.class, value -> value.id().toString(), () -> customers.create(request, userId));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('crm:customer:write')")
    public ResponseEntity<ApiResponse<CustomerResponse>> update(@PathVariable long id,
                                                               @Valid @RequestBody CustomerRequest request) {
        return responses.ok(customers.update(id, request));
    }
}
