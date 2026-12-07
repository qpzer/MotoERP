package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.InventoryQueryDtos.LedgerResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStockLedger;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockLedgerMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import org.springframework.stereotype.Service;

import java.util.Collection;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class LedgerQueryService {

    private final InvStockLedgerMapper ledgers;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;

    public LedgerQueryService(InvStockLedgerMapper ledgers, InvItemMapper items, InvWarehouseMapper warehouses) {
        this.ledgers = ledgers;
        this.items = items;
        this.warehouses = warehouses;
    }

    public PageResult<LedgerResponse> list(int page, int size, String requestId, String movementType,
                                           String bizType, Long bizId, Long itemId, Long warehouseId,
                                           String sort) {
        LambdaQueryWrapper<InvStockLedger> query = Wrappers.lambdaQuery();
        if (requestId != null && !requestId.isBlank()) {
            query.eq(InvStockLedger::getRequestId, requestId);
        }
        if (movementType != null && !movementType.isBlank()) {
            query.eq(InvStockLedger::getMovementType, movementType);
        }
        if (bizType != null && !bizType.isBlank()) {
            query.eq(InvStockLedger::getBizType, bizType);
        }
        if (bizId != null) {
            query.eq(InvStockLedger::getBizId, bizId);
        }
        if (itemId != null) {
            query.eq(InvStockLedger::getItemId, itemId);
        }
        if (warehouseId != null) {
            query.eq(InvStockLedger::getWarehouseId, warehouseId);
        }
        applySort(query, sort);
        Page<InvStockLedger> result = ledgers.selectPage(new Page<>(page, size), query);
        Map<Long, InvItem> itemMap = itemMap(result.getRecords().stream()
                .map(InvStockLedger::getItemId).toList());
        Map<Long, InvWarehouse> warehouseMap = warehouseMap(result.getRecords().stream()
                .map(InvStockLedger::getWarehouseId).toList());
        List<LedgerResponse> content = result.getRecords().stream().map(ledger -> {
            InvItem item = itemMap.get(ledger.getItemId());
            InvWarehouse warehouse = warehouseMap.get(ledger.getWarehouseId());
            return new LedgerResponse(ledger.getId(), ledger.getMovementNo(), ledger.getRequestId(),
                    ledger.getMovementType(), ledger.getLineNo(), ledger.getBizType(), ledger.getBizId(),
                    ledger.getBizLineId(), ledger.getItemId(), item == null ? null : item.getCode(),
                    item == null ? null : item.getName(), item == null ? null : item.getUnit(),
                    ledger.getWarehouseId(), warehouse == null ? null : warehouse.getCode(),
                    warehouse == null ? null : warehouse.getName(), ledger.getOnHandDelta(),
                    ledger.getReservedDelta(), InventorySupport.toInstant(ledger.getOccurredAt()),
                    InventorySupport.toInstant(ledger.getCreatedAt()),
                    InventorySupport.toInstant(ledger.getUpdatedAt()));
        }).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    private void applySort(LambdaQueryWrapper<InvStockLedger> query, String sort) {
        String key = (sort == null ? "occurredAt,desc" : sort).toLowerCase(Locale.ROOT);
        boolean ascending = key.endsWith(",asc");
        if (key.startsWith("requestid,")) {
            query.orderBy(true, ascending, InvStockLedger::getRequestId);
        } else if (key.startsWith("movementtype,")) {
            query.orderBy(true, ascending, InvStockLedger::getMovementType);
        } else if (key.startsWith("lineno,")) {
            query.orderBy(true, ascending, InvStockLedger::getLineNo);
        } else if (key.startsWith("id,")) {
            query.orderBy(true, ascending, InvStockLedger::getId);
        } else {
            query.orderBy(true, ascending, InvStockLedger::getOccurredAt);
        }
    }

    private Map<Long, InvItem> itemMap(Collection<Long> ids) {
        List<Long> distinct = ids.stream().filter(Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return items.selectByIds(distinct).stream()
                .collect(Collectors.toMap(InvItem::getId, Function.identity()));
    }

    private Map<Long, InvWarehouse> warehouseMap(Collection<Long> ids) {
        List<Long> distinct = ids.stream().filter(Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return warehouses.selectByIds(distinct).stream()
                .collect(Collectors.toMap(InvWarehouse::getId, Function.identity()));
    }
}
