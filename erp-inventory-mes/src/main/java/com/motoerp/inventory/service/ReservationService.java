package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.api.BusinessException;
import com.motoerp.inventory.api.ReservationDtos.ReleaseRequest;
import com.motoerp.inventory.api.ReservationDtos.ReservationLineRequest;
import com.motoerp.inventory.api.ReservationDtos.ReservationLineResponse;
import com.motoerp.inventory.api.ReservationDtos.ReservationResult;
import com.motoerp.inventory.api.ReservationDtos.ReserveRequest;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStockLedger;
import com.motoerp.inventory.domain.InvStockReservation;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockLedgerMapper;
import com.motoerp.inventory.mapper.InvStockMapper;
import com.motoerp.inventory.mapper.InvStockReservationMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class ReservationService {

    private static final String SALES_ORDER = "SALES_ORDER";
    private static final String RESERVED = "RESERVED";
    private static final String RELEASED = "RELEASED";
    private static final String SALES_RESERVE = "SALES_RESERVE";
    private static final String SALES_RELEASE = "SALES_RELEASE";

    private final InvStockMapper stocks;
    private final InvStockReservationMapper reservations;
    private final InvStockLedgerMapper ledgers;
    private final InvItemMapper itemMapper;
    private final InvWarehouseMapper warehouses;

    public ReservationService(InvStockMapper stocks, InvStockReservationMapper reservations,
                              InvStockLedgerMapper ledgers, InvItemMapper itemMapper,
                              InvWarehouseMapper warehouses) {
        this.stocks = stocks;
        this.reservations = reservations;
        this.ledgers = ledgers;
        this.itemMapper = itemMapper;
        this.warehouses = warehouses;
    }

    @Transactional
    public ReservationResult reserve(ReserveRequest request) {
        if (!SALES_ORDER.equals(request.ownerType())) {
            throw BusinessException.badRequest("仅支持 SALES_ORDER 预占");
        }
        List<ReservationLineRequest> lines = validateLines(request.warehouseId(), request.lines());
        warehouse(request.warehouseId());
        Map<Long, InvItem> itemMap = activeItems(lines);
        List<InvStockReservation> existing = reservations.selectList(
                Wrappers.<InvStockReservation>lambdaQuery()
                        .eq(InvStockReservation::getRequestId, request.requestId()));
        if (!existing.isEmpty()) {
            Map<String, Integer> lineNos = reserveLineNos(List.of(request.requestId()));
            return replay(request, lines, existing, lineNos);
        }
        List<InvStockLedger> requestLedgers = ledgers.selectList(
                Wrappers.<InvStockLedger>lambdaQuery()
                        .eq(InvStockLedger::getRequestId, request.requestId())
                        .eq(InvStockLedger::getMovementType, SALES_RESERVE));
        if (!requestLedgers.isEmpty()) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占请求已存在但不完整");
        }
        List<Long> lineIds = lines.stream().map(ReservationLineRequest::lineId).toList();
        List<InvStockReservation> ownerConflicts = reservations.selectList(
                Wrappers.<InvStockReservation>lambdaQuery()
                        .eq(InvStockReservation::getOwnerType, request.ownerType())
                        .eq(InvStockReservation::getOwnerId, request.ownerId())
                        .in(InvStockReservation::getOwnerLineId, lineIds));
        if (!ownerConflicts.isEmpty()) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "订单行已被其他预占请求占用");
        }
        List<InvStockReservation> inserted = new ArrayList<>();
        for (ReservationLineRequest line : lines) {
            int updated = stocks.reserve(line.itemId(), request.warehouseId(), line.quantity());
            if (updated != 1) {
                InvItem item = itemMap.get(line.itemId());
                throw BusinessException.conflict("INV_STOCK_NOT_ENOUGH",
                        "产品 " + (item == null ? line.itemId() : item.getCode())
                                + " 在仓库 " + request.warehouseId() + " 可用库存不足");
            }
            InvStockReservation reservation = new InvStockReservation();
            reservation.setRequestId(request.requestId());
            reservation.setOwnerType(request.ownerType());
            reservation.setOwnerId(request.ownerId());
            reservation.setOwnerLineId(line.lineId());
            reservation.setItemId(line.itemId());
            reservation.setWarehouseId(request.warehouseId());
            reservation.setQuantity(line.quantity());
            reservation.setStatus(RESERVED);
            try {
                if (reservations.insert(reservation) != 1) {
                    throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占记录写入失败");
                }
            } catch (DuplicateKeyException ex) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占记录已存在");
            }
            InvStockLedger ledger = new InvStockLedger();
            ledger.setMovementNo(InventorySupport.movementNo("SR", line.lineNo()));
            ledger.setRequestId(request.requestId());
            ledger.setMovementType(SALES_RESERVE);
            ledger.setLineNo(line.lineNo());
            ledger.setBizType(SALES_ORDER);
            ledger.setBizId(request.ownerId());
            ledger.setBizLineId(line.lineId());
            ledger.setItemId(line.itemId());
            ledger.setWarehouseId(request.warehouseId());
            ledger.setOnHandDelta(BigDecimal.ZERO);
            ledger.setReservedDelta(line.quantity());
            ledger.setOccurredAt(InventorySupport.utcNow());
            try {
                if (ledgers.insert(ledger) != 1) {
                    throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占流水写入失败");
                }
            } catch (DuplicateKeyException ex) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占流水已存在");
            }
            inserted.add(reservation);
        }
        return result(request, lines, byLineId(inserted), RESERVED);
    }

    @Transactional
    public ReservationResult release(ReleaseRequest request) {
        if (!SALES_ORDER.equals(request.ownerType())) {
            throw BusinessException.badRequest("仅支持 SALES_ORDER 释放");
        }
        List<InvStockReservation> rows = reservations.selectList(
                Wrappers.<InvStockReservation>lambdaQuery()
                        .eq(InvStockReservation::getOwnerType, request.ownerType())
                        .eq(InvStockReservation::getOwnerId, request.ownerId()));
        if (rows.isEmpty()) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "没有可释放的预占记录");
        }
        boolean allReleased = rows.stream().allMatch(row -> RELEASED.equals(row.getStatus()));
        boolean allReserved = rows.stream().allMatch(row -> RESERVED.equals(row.getStatus()));
        if (!allReleased && !allReserved) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占状态不允许释放");
        }
        Map<String, Integer> lineNos = reserveLineNos(rows.stream()
                .map(InvStockReservation::getRequestId).distinct().toList());
        for (InvStockReservation row : rows) {
            if (lineNos.get(lineKey(row.getRequestId(), row.getOwnerLineId())) == null) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占流水缺失");
            }
        }
        List<InvStockReservation> sorted = new ArrayList<>(rows);
        sorted.sort(Comparator.comparing(InvStockReservation::getItemId)
                .thenComparing(InvStockReservation::getWarehouseId)
                .thenComparing(InvStockReservation::getOwnerLineId));
        if (allReleased) {
            return releaseResult(request, sorted, lineNos);
        }
        for (InvStockReservation row : sorted) {
            Integer lineNo = lineNos.get(lineKey(row.getRequestId(), row.getOwnerLineId()));
            if (stocks.release(row.getItemId(), row.getWarehouseId(), row.getQuantity()) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "库存预占量不足或已变化");
            }
            if (reservations.markReleased(row.getId()) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占状态已变化");
            }
            InvStockLedger ledger = new InvStockLedger();
            ledger.setMovementNo(InventorySupport.movementNo("SL", lineNo));
            ledger.setRequestId(request.requestId());
            ledger.setMovementType(SALES_RELEASE);
            ledger.setLineNo(lineNo);
            ledger.setBizType(SALES_ORDER);
            ledger.setBizId(request.ownerId());
            ledger.setBizLineId(row.getOwnerLineId());
            ledger.setItemId(row.getItemId());
            ledger.setWarehouseId(row.getWarehouseId());
            ledger.setOnHandDelta(BigDecimal.ZERO);
            ledger.setReservedDelta(row.getQuantity().negate());
            ledger.setOccurredAt(InventorySupport.utcNow());
            try {
                if (ledgers.insert(ledger) != 1) {
                    throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "释放流水写入失败");
                }
            } catch (DuplicateKeyException ex) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "释放流水已存在");
            }
            row.setStatus(RELEASED);
        }
        return releaseResult(request, sorted, lineNos);
    }

    private List<ReservationLineRequest> validateLines(Long warehouseId, List<ReservationLineRequest> requested) {
        Set<Long> lineIds = new HashSet<>();
        Set<Integer> lineNos = new HashSet<>();
        Set<Long> itemIds = new HashSet<>();
        for (ReservationLineRequest line : requested) {
            if (line == null || line.lineId() == null || line.lineNo() == null || line.itemId() == null
                    || line.quantity() == null || line.quantity().signum() <= 0) {
                throw BusinessException.badRequest("预占行不完整或数量非法");
            }
            if (!lineIds.add(line.lineId())) {
                throw BusinessException.badRequest("订单行 ID 不能重复");
            }
            if (!lineNos.add(line.lineNo())) {
                throw BusinessException.badRequest("订单行号不能重复");
            }
            if (!itemIds.add(line.itemId())) {
                throw BusinessException.badRequest("同一预占请求中产品不能重复");
            }
        }
        List<ReservationLineRequest> sorted = new ArrayList<>(requested);
        sorted.sort(Comparator.comparing(ReservationLineRequest::itemId)
                .thenComparing(line -> warehouseId)
                .thenComparing(ReservationLineRequest::lineId));
        return sorted;
    }

    private InvWarehouse warehouse(Long warehouseId) {
        InvWarehouse warehouse = warehouses.selectById(warehouseId);
        if (warehouse == null || !"ACTIVE".equals(warehouse.getStatus())) {
            throw BusinessException.badRequest("仓库不存在或已停用");
        }
        return warehouse;
    }

    private Map<Long, InvItem> activeItems(List<ReservationLineRequest> lines) {
        List<Long> ids = lines.stream().map(ReservationLineRequest::itemId).distinct().toList();
        List<InvItem> found = itemMapper.selectByIds(ids);
        if (found.size() != ids.size()
                || found.stream().anyMatch(item -> !"ACTIVE".equals(item.getStatus()))) {
            throw BusinessException.badRequest("产品不存在或已停用");
        }
        return found.stream().collect(Collectors.toMap(InvItem::getId, Function.identity()));
    }

    private ReservationResult replay(ReserveRequest request, List<ReservationLineRequest> lines,
                                     List<InvStockReservation> existing, Map<String, Integer> lineNos) {
        if (existing.size() != lines.size() || lineNos.size() != existing.size()) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占请求内容不一致");
        }
        Map<Long, InvStockReservation> byLineId = byLineId(existing);
        for (ReservationLineRequest line : lines) {
            InvStockReservation reservation = byLineId.get(line.lineId());
            if (reservation == null
                    || !request.ownerType().equals(reservation.getOwnerType())
                    || !request.ownerId().equals(reservation.getOwnerId())
                    || !request.warehouseId().equals(reservation.getWarehouseId())
                    || !line.itemId().equals(reservation.getItemId())
                    || line.quantity().compareTo(reservation.getQuantity()) != 0
                    || !RESERVED.equals(reservation.getStatus())) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占请求内容不一致");
            }
            Integer lineNo = lineNos.get(lineKey(request.requestId(), line.lineId()));
            if (lineNo == null || !line.lineNo().equals(lineNo)) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占行号不一致");
            }
        }
        return result(request, lines, byLineId, RESERVED);
    }

    private Map<String, Integer> reserveLineNos(List<String> requestIds) {
        List<String> distinct = requestIds.stream().filter(id -> id != null).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return ledgers.selectList(Wrappers.<InvStockLedger>lambdaQuery()
                        .in(InvStockLedger::getRequestId, distinct)
                        .in(InvStockLedger::getMovementType, List.of(SALES_RESERVE, "PRODUCTION_RESERVE")))
                .stream().filter(ledger -> ledger.getBizLineId() != null)
                .collect(Collectors.toMap(
                        ledger -> lineKey(ledger.getRequestId(), ledger.getBizLineId()),
                        InvStockLedger::getLineNo, (left, right) -> left));
    }

    private ReservationResult result(ReserveRequest request, List<ReservationLineRequest> lines,
                                     Map<Long, InvStockReservation> rows, String status) {
        List<ReservationLineResponse> resultLines = lines.stream().map(line -> {
            InvStockReservation row = rows.get(line.lineId());
            return new ReservationLineResponse(row.getId(), line.lineId(), line.lineNo(), line.itemId(),
                    request.warehouseId(), line.quantity(), status);
        }).toList();
        return new ReservationResult(request.requestId(), request.ownerType(), request.ownerId(),
                status, resultLines);
    }

    private ReservationResult releaseResult(ReleaseRequest request, List<InvStockReservation> rows,
                                            Map<String, Integer> lineNos) {
        List<ReservationLineResponse> resultLines = rows.stream().map(row -> {
            Integer lineNo = lineNos.get(lineKey(row.getRequestId(), row.getOwnerLineId()));
            return new ReservationLineResponse(row.getId(), row.getOwnerLineId(), lineNo, row.getItemId(),
                    row.getWarehouseId(), row.getQuantity(), RELEASED);
        }).toList();
        return new ReservationResult(request.requestId(), request.ownerType(), request.ownerId(),
                RELEASED, resultLines);
    }

    private Map<Long, InvStockReservation> byLineId(List<InvStockReservation> rows) {
        return rows.stream().collect(Collectors.toMap(InvStockReservation::getOwnerLineId,
                Function.identity(), (left, right) -> left));
    }

    private String lineKey(String requestId, Long lineId) {
        return requestId + "|" + lineId;
    }
}
