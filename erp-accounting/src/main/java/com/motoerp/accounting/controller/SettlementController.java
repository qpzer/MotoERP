package com.motoerp.accounting.controller;

import com.motoerp.accounting.api.AccountingDtos.SettlementResponse;
import com.motoerp.accounting.service.SettlementQueryService;
import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.web.ApiResponses;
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
@RequestMapping("/settlements")
@PreAuthorize("hasAuthority('finance:read')")
public class SettlementController {

    private final SettlementQueryService settlements;
    private final ApiResponses responses;

    public SettlementController(SettlementQueryService settlements, ApiResponses responses) {
        this.settlements = settlements;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<SettlementResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) @Size(max = 160) String keyword,
            @RequestParam(required = false)
            @Pattern(regexp = "RECEIPT|PAYMENT") String settlementType,
            @RequestParam(required = false) @Min(1) Long targetId,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|settlementNo|amount|paidAt),(asc|desc)") String sort) {
        return responses.ok(settlements.list(page, size, keyword, settlementType, targetId, sort));
    }
}
