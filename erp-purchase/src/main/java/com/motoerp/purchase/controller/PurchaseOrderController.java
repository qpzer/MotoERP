package com.motoerp.purchase.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderActionCommand;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderActionRequest;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderRequest;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderResponse;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderUpdateCommand;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptActionRequest;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptCreateCommand;
import com.motoerp.purchase.api.ReceiptDtos.ReceiptResponse;
import com.motoerp.purchase.service.PurchaseOrderService;
import com.motoerp.purchase.service.PurchaseOrderWorkflowService;
import com.motoerp.purchase.service.ReceiptService;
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
@PreAuthorize("hasAuthority('purchase:order:read')")
public class PurchaseOrderController {

    private final PurchaseOrderService orders;
    private final PurchaseOrderWorkflowService workflow;
    private final ReceiptService receipts;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public PurchaseOrderController(PurchaseOrderService orders, PurchaseOrderWorkflowService workflow,
                                   ReceiptService receipts, IdempotencyService idempotency,
                                   ApiResponses responses) {
        this.orders = orders;
        this.workflow = workflow;
        this.receipts = receipts;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<PurchaseOrderResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) String orderNo,
            @RequestParam(required = false) Long supplierId,
            @RequestParam(required = false)
            @Pattern(regexp = "DRAFT|APPROVED|RECEIVING|RECEIVED|CANCELLED") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|orderNo|totalAmount|status),(asc|desc)")
            String sort) {
        return responses.ok(orders.list(page, size, keyword, orderNo, supplierId, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<PurchaseOrderResponse>> get(@PathVariable long id) {
        return responses.ok(orders.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('purchase:order:write')")
    public ResponseEntity<ApiResponse<PurchaseOrderResponse>> create(
            @Valid @RequestBody PurchaseOrderRequest request,
            @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<PurchaseOrderResponse> result = idempotency.execute(userId,
                "PURCHASE_ORDER_CREATE", key, request, PurchaseOrderResponse.class,
                value -> value.id().toString(), () -> orders.create(request, userId));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('purchase:order:write')")
    public ResponseEntity<ApiResponse<PurchaseOrderResponse>> update(
            @PathVariable long id, @Valid @RequestBody PurchaseOrderRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        PurchaseOrderUpdateCommand command = new PurchaseOrderUpdateCommand(id, request);
        IdempotencyResult<PurchaseOrderResponse> result = idempotency.execute(
                Long.parseLong(jwt.getSubject()), "PURCHASE_ORDER_UPDATE", key, command,
                PurchaseOrderResponse.class, value -> value.id().toString(),
                () -> orders.update(id, request));
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/approve")
    @PreAuthorize("hasAuthority('purchase:order:write')")
    public ResponseEntity<ApiResponse<PurchaseOrderResponse>> approve(
            @PathVariable long id,
            @Valid @RequestBody(required = false) PurchaseOrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        PurchaseOrderActionCommand command = new PurchaseOrderActionCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<PurchaseOrderResponse> result = workflow.approve(userId, command, key);
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/cancel")
    @PreAuthorize("hasAuthority('purchase:order:write')")
    public ResponseEntity<ApiResponse<PurchaseOrderResponse>> cancel(
            @PathVariable long id,
            @Valid @RequestBody(required = false) PurchaseOrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        PurchaseOrderActionCommand command = new PurchaseOrderActionCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<PurchaseOrderResponse> result = workflow.cancel(userId, command, key);
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/receipts")
    @PreAuthorize("hasAuthority('purchase:receipt:write')")
    public ResponseEntity<ApiResponse<ReceiptResponse>> createReceipt(
            @PathVariable long id,
            @Valid @RequestBody(required = false) ReceiptActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        ReceiptCreateCommand command = new ReceiptCreateCommand(id,
                request == null ? null : request.version());
        IdempotencyResult<ReceiptResponse> result = workflow.createReceipt(userId, command, key);
        return responses.accepted(result.data());
    }

    @GetMapping("/{id}/receipts")
    public ResponseEntity<ApiResponse<PageResult<ReceiptResponse>>> listReceipts(
            @PathVariable long id,
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|receiptNo|status),(asc|desc)")
            String sort) {
        return responses.ok(receipts.list(id, page, size, sort));
    }
}
