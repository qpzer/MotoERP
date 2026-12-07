package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.SalesOrderDtos.OrderActionRequest;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderActionCommand;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderRequest;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderUpdateCommand;
import com.motoerp.sales.service.SalesOrderGlobalTransactionService;
import com.motoerp.sales.service.SalesOrderService;
import com.motoerp.sales.service.SalesOrderWorkflowService;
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
@RequestMapping("/orders")
@PreAuthorize("hasAuthority('sales:order:read')")
public class SalesOrderController {

    private final SalesOrderService orders;
    private final SalesOrderWorkflowService workflow;
    private final SalesOrderGlobalTransactionService globalTransactions;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public SalesOrderController(SalesOrderService orders, SalesOrderWorkflowService workflow,
                                SalesOrderGlobalTransactionService globalTransactions,
                                IdempotencyService idempotency, ApiResponses responses) {
        this.orders = orders;
        this.workflow = workflow;
        this.globalTransactions = globalTransactions;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<SalesOrderResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) String orderNo,
            @RequestParam(required = false) Long customerId,
            @RequestParam(required = false)
            @Pattern(regexp = "DRAFT|CONFIRMED|SHIPPING|SHIPPED|CANCELLED") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|orderNo|totalAmount|status),(asc|desc)")
            String sort) {
        return responses.ok(orders.list(page, size, keyword, orderNo, customerId, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<SalesOrderResponse>> get(@PathVariable long id) {
        return responses.ok(orders.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('sales:order:write')")
    public ResponseEntity<ApiResponse<SalesOrderResponse>> create(
            @Valid @RequestBody SalesOrderRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<SalesOrderResponse> result = idempotency.execute(userId,
                "SALES_ORDER_CREATE", key, request, SalesOrderResponse.class,
                value -> value.id().toString(), () -> orders.create(request, userId));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('sales:order:write')")
    public ResponseEntity<ApiResponse<SalesOrderResponse>> update(
            @PathVariable long id, @Valid @RequestBody SalesOrderRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        SalesOrderUpdateCommand command = new SalesOrderUpdateCommand(id, request);
        IdempotencyResult<SalesOrderResponse> result = idempotency.execute(
                Long.parseLong(jwt.getSubject()), "SALES_ORDER_UPDATE", key, command,
                SalesOrderResponse.class, value -> value.id().toString(), () -> orders.update(id, request));
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/confirm")
    @PreAuthorize("hasAuthority('sales:order:write')")
    public ResponseEntity<ApiResponse<SalesOrderResponse>> confirm(
            @PathVariable long id, @Valid @RequestBody(required = false) OrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        SalesOrderActionCommand command = new SalesOrderActionCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<SalesOrderResponse> result = globalTransactions.confirm(userId, id, command, key);
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/cancel")
    @PreAuthorize("hasAuthority('sales:order:write')")
    public ResponseEntity<ApiResponse<SalesOrderResponse>> cancel(
            @PathVariable long id, @Valid @RequestBody(required = false) OrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        SalesOrderActionCommand command = new SalesOrderActionCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<SalesOrderResponse> result = workflow.cancel(userId, id, command, key);
        return responses.ok(result.data());
    }
}
