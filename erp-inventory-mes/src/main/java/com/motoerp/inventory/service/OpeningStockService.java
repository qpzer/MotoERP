package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.api.BusinessException;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStock;
import com.motoerp.inventory.domain.InvStockLedger;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockLedgerMapper;
import com.motoerp.inventory.mapper.InvStockMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.util.List;
import java.util.Map;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class OpeningStockService {

    private static final Logger log = LoggerFactory.getLogger(OpeningStockService.class);
    private static final String OPENING_BALANCE = "OPENING_BALANCE";

    private final InvStockMapper stocks;
    private final InvStockLedgerMapper ledgers;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;

    public OpeningStockService(InvStockMapper stocks, InvStockLedgerMapper ledgers,
                               InvItemMapper items, InvWarehouseMapper warehouses) {
        this.stocks = stocks;
        this.ledgers = ledgers;
        this.items = items;
        this.warehouses = warehouses;
    }

    @Transactional
    public boolean ensureWarehouse(String warehouseCode, List<OpeningLine> lines) {
        String requestId = "DEMO-OPENING:" + warehouseCode;
        InvWarehouse warehouse = warehouses.selectOne(Wrappers.<InvWarehouse>lambdaQuery()
                .eq(InvWarehouse::getCode, warehouseCode));
        Map<String, InvItem> itemByCode = items.selectList(Wrappers.<InvItem>lambdaQuery()
                        .in(InvItem::getCode, lines.stream().map(OpeningLine::itemCode).toList()))
                .stream().collect(Collectors.toMap(InvItem::getCode, Function.identity()));
        List<InvStockLedger> existing = ledgers.selectList(Wrappers.<InvStockLedger>lambdaQuery()
                .eq(InvStockLedger::getRequestId, requestId)
                .eq(InvStockLedger::getMovementType, OPENING_BALANCE)
                .orderByAsc(InvStockLedger::getLineNo));
        if (!existing.isEmpty()) {
            if (warehouse == null || !matchesExisting(warehouse, lines, itemByCode, existing)) {
                throw BusinessException.conflict("COMMON_STATE_CONFLICT", "期初库存流水与请求不一致");
            }
            log.info("demo opening stock already ensured for {}", warehouseCode);
            return true;
        }
        if (warehouse == null || !"ACTIVE".equals(warehouse.getStatus())
                || itemByCode.size() != lines.size()
                || itemByCode.values().stream().anyMatch(item -> !"ACTIVE".equals(item.getStatus()))) {
            log.warn("demo opening stock skipped for {} because demo warehouse or items are missing/inactive",
                    warehouseCode);
            return false;
        }
        for (int index = 0; index < lines.size(); index++) {
            OpeningLine line = lines.get(index);
            InvItem item = itemByCode.get(line.itemCode());
            InvStock stock = stocks.selectOne(Wrappers.<InvStock>lambdaQuery()
                    .eq(InvStock::getItemId, item.getId())
                    .eq(InvStock::getWarehouseId, warehouse.getId()));
            Long stockId;
            if (stock == null) {
                InvStock created = new InvStock();
                created.setItemId(item.getId());
                created.setWarehouseId(warehouse.getId());
                created.setOnHandQty(line.quantity());
                created.setReservedQty(BigDecimal.ZERO);
                created.setVersion(0);
                if (stocks.insert(created) != 1) {
                    throw BusinessException.conflict("COMMON_STATE_CONFLICT", "期初库存创建失败");
                }
                stockId = created.getId();
            } else {
                if (stocks.addOnHand(item.getId(), warehouse.getId(), line.quantity()) != 1) {
                    throw BusinessException.conflict("COMMON_STATE_CONFLICT", "期初库存更新失败");
                }
                stockId = stock.getId();
            }
            InvStockLedger ledger = new InvStockLedger();
            ledger.setMovementNo(InventorySupport.movementNo("OB", index + 1));
            ledger.setRequestId(requestId);
            ledger.setMovementType(OPENING_BALANCE);
            ledger.setLineNo(index + 1);
            ledger.setBizType(OPENING_BALANCE);
            ledger.setBizId(stockId);
            ledger.setBizLineId(null);
            ledger.setItemId(item.getId());
            ledger.setWarehouseId(warehouse.getId());
            ledger.setOnHandDelta(line.quantity());
            ledger.setReservedDelta(BigDecimal.ZERO);
            ledger.setOccurredAt(InventorySupport.utcNow());
            try {
                if (ledgers.insert(ledger) != 1) {
                    throw BusinessException.conflict("COMMON_STATE_CONFLICT", "期初库存流水写入失败");
                }
            } catch (DuplicateKeyException ex) {
                throw BusinessException.conflict("COMMON_STATE_CONFLICT", "期初库存流水已存在");
            }
        }
        log.info("demo opening stock ensured for {}", warehouseCode);
        return true;
    }

    private boolean matchesExisting(InvWarehouse warehouse, List<OpeningLine> lines,
                                    Map<String, InvItem> itemByCode, List<InvStockLedger> existing) {
        if (existing.size() != lines.size()) {
            return false;
        }
        for (int index = 0; index < lines.size(); index++) {
            OpeningLine line = lines.get(index);
            InvItem item = itemByCode.get(line.itemCode());
            InvStockLedger ledger = existing.get(index);
            if (item == null
                    || ledger.getLineNo() == null
                    || ledger.getLineNo() != index + 1
                    || !item.getId().equals(ledger.getItemId())
                    || !warehouse.getId().equals(ledger.getWarehouseId())
                    || !OPENING_BALANCE.equals(ledger.getMovementType())
                    || !OPENING_BALANCE.equals(ledger.getBizType())
                    || ledger.getBizLineId() != null
                    || ledger.getOnHandDelta() == null
                    || ledger.getOnHandDelta().compareTo(line.quantity()) != 0
                    || ledger.getReservedDelta() == null
                    || ledger.getReservedDelta().compareTo(BigDecimal.ZERO) != 0) {
                return false;
            }
            InvStock stock = stocks.selectOne(Wrappers.<InvStock>lambdaQuery()
                    .eq(InvStock::getItemId, item.getId())
                    .eq(InvStock::getWarehouseId, warehouse.getId()));
            if (stock == null || !stock.getId().equals(ledger.getBizId())) {
                return false;
            }
        }
        return true;
    }

    public record OpeningLine(String itemCode, BigDecimal quantity) {
    }
}
