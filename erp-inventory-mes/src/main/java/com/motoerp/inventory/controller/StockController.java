package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.InventoryQueryDtos.StockResponse;
import com.motoerp.inventory.api.InventoryQueryDtos.StockSummaryResponse;
import com.motoerp.inventory.service.StockQueryService;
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
@RequestMapping("/stocks")
@PreAuthorize("hasAuthority('inventory:stock:read')")
public class StockController {

    private final StockQueryService stocks;
    private final ApiResponses responses;

    public StockController(StockQueryService stocks, ApiResponses responses) {
        this.stocks = stocks;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<StockResponse>>> list(
            @RequestParam(required = false) @Min(1) Long itemId,
            @RequestParam(required = false) @Min(1) Long warehouseId,
            @RequestParam(required = false) @Size(max = 160) String keyword,
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(defaultValue = "updatedAt,desc")
            @Pattern(regexp = "(?i)(updatedAt|onHandQty|reservedQty|id|itemId|warehouseId),(asc|desc)")
            String sort) {
        return responses.ok(stocks.list(page, size, itemId, warehouseId, keyword, sort));
    }

    @GetMapping("/summary")
    @PreAuthorize("hasAnyAuthority('inventory:stock:read', 'dashboard:read')")
    public ResponseEntity<ApiResponse<StockSummaryResponse>> summary(
            @RequestParam(required = false) @Min(1) Long itemId,
            @RequestParam(required = false) @Min(1) Long warehouseId) {
        return responses.ok(stocks.summary(itemId, warehouseId));
    }
}
