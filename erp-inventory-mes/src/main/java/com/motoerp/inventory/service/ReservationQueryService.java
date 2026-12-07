package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.InventoryQueryDtos.ReservationResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStockLedger;
import com.motoerp.inventory.domain.InvStockReservation;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockLedgerMapper;
import com.motoerp.inventory.mapper.InvStockReservationMapper;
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
public class ReservationQueryService {

    private final InvStockReservationMapper reservations;
    private final InvStockLedgerMapper ledgers;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;

    public ReservationQueryService(InvStockReservationMapper reservations, InvStockLedgerMapper ledgers,
                                   InvItemMapper items, InvWarehouseMapper warehouses) {
        this.reservations = reservations;
        this.ledgers = ledgers;
        this.items = items;
        this.warehouses = warehouses;
    }

    public PageResult<ReservationResponse> list(int page, int size, String requestId, String ownerType,
                                                Long ownerId, Long itemId, Long warehouseId, String status,
                                                String sort) {
        LambdaQueryWrapper<InvStockReservation> query = Wrappers.lambdaQuery();
        if (requestId != null && !requestId.isBlank()) {
            query.eq(InvStockReservation::getRequestId, requestId);
        }
        if (ownerType != null && !ownerType.isBlank()) {
            query.eq(InvStockReservation::getOwnerType, ownerType);
        }
        if (ownerId != null) {
            query.eq(InvStockReservation::getOwnerId, ownerId);
        }
        if (itemId != null) {
            query.eq(InvStockReservation::getItemId, itemId);
        }
        if (warehouseId != null) {
            query.eq(InvStockReservation::getWarehouseId, warehouseId);
        }
        if (status != null && !status.isBlank()) {
            query.eq(InvStockReservation::getStatus, status);
        }
        applySort(query, sort);
        Page<InvStockReservation> result = reservations.selectPage(new Page<>(page, size), query);
        Map<Long, InvItem> itemMap = itemMap(result.getRecords().stream()
                .map(InvStockReservation::getItemId).toList());
        Map<Long, InvWarehouse> warehouseMap = warehouseMap(result.getRecords().stream()
                .map(InvStockReservation::getWarehouseId).toList());
        Map<String, Integer> lineNos = lineNos(result.getRecords());
        List<ReservationResponse> content = result.getRecords().stream().map(reservation -> {
            InvItem item = itemMap.get(reservation.getItemId());
            InvWarehouse warehouse = warehouseMap.get(reservation.getWarehouseId());
            return new ReservationResponse(reservation.getId(), reservation.getRequestId(),
                    reservation.getOwnerType(), reservation.getOwnerId(), reservation.getOwnerLineId(),
                    lineNos.get(lineKey(reservation.getRequestId(), reservation.getOwnerLineId())),
                    reservation.getItemId(), item == null ? null : item.getCode(),
                    item == null ? null : item.getName(), item == null ? null : item.getUnit(),
                    reservation.getWarehouseId(), warehouse == null ? null : warehouse.getCode(),
                    warehouse == null ? null : warehouse.getName(), reservation.getQuantity(),
                    reservation.getStatus(), InventorySupport.toInstant(reservation.getCreatedAt()),
                    InventorySupport.toInstant(reservation.getUpdatedAt()));
        }).toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    private void applySort(LambdaQueryWrapper<InvStockReservation> query, String sort) {
        String key = (sort == null ? "createdAt,desc" : sort).toLowerCase(Locale.ROOT);
        boolean ascending = key.endsWith(",asc");
        if (key.startsWith("updatedat,")) {
            query.orderBy(true, ascending, InvStockReservation::getUpdatedAt);
        } else if (key.startsWith("requestid,")) {
            query.orderBy(true, ascending, InvStockReservation::getRequestId);
        } else if (key.startsWith("status,")) {
            query.orderBy(true, ascending, InvStockReservation::getStatus);
        } else if (key.startsWith("quantity,")) {
            query.orderBy(true, ascending, InvStockReservation::getQuantity);
        } else {
            query.orderBy(true, ascending, InvStockReservation::getCreatedAt);
        }
    }

    private Map<String, Integer> lineNos(List<InvStockReservation> records) {
        List<String> requestIds = records.stream().map(InvStockReservation::getRequestId)
                .filter(Objects::nonNull).distinct().toList();
        if (requestIds.isEmpty()) {
            return Map.of();
        }
        return ledgers.selectList(Wrappers.<InvStockLedger>lambdaQuery()
                        .in(InvStockLedger::getRequestId, requestIds)
                        .in(InvStockLedger::getMovementType, List.of("SALES_RESERVE", "PRODUCTION_RESERVE")))
                .stream().filter(ledger -> ledger.getBizLineId() != null)
                .collect(Collectors.toMap(
                        ledger -> lineKey(ledger.getRequestId(), ledger.getBizLineId()),
                        InvStockLedger::getLineNo, (left, right) -> left));
    }

    private String lineKey(String requestId, Long lineId) {
        return requestId + "|" + lineId;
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
