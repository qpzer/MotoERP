package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.BomDtos.BomRequest;
import com.motoerp.inventory.api.BomDtos.BomResponse;
import com.motoerp.inventory.api.BomDtos.BomStateCommand;
import com.motoerp.inventory.api.BomDtos.BomStateRequest;
import com.motoerp.inventory.service.BomService;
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
@RequestMapping("/boms")
@PreAuthorize("hasAuthority('mes:bom:read')")
public class BomController {

    private final BomService boms;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public BomController(BomService boms, IdempotencyService idempotency, ApiResponses responses) {
        this.boms = boms;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<BomResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(required = false) @Pattern(regexp = "DRAFT|ACTIVE|OBSOLETE") String status,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|updatedAt|bomVersion|status),(asc|desc)") String sort) {
        return responses.ok(boms.list(page, size, keyword, status, sort));
    }

    @GetMapping("/{id}")
    public ResponseEntity<ApiResponse<BomResponse>> get(@PathVariable long id) {
        return responses.ok(boms.get(id));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('mes:bom:write')")
    public ResponseEntity<ApiResponse<BomResponse>> create(
            @Valid @RequestBody BomRequest request, @RequestHeader("Idempotency-Key") String key,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        IdempotencyResult<BomResponse> result = idempotency.execute(userId, "MES_BOM_CREATE", key,
                request, BomResponse.class, value -> value.id().toString(), () -> boms.create(request));
        return result.replayed() ? responses.ok(result.data()) : responses.created(result.data());
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('mes:bom:write')")
    public ResponseEntity<ApiResponse<BomResponse>> update(@PathVariable long id,
                                                           @Valid @RequestBody BomRequest request) {
        return responses.ok(boms.update(id, request));
    }

    @PostMapping("/{id}/activate")
    @PreAuthorize("hasAuthority('mes:bom:write')")
    public ResponseEntity<ApiResponse<BomResponse>> activate(
            @PathVariable long id, @Valid @RequestBody(required = false) BomStateRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        BomStateCommand command = new BomStateCommand(id, request == null ? null : request.version());
        IdempotencyResult<BomResponse> result = idempotency.execute(userId, "MES_BOM_ACTIVATE", key,
                command, BomResponse.class, value -> value.id().toString(),
                () -> boms.activate(id, command.version()));
        return responses.ok(result.data());
    }

    @PostMapping("/{id}/obsolete")
    @PreAuthorize("hasAuthority('mes:bom:write')")
    public ResponseEntity<ApiResponse<BomResponse>> obsolete(
            @PathVariable long id, @Valid @RequestBody(required = false) BomStateRequest request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        long userId = Long.parseLong(jwt.getSubject());
        BomStateCommand command = new BomStateCommand(id, request == null ? null : request.version());
        IdempotencyResult<BomResponse> result = idempotency.execute(userId, "MES_BOM_OBSOLETE", key,
                command, BomResponse.class, value -> value.id().toString(),
                () -> boms.obsolete(id, command.version()));
        return responses.ok(result.data());
    }
}
