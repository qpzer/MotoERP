package com.motoerp.purchase.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.purchase.api.SupplierDtos.SupplierRequest;
import com.motoerp.purchase.api.SupplierDtos.SupplierResponse;
import com.motoerp.purchase.service.SupplierService;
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
@RequestMapping("/suppliers")
@PreAuthorize("hasAuthority('purchase:supplier:read')")
public class SupplierController {

    private final SupplierService suppliers;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public SupplierController(SupplierService suppliers, IdempotencyService idempotency, ApiResponses responses) {
        this.suppliers = suppliers;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<SupplierResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) @Pattern(regexp = "ACTIVE|DISABLED") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|code|name),(asc|desc)") String sort) {
        return responses.ok(suppliers.list(page, size, keyword, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<SupplierResponse>> get(@PathVariable long id) {
        return responses.ok(suppliers.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('purchase:supplier:write')")
    public ResponseEntity<ApiResponse<SupplierResponse>> create(
            @Valid @RequestBody SupplierRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<SupplierResponse> result = idempotency.execute(userId, "PUR_SUPPLIER_CREATE", key,
                request, SupplierResponse.class, value -> value.id().toString(), () -> suppliers.create(request));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('purchase:supplier:write')")
    public ResponseEntity<ApiResponse<SupplierResponse>> update(@PathVariable long id,
                                                               @Valid @RequestBody SupplierRequest request) {
        return responses.ok(suppliers.update(id, request));
    }
}
