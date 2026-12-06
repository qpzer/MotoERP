package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.WarehouseDtos.WarehouseRequest;
import com.motoerp.inventory.api.WarehouseDtos.WarehouseResponse;
import com.motoerp.inventory.service.WarehouseService;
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
@RequestMapping("/warehouses")
@PreAuthorize("hasAuthority('inventory:warehouse:read')")
public class WarehouseController {

    private final WarehouseService warehouses;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public WarehouseController(WarehouseService warehouses, IdempotencyService idempotency,
                               ApiResponses responses) {
        this.warehouses = warehouses;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<WarehouseResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) @Pattern(regexp = "ACTIVE|DISABLED") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|code|name),(asc|desc)") String sort) {
        return responses.ok(warehouses.list(page, size, keyword, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<WarehouseResponse>> get(@PathVariable long id) {
        return responses.ok(warehouses.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('inventory:warehouse:write')")
    public ResponseEntity<ApiResponse<WarehouseResponse>> create(
            @Valid @RequestBody WarehouseRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<WarehouseResponse> result = idempotency.execute(userId, "INV_WAREHOUSE_CREATE", key,
                request, WarehouseResponse.class, value -> value.id().toString(),
                () -> warehouses.create(request));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('inventory:warehouse:write')")
    public ResponseEntity<ApiResponse<WarehouseResponse>> update(@PathVariable long id,
                                                                @Valid @RequestBody WarehouseRequest request) {
        return responses.ok(warehouses.update(id, request));
    }
}
