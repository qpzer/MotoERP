package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.InventoryQueryDtos.LedgerResponse;
import com.motoerp.inventory.service.LedgerQueryService;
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
@RequestMapping("/ledgers")
@PreAuthorize("hasAuthority('inventory:stock:read')")
public class LedgerController {

    private final LedgerQueryService ledgers;
    private final ApiResponses responses;

    public LedgerController(LedgerQueryService ledgers, ApiResponses responses) {
        this.ledgers = ledgers;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<LedgerResponse>>> list(
            @RequestParam(required = false) @Size(min = 8, max = 128) String requestId,
            @RequestParam(required = false) @Size(max = 32) String movementType,
            @RequestParam(required = false) @Size(max = 32) String bizType,
            @RequestParam(required = false) @Min(1) Long bizId,
            @RequestParam(required = false) @Min(1) Long itemId,
            @RequestParam(required = false) @Min(1) Long warehouseId,
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(defaultValue = "occurredAt,desc")
            @Pattern(regexp = "(?i)(occurredAt|requestId|movementType|lineNo|id),(asc|desc)")
            String sort) {
        return responses.ok(ledgers.list(page, size, requestId, movementType, bizType, bizId,
                itemId, warehouseId, sort));
    }
}
