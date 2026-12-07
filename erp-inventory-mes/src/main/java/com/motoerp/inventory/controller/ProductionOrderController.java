package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderActionCommand;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderActionRequest;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderRequest;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderResponse;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderUpdateCommand;
import com.motoerp.inventory.service.ProductionOrderQueryService;
import com.motoerp.inventory.service.ProductionOrderService;
import com.motoerp.inventory.service.ProductionOrderTxService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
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

import java.util.function.BiFunction;

@Validated
@RestController
@RequestMapping("/production-orders")
@PreAuthorize("hasAuthority('mes:order:read')")
public class ProductionOrderController {

    private final ProductionOrderQueryService queries;
    private final ProductionOrderService orders;
    private final ProductionOrderTxService transactions;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public ProductionOrderController(ProductionOrderQueryService queries, ProductionOrderService orders,
                                     ProductionOrderTxService transactions, IdempotencyService idempotency,
                                     ApiResponses responses) {
        this.queries = queries;
        this.orders = orders;
        this.transactions = transactions;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<ProductionOrderResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) @Size(max = 160) String keyword,
            @RequestParam(required = false)
            @Pattern(regexp = "DRAFT|RELEASED|IN_PROGRESS|COMPLETED|CANCELLED") String status,
            @RequestParam(required = false) @Min(1) Long productItemId,
            @RequestParam(required = false) @Min(1) Long warehouseId,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|orderNo|plannedQty|status),(asc|desc)") String sort) {
        return responses.ok(queries.list(page, size, keyword, status, productItemId, warehouseId, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> get(@PathVariable @Min(1) long id) {
        return responses.ok(queries.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('mes:order:write')")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> create(
            @Valid @RequestBody ProductionOrderRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        IdempotencyResult<ProductionOrderResponse> result = idempotency.execute(
                Long.parseLong(jwt.getSubject()), "MES_PRODUCTION_CREATE", key, request,
                ProductionOrderResponse.class, value -> value.id().toString(), () -> orders.create(request));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('mes:order:write')")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> update(
            @PathVariable @Min(1) long id, @Valid @RequestBody ProductionOrderRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        ProductionOrderUpdateCommand command = new ProductionOrderUpdateCommand(id, request);
        IdempotencyResult<ProductionOrderResponse> result = idempotency.execute(
                Long.parseLong(jwt.getSubject()), "MES_PRODUCTION_UPDATE", key, command,
                ProductionOrderResponse.class, value -> value.id().toString(),
                () -> orders.update(id, request));
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/release")
    @PreAuthorize("hasAuthority('mes:order:write')")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> release(
            @PathVariable @Min(1) long id, @Valid @RequestBody ProductionOrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        return action(id, request, key, jwt, "MES_PRODUCTION_RELEASE", transactions::release);
    }

    @PostMapping("/{id}/cancel")
    @PreAuthorize("hasAuthority('mes:order:write')")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> cancel(
            @PathVariable @Min(1) long id, @Valid @RequestBody ProductionOrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        return action(id, request, key, jwt, "MES_PRODUCTION_CANCEL", transactions::cancel);
    }

    @PostMapping("/{id}/issue")
    @PreAuthorize("hasAuthority('mes:order:write')")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> issue(
            @PathVariable @Min(1) long id, @Valid @RequestBody ProductionOrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        return action(id, request, key, jwt, "MES_PRODUCTION_ISSUE", transactions::issue);
    }

    @PostMapping("/{id}/complete")
    @PreAuthorize("hasAuthority('mes:order:write')")
    public ResponseEntity<ApiResponse<ProductionOrderResponse>> complete(
            @PathVariable @Min(1) long id, @Valid @RequestBody ProductionOrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        return action(id, request, key, jwt, "MES_PRODUCTION_COMPLETE", transactions::complete);
    }

    private ResponseEntity<ApiResponse<ProductionOrderResponse>> action(
            long id, ProductionOrderActionRequest request, String key, Jwt jwt, String operation,
            BiFunction<Long, Integer, ProductionOrderResponse> action) {
        ProductionOrderActionCommand command = new ProductionOrderActionCommand(id, request.version());
        IdempotencyResult<ProductionOrderResponse> result = idempotency.execute(
                Long.parseLong(jwt.getSubject()), operation, key, command, ProductionOrderResponse.class,
                value -> value.id().toString(), () -> action.apply(command.id(), command.version()));
        return responses.ok(result.data());
    }
}
