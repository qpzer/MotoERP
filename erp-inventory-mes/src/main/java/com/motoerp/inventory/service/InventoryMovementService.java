package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.api.BusinessException;
import com.motoerp.inventory.api.InventoryEventDtos.PurchaseReceiptCommand;
import com.motoerp.inventory.api.InventoryEventDtos.PurchaseReceiptLine;
import com.motoerp.inventory.api.InventoryEventDtos.SalesShipmentCommand;
import com.motoerp.inventory.api.InventoryEventDtos.SalesShipmentLine;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStock;
import com.motoerp.inventory.domain.InvStockLedger;
import com.motoerp.inventory.domain.InvStockReservation;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockLedgerMapper;
import com.motoerp.inventory.mapper.InvStockMapper;
import com.motoerp.inventory.mapper.InvStockReservationMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class InventoryMovementService {

    private final InvStockMapper stocks;
    private final InvStockReservationMapper reservations;
    private final InvStockLedgerMapper ledgers;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;

    public InventoryMovementService(InvStockMapper stocks, InvStockReservationMapper reservations,
                                    InvStockLedgerMapper ledgers, InvItemMapper items,
                                    InvWarehouseMapper warehouses) {
        this.stocks = stocks;
        this.reservations = reservations;
        this.ledgers = ledgers;
        this.items = items;
        this.warehouses = warehouses;
    }

    public void ship(SalesShipmentCommand command, String requestId) {
        requireIdentity(command.shipmentId(), command.shipmentNo(), command.salesOrderId(), command.warehouseId());
        requireNoMovement("SALES_SHIPMENT", command.shipmentId(), "SALES_SHIP");
        requireActiveWarehouse(command.warehouseId());
        List<SalesShipmentLine> lines = command.lines();
        if (lines == null || lines.isEmpty()) {
            throw BusinessException.conflict("INV_DUPLICATE_MOVEMENT", "发货明细不能为空");
        }
        requireActiveItems(lines.stream().map(SalesShipmentLine::itemId).toList());
        Set<Long> lineIds = new HashSet<>();
        Set<Integer> lineNos = new HashSet<>();
        for (SalesShipmentLine line : lines) {
            if (line == null || line.salesOrderLineId() == null || line.lineNo() == null || line.itemId() == null
                    || line.quantity() == null || line.quantity().signum() <= 0
                    || !lineIds.add(line.salesOrderLineId()) || !lineNos.add(line.lineNo())) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "发货明细或行号不完整");
            }
        }
        Map<Long, SalesShipmentLine> byLineId = lines.stream().collect(Collectors.toMap(
                SalesShipmentLine::salesOrderLineId, Function.identity()));
        List<InvStockReservation> reserved = reservations.selectList(Wrappers.<InvStockReservation>lambdaQuery()
                .eq(InvStockReservation::getOwnerType, "SALES_ORDER")
                .eq(InvStockReservation::getOwnerId, command.salesOrderId())
                .eq(InvStockReservation::getStatus, "RESERVED")
                .orderByAsc(InvStockReservation::getItemId)
                .orderByAsc(InvStockReservation::getWarehouseId)
                .orderByAsc(InvStockReservation::getOwnerLineId)
                .last("FOR UPDATE"));
        if (reserved.size() != lines.size()) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "销售预占行与发货明细不一致");
        }
        for (InvStockReservation reservation : reserved) {
            if (!("SO-CONFIRM:" + command.salesOrderId()).equals(reservation.getRequestId())) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "销售预占请求来源不一致");
            }
            SalesShipmentLine line = byLineId.get(reservation.getOwnerLineId());
            if (line == null || !reservation.getItemId().equals(line.itemId())
                    || !reservation.getWarehouseId().equals(command.warehouseId())
                    || reservation.getQuantity().compareTo(line.quantity()) != 0) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "销售预占内容与发货明细不一致");
            }
            if (stocks.consumeReserved(line.itemId(), command.warehouseId(), line.quantity()) != 1) {
                throw BusinessException.conflict("INV_STOCK_NOT_ENOUGH", "产品 " + line.itemCode() + " 在手或预占库存不足");
            }
            if (reservations.markConsumed(reservation.getId()) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占已被其他操作处理");
            }
            appendLedger(requestId, "SALES_SHIP", line.lineNo(), "SALES_SHIPMENT", command.shipmentId(),
                    line.salesOrderLineId(), line.itemId(), command.warehouseId(),
                    line.quantity().negate(), line.quantity().negate());
        }
    }

    public void receive(PurchaseReceiptCommand command, String requestId) {
        requireIdentity(command.receiptId(), command.receiptNo(), command.purchaseOrderId(), command.warehouseId());
        requireNoMovement("PURCHASE_RECEIPT", command.receiptId(), "PURCHASE_RECEIVE");
        requireActiveWarehouse(command.warehouseId());
        List<PurchaseReceiptLine> lines = command.lines();
        if (lines == null || lines.isEmpty()) {
            throw BusinessException.conflict("INV_DUPLICATE_MOVEMENT", "收货明细不能为空");
        }
        requireActiveItems(lines.stream().map(PurchaseReceiptLine::itemId).toList());
        Set<Long> lineIds = new HashSet<>();
        Set<Integer> lineNos = new HashSet<>();
        List<PurchaseReceiptLine> sorted = lines.stream().sorted(Comparator.comparing(PurchaseReceiptLine::itemId)
                .thenComparing(PurchaseReceiptLine::lineNo)).toList();
        for (PurchaseReceiptLine line : sorted) {
            if (line == null || line.purchaseOrderLineId() == null || line.lineNo() == null || line.itemId() == null
                    || line.quantity() == null || line.quantity().signum() <= 0
                    || !lineIds.add(line.purchaseOrderLineId()) || !lineNos.add(line.lineNo())) {
                throw BusinessException.conflict("COMMON_VALIDATION_FAILED", "收货明细或行号不完整");
            }
            ensureStock(line.itemId(), command.warehouseId());
            if (stocks.addOnHand(line.itemId(), command.warehouseId(), line.quantity()) != 1) {
                throw BusinessException.conflict("INV_STOCK_NOT_ENOUGH", "采购入库库存更新失败");
            }
            appendLedger(requestId, "PURCHASE_RECEIVE", line.lineNo(), "PURCHASE_RECEIPT", command.receiptId(),
                    line.purchaseOrderLineId(), line.itemId(), command.warehouseId(), line.quantity(), BigDecimal.ZERO);
        }
    }

    private void requireIdentity(Long instructionId, String instructionNo, Long orderId, Long warehouseId) {
        if (instructionId == null || instructionId <= 0 || orderId == null || orderId <= 0
                || warehouseId == null || warehouseId <= 0 || instructionNo == null || instructionNo.isBlank()) {
            throw BusinessException.conflict("COMMON_VALIDATION_FAILED", "指令身份或仓库不完整");
        }
    }

    private void requireNoMovement(String bizType, Long bizId, String movementType) {
        if (ledgers.selectCount(Wrappers.<InvStockLedger>lambdaQuery()
                .eq(InvStockLedger::getBizType, bizType).eq(InvStockLedger::getBizId, bizId)
                .eq(InvStockLedger::getMovementType, movementType)) > 0) {
            throw BusinessException.conflict("INV_DUPLICATE_MOVEMENT", "该业务指令已完成库存处理");
        }
    }

    private void requireActiveWarehouse(long warehouseId) {
        InvWarehouse warehouse = warehouses.selectById(warehouseId);
        if (warehouse == null || !"ACTIVE".equals(warehouse.getStatus())) {
            throw BusinessException.conflict("INV_WAREHOUSE_DISABLED", "仓库不存在或已停用");
        }
    }

    private void requireActiveItems(List<Long> ids) {
        if (ids.stream().anyMatch(id -> id == null || id <= 0)) {
            throw BusinessException.conflict("COMMON_VALIDATION_FAILED", "产品 ID 不完整");
        }
        List<Long> distinct = ids.stream().distinct().toList();
        List<InvItem> found = items.selectByIds(distinct);
        if (found.size() != distinct.size() || found.stream().anyMatch(item -> !"ACTIVE".equals(item.getStatus()))) {
            throw BusinessException.conflict("INV_ITEM_DISABLED", "产品不存在或已停用");
        }
    }

    private void ensureStock(long itemId, long warehouseId) {
        InvStock existing = stocks.selectOne(Wrappers.<InvStock>lambdaQuery()
                .eq(InvStock::getItemId, itemId).eq(InvStock::getWarehouseId, warehouseId));
        if (existing == null) {
            InvStock stock = new InvStock();
            stock.setItemId(itemId);
            stock.setWarehouseId(warehouseId);
            stock.setOnHandQty(BigDecimal.ZERO);
            stock.setReservedQty(BigDecimal.ZERO);
            stock.setVersion(0);
            stocks.insert(stock);
        }
    }

    private void appendLedger(String requestId, String movementType, int lineNo, String bizType, long bizId,
                              long bizLineId, long itemId, long warehouseId, BigDecimal onHandDelta,
                              BigDecimal reservedDelta) {
        InvStockLedger ledger = new InvStockLedger();
        ledger.setMovementNo(InventorySupport.movementNo(movementType.startsWith("SALES") ? "SS" : "PR", lineNo));
        ledger.setRequestId(requestId);
        ledger.setMovementType(movementType);
        ledger.setLineNo(lineNo);
        ledger.setBizType(bizType);
        ledger.setBizId(bizId);
        ledger.setBizLineId(bizLineId);
        ledger.setItemId(itemId);
        ledger.setWarehouseId(warehouseId);
        ledger.setOnHandDelta(onHandDelta);
        ledger.setReservedDelta(reservedDelta);
        ledger.setOccurredAt(InventorySupport.utcNow());
        try {
            ledgers.insert(ledger);
        } catch (DuplicateKeyException ex) {
            Logger log = LoggerFactory.getLogger(InventoryMovementService.class);
            log.warn("inventory ledger unique conflict bizType={} bizId={} movementType={} detail={}",
                    bizType, bizId, movementType, ex.getMostSpecificCause().getMessage());
            throw BusinessException.conflict("INV_DUPLICATE_MOVEMENT", "库存流水已存在，拒绝重复变更");
        }
    }
}
