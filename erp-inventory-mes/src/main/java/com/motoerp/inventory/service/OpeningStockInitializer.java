package com.motoerp.inventory.service;

import com.motoerp.common.api.BusinessException;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.util.List;

@Component
@ConditionalOnProperty(name = "erp.demo.opening-stock.enabled", havingValue = "true", matchIfMissing = false)
public class OpeningStockInitializer {

    private final OpeningStockService service;

    public OpeningStockInitializer(OpeningStockService service) {
        this.service = service;
    }

    @Transactional
    public Result ensureAll() {
        boolean primary = service.ensureWarehouse("WH-001", List.of(
                new OpeningStockService.OpeningLine("MAT-001", new BigDecimal("100.000")),
                new OpeningStockService.OpeningLine("MAT-002", new BigDecimal("100.000")),
                new OpeningStockService.OpeningLine("FG-001", new BigDecimal("20.000"))));
        boolean secondary = service.ensureWarehouse("WH-002", List.of(
                new OpeningStockService.OpeningLine("MAT-001", new BigDecimal("10.000")),
                new OpeningStockService.OpeningLine("MAT-002", new BigDecimal("10.000")),
                new OpeningStockService.OpeningLine("FG-001", new BigDecimal("10.000"))));
        if (!primary || !secondary) {
            throw BusinessException.conflict("DEMO_MASTER_NOT_READY", "演示产品或仓库尚未创建或已停用");
        }
        return new Result("READY", List.of("WH-001", "WH-002"));
    }

    public record Result(String status, List<String> warehouses) {
    }
}
