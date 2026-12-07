package com.motoerp.sales.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.sales.api.SalesOrderDtos.OrderActionRequest;
import com.motoerp.sales.api.ShipmentDtos.ShipmentCommand;
import com.motoerp.sales.api.ShipmentDtos.ShipmentResponse;
import com.motoerp.sales.service.ShipmentService;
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
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@PreAuthorize("hasAnyAuthority('sales:order:read','sales:shipment:write')")
public class ShipmentController {

    private final ShipmentService shipments;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public ShipmentController(ShipmentService shipments, IdempotencyService idempotency, ApiResponses responses) {
        this.shipments = shipments;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @PostMapping("/orders/{id}/shipments")
    @PreAuthorize("hasAuthority('sales:shipment:write')")
    public ResponseEntity<ApiResponse<ShipmentResponse>> create(
            @PathVariable long id, @Valid @RequestBody(required = false) OrderActionRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        ShipmentCommand command = new ShipmentCommand(id, request == null ? null : request.version());
        IdempotencyResult<ShipmentResponse> result = idempotency.execute(Long.parseLong(jwt.getSubject()),
                "SALES_SHIPMENT_CREATE", key, command, ShipmentResponse.class,
                value -> value.id().toString(), () -> shipments.create(id, command.version()));
        return responses.accepted(result.data());
    }

    @GetMapping("/orders/{id}/shipments")
    public ResponseEntity<ApiResponse<PageResult<ShipmentResponse>>> list(
            @PathVariable long id,
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|shipmentNo|status),(asc|desc)")
            String sort) {
        return responses.ok(shipments.list(id, page, size, sort));
    }

    @GetMapping("/shipments/{shipmentId}")
    public ResponseEntity<ApiResponse<ShipmentResponse>> get(@PathVariable long shipmentId) {
        return responses.ok(shipments.get(shipmentId));
    }
}
