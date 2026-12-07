package com.motoerp.accounting.controller;

import com.motoerp.accounting.api.AccountingDtos.ReceivableResponse;
import com.motoerp.accounting.api.AccountingDtos.SettlementRequest;
import com.motoerp.accounting.api.AccountingDtos.SettlementResponse;
import com.motoerp.accounting.service.ReceivableService;
import com.motoerp.accounting.service.SettlementService;
import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.web.ApiResponses;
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
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/receivables")
@PreAuthorize("hasAuthority('finance:read')")
public class ReceivableController {

    private final ReceivableService receivables;
    private final SettlementService settlements;
    private final ApiResponses responses;

    public ReceivableController(ReceivableService receivables, SettlementService settlements,
                                ApiResponses responses) {
        this.receivables = receivables;
        this.settlements = settlements;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<ReceivableResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) @Size(max = 160) String keyword,
            @RequestParam(required = false)
            @Pattern(regexp = "OPEN|PARTIALLY_SETTLED|SETTLED") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|receivableNo|originalAmount|settledAmount|status),"
                    + "(asc|desc)") String sort) {
        return responses.ok(receivables.list(page, size, keyword, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<ReceivableResponse>> get(@PathVariable @Min(1) long id) {
        return responses.ok(receivables.get(id));
    }

    @PostMapping("/{id}/settlements")
    @PreAuthorize("hasAuthority('finance:write')")
    public ResponseEntity<ApiResponse<SettlementResponse>> settle(
            @PathVariable @Min(1) long id,
            @Valid @RequestBody SettlementRequest request,
            @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<SettlementResponse> result =
                settlements.settleReceivable(userId, id, key, request);
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }
}
