package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.InventoryQueryDtos.ReservationResponse;
import com.motoerp.inventory.service.ReservationQueryService;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/reservations")
@PreAuthorize("hasAuthority('inventory:stock:read')")
public class ReservationQueryController {

    private final ReservationQueryService reservations;
    private final ApiResponses responses;

    public ReservationQueryController(ReservationQueryService reservations, ApiResponses responses) {
        this.reservations = reservations;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<ReservationResponse>>> list(
            @RequestParam(required = false) @Size(min = 8, max = 128) String requestId,
            @RequestParam(required = false) @Pattern(regexp = "SALES_ORDER|MANUFACTURING_ORDER") String ownerType,
            @RequestParam(required = false) @Min(1) Long ownerId,
            @RequestParam(required = false) @Min(1) Long itemId,
            @RequestParam(required = false) @Min(1) Long warehouseId,
            @RequestParam(required = false) @Pattern(regexp = "RESERVED|CONSUMED|RELEASED") String status,
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|requestId|status|quantity),(asc|desc)")
            String sort) {
        return responses.ok(reservations.list(page, size, requestId, ownerType, ownerId, itemId,
                warehouseId, status, sort));
    }
}
