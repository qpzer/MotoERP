package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.InventoryQueryDtos.StockResponse;
import com.motoerp.inventory.api.InventoryQueryDtos.StockSummaryResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStock;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.util.Collection;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class StockQueryService {

    private final InvStockMapper stocks;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;

    public StockQueryService(InvStockMapper stocks, InvItemMapper items, InvWarehouseMapper warehouses) {
        this.stocks = stocks;
        this.items = items;
        this.warehouses = warehouses;
    }

    public PageResult<StockResponse> list(int page, int size, Long itemId, Long warehouseId,
                                          String keyword, String sort) {
        LambdaQueryWrapper<InvStock> query = Wrappers.lambdaQuery();
        if (itemId != null) {
            query.eq(InvStock::getItemId, itemId);
        }
        if (warehouseId != null) {
            query.eq(InvStock::getWarehouseId, warehouseId);
        }
        if (keyword != null && !keyword.isBlank()) {
            String like = "%" + keyword.trim() + "%";
            List<Long> itemIds = items.selectList(Wrappers.<InvItem>lambdaQuery()
                            .like(InvItem::getCode, like).or().like(InvItem::getName, like))
                    .stream().map(InvItem::getId).toList();
            List<Long> warehouseIds = warehouses.selectList(Wrappers.<InvWarehouse>lambdaQuery()
                            .like(InvWarehouse::getCode, like).or().like(InvWarehouse::getName, like))
                    .stream().map(InvWarehouse::getId).toList();
            if (itemIds.isEmpty() && warehouseIds.isEmpty()) {
                return PageResult.of(List.of(), page, size, 0);
            }
            query.and(wrapper -> {
                if (!itemIds.isEmpty()) {
                    wrapper.in(InvStock::getItemId, itemIds);
                }
                if (!warehouseIds.isEmpty()) {
                    if (!itemIds.isEmpty()) {
                        wrapper.or();
                    }
                    wrapper.in(InvStock::getWarehouseId, warehouseIds);
                }
            });
        }
        applySort(query, sort);
        Page<InvStock> result = stocks.selectPage(new Page<>(page, size), query);
        Map<Long, InvItem> itemMap = itemMap(result.getRecords().stream().map(InvStock::getItemId).toList());
        Map<Long, InvWarehouse> warehouseMap = warehouseMap(result.getRecords().stream()
                .map(InvStock::getWarehouseId).toList());
        List<StockResponse> content = result.getRecords().stream().map(stock -> {
            InvItem item = itemMap.get(stock.getItemId());
            InvWarehouse warehouse = warehouseMap.get(stock.getWarehouseId());
            BigDecimal available = stock.getOnHandQty().subtract(stock.getReservedQty());
            return new StockResponse(stock.getId(), stock.getItemId(),
                    item == null ? null : item.getCode(), item == null ? null : item.getName(),
                    item == null ? null : item.getUnit(), stock.getWarehouseId(),
                    warehouse == null ? null : warehouse.getCode(),
                    warehouse == null ? null : warehouse.getName(),
                    stock.getOnHandQty(), stock.getReservedQty(), available, stock.getVersion(),
                    InventorySupport.toInstant(stock.getUpdatedAt()));
        }).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public StockSummaryResponse summary(Long itemId, Long warehouseId) {
        BigDecimal onHand = zero(stocks.sumOnHand(itemId, warehouseId));
        BigDecimal reserved = zero(stocks.sumReserved(itemId, warehouseId));
        return new StockSummaryResponse(onHand, reserved, onHand.subtract(reserved));
    }

    private void applySort(LambdaQueryWrapper<InvStock> query, String sort) {
        String key = (sort == null ? "updatedAt,desc" : sort).toLowerCase(Locale.ROOT);
        boolean ascending = key.endsWith(",asc");
        if (key.startsWith("onhandqty,")) {
            query.orderBy(true, ascending, InvStock::getOnHandQty);
        } else if (key.startsWith("reservedqty,")) {
            query.orderBy(true, ascending, InvStock::getReservedQty);
        } else if (key.startsWith("id,")) {
            query.orderBy(true, ascending, InvStock::getId);
        } else if (key.startsWith("itemid,")) {
            query.orderBy(true, ascending, InvStock::getItemId);
        } else if (key.startsWith("warehouseid,")) {
            query.orderBy(true, ascending, InvStock::getWarehouseId);
        } else {
            query.orderBy(true, ascending, InvStock::getUpdatedAt);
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

    private BigDecimal zero(BigDecimal value) {
        return value == null ? BigDecimal.ZERO : value;
    }
}
