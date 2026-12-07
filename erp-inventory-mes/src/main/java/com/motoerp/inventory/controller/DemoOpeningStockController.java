package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.idempotency.IdempotencyResult;
import com.motoerp.common.idempotency.IdempotencyService;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.service.OpeningStockInitializer;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

@RestController
@RequestMapping("/demo/opening-stock")
@ConditionalOnProperty(name = "erp.demo.opening-stock.enabled", havingValue = "true", matchIfMissing = false)
@PreAuthorize("hasAuthority('demo:stock:write')")
public class DemoOpeningStockController {

    private final OpeningStockInitializer initializer;
    private final IdempotencyService idempotency;
    private final ApiResponses responses;

    public DemoOpeningStockController(OpeningStockInitializer initializer, IdempotencyService idempotency,
                                      ApiResponses responses) {
        this.initializer = initializer;
        this.idempotency = idempotency;
        this.responses = responses;
    }

    @PostMapping
    public ResponseEntity<ApiResponse<OpeningStockInitializer.Result>> initialize(
            @RequestBody(required = false) Map<String, Object> request,
            @RequestHeader("Idempotency-Key") String key, @AuthenticationPrincipal Jwt jwt) {
        if (request != null && !request.isEmpty()) {
            throw BusinessException.badRequest("固定演示期初库存不接受产品、仓库或数量参数");
        }
        Map<String, Object> command = request == null ? Map.of() : request;
        IdempotencyResult<OpeningStockInitializer.Result> result = idempotency.execute(
                Long.parseLong(jwt.getSubject()), "DEMO_OPENING_STOCK", key, command,
                OpeningStockInitializer.Result.class, value -> "DEMO_OPENING_STOCK", initializer::ensureAll);
        return responses.ok(result.data());
    }
}
