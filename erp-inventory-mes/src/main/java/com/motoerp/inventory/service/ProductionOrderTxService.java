package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.api.BusinessException;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvStockLedger;
import com.motoerp.inventory.domain.InvStockReservation;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.domain.MesBom;
import com.motoerp.inventory.domain.MesBomLine;
import com.motoerp.inventory.domain.MesProductionMaterial;
import com.motoerp.inventory.domain.MesProductionOrder;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvStockLedgerMapper;
import com.motoerp.inventory.mapper.InvStockMapper;
import com.motoerp.inventory.mapper.InvStockReservationMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import com.motoerp.inventory.mapper.MesBomLineMapper;
import com.motoerp.inventory.mapper.MesBomMapper;
import com.motoerp.inventory.mapper.MesProductionMaterialMapper;
import com.motoerp.inventory.mapper.MesProductionOrderMapper;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class ProductionOrderTxService {

    private static final String OWNER_TYPE = "MANUFACTURING_ORDER";
    private static final Set<String> PRODUCT_TYPES = Set.of("COMPONENT", "FINISHED_GOOD");
    private static final Set<String> COMPONENT_TYPES = Set.of("RAW_MATERIAL", "COMPONENT");

    private final MesProductionOrderMapper orders;
    private final MesProductionMaterialMapper materials;
    private final MesBomMapper boms;
    private final MesBomLineMapper bomLines;
    private final InvStockMapper stocks;
    private final InvStockReservationMapper reservations;
    private final InvStockLedgerMapper ledgers;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;
    private final ProductionOrderQueryService queries;

    public ProductionOrderTxService(MesProductionOrderMapper orders, MesProductionMaterialMapper materials,
                                    MesBomMapper boms, MesBomLineMapper bomLines, InvStockMapper stocks,
                                    InvStockReservationMapper reservations, InvStockLedgerMapper ledgers,
                                    InvItemMapper items, InvWarehouseMapper warehouses,
                                    ProductionOrderQueryService queries) {
        this.orders = orders;
        this.materials = materials;
        this.boms = boms;
        this.bomLines = bomLines;
        this.stocks = stocks;
        this.reservations = reservations;
        this.ledgers = ledgers;
        this.items = items;
        this.warehouses = warehouses;
        this.queries = queries;
    }

    @Transactional(rollbackFor = Exception.class)
    public ProductionOrderResponse release(long id, Integer version) {
        MesProductionOrder order = entityForUpdate(id);
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_RELEASABLE", "只有草稿生产订单可以下达");
        }
        requireVersion(order.getVersion(), version);
        MesBom bom = boms.selectForUpdate(order.getBomId());
        if (bom == null || !"ACTIVE".equals(bom.getStatus())) {
            throw BusinessException.conflict("MES_BOM_NOT_ACTIVE", "生产订单所选 BOM 不再生效");
        }
        if (!order.getProductItemId().equals(bom.getProductItemId())
                || !order.getBomVersion().equals(bom.getBomVersion())) {
            throw BusinessException.conflict("MES_PRODUCTION_BOM_MISMATCH", "生产订单 BOM 归属或版本不一致");
        }
        InvItem product = items.selectById(order.getProductItemId());
        if (product == null || !"ACTIVE".equals(product.getStatus())
                || !PRODUCT_TYPES.contains(product.getItemType())) {
            throw BusinessException.conflict("MES_PRODUCTION_PRODUCT_INVALID", "生产产品不存在或已停用");
        }
        InvWarehouse warehouse = warehouses.selectById(order.getWarehouseId());
        if (warehouse == null || !"ACTIVE".equals(warehouse.getStatus())) {
            throw BusinessException.conflict("MES_PRODUCTION_WAREHOUSE_INVALID", "生产仓库不存在或已停用");
        }
        List<MesBomLine> sourceLines = bomLines.selectList(Wrappers.<MesBomLine>lambdaQuery()
                .eq(MesBomLine::getBomId, bom.getId())
                .orderByAsc(MesBomLine::getLineNo));
        if (sourceLines.isEmpty()) {
            throw BusinessException.conflict("MES_BOM_EMPTY", "BOM 至少需要一行物料才能下达");
        }
        List<PreparedMaterial> prepared = new ArrayList<>();
        for (MesBomLine line : sourceLines) {
            InvItem component = items.selectById(line.getComponentItemId());
            if (component == null || !"ACTIVE".equals(component.getStatus())
                    || !COMPONENT_TYPES.contains(component.getItemType())) {
                throw BusinessException.conflict("MES_PRODUCTION_COMPONENT_INVALID",
                        "组件 " + line.getComponentItemId() + " 不存在或已停用");
            }
            BigDecimal requiredQty = requiredQuantity(line.getQuantity(), order.getPlannedQty(), component);
            MesProductionMaterial material = new MesProductionMaterial();
            material.setProductionOrderId(order.getId());
            material.setLineNo(line.getLineNo());
            material.setComponentItemId(component.getId());
            material.setRequiredQty(requiredQty);
            material.setIssuedQty(BigDecimal.ZERO);
            try {
                materials.insert(material);
            } catch (DuplicateKeyException ex) {
                throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产材料快照已存在");
            }
            prepared.add(new PreparedMaterial(material, component));
        }
        String requestId = "MO-RELEASE:" + id;
        List<PreparedMaterial> ordered = prepared.stream()
                .sorted(Comparator.comparing((PreparedMaterial value) -> value.component().getId())
                        .thenComparing(value -> value.material().getId()))
                .toList();
        for (PreparedMaterial value : ordered) {
            MesProductionMaterial material = value.material();
            if (stocks.reserve(material.getComponentItemId(), order.getWarehouseId(),
                    material.getRequiredQty()) != 1) {
                throw BusinessException.conflict("INV_STOCK_NOT_ENOUGH",
                        "组件 " + value.component().getCode() + " 在仓库 " + warehouse.getCode() + " 可用库存不足");
            }
            insertReservation(requestId, order.getId(), material, order.getWarehouseId());
            appendLedger(requestId, "PRODUCTION_RESERVE", "MOR", material.getLineNo(), order.getId(),
                    material.getId(), material.getComponentItemId(), order.getWarehouseId(),
                    BigDecimal.ZERO, material.getRequiredQty());
        }
        if (orders.transition(id, "DRAFT", "RELEASED", order.getVersion()) != 1) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_RELEASABLE", "生产订单已被其他请求修改");
        }
        return queries.get(id);
    }

    @Transactional(rollbackFor = Exception.class)
    public ProductionOrderResponse cancel(long id, Integer version) {
        MesProductionOrder order = entityForUpdate(id);
        if ("DRAFT".equals(order.getStatus())) {
            requireVersion(order.getVersion(), version);
            if (orders.transition(id, "DRAFT", "CANCELLED", order.getVersion()) != 1) {
                throw BusinessException.conflict("MES_PRODUCTION_NOT_CANCELLABLE", "生产订单已被其他请求修改");
            }
            return queries.get(id);
        }
        if (!"RELEASED".equals(order.getStatus())) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_CANCELLABLE", "当前生产订单状态不能取消");
        }
        requireVersion(order.getVersion(), version);
        List<MesProductionMaterial> materialRows = materialRows(id);
        if (materialRows.isEmpty()) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产材料快照缺失");
        }
        Map<Long, MesProductionMaterial> materialById = materialRows.stream()
                .collect(Collectors.toMap(MesProductionMaterial::getId, Function.identity()));
        List<InvStockReservation> rows = lockedReservations(id);
        if (rows.size() != materialById.size()) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产预占与材料快照不一致");
        }
        for (InvStockReservation row : rows) {
            MesProductionMaterial material = materialById.get(row.getOwnerLineId());
            requireReservationMatches(row, material, order, "RESERVED");
        }
        for (InvStockReservation row : rows) {
            MesProductionMaterial material = materialById.get(row.getOwnerLineId());
            if (stocks.release(row.getItemId(), row.getWarehouseId(), row.getQuantity()) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "库存预占量不足或已变化");
            }
            if (reservations.markReleased(row.getId()) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占状态已变化");
            }
            appendLedger("MO-CANCEL:" + id, "PRODUCTION_RELEASE", "MOL", material.getLineNo(), order.getId(),
                    material.getId(), row.getItemId(), row.getWarehouseId(),
                    BigDecimal.ZERO, row.getQuantity().negate());
        }
        if (orders.transition(id, "RELEASED", "CANCELLED", order.getVersion()) != 1) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_CANCELLABLE", "生产订单已被其他请求修改");
        }
        return queries.get(id);
    }

    @Transactional(rollbackFor = Exception.class)
    public ProductionOrderResponse issue(long id, Integer version) {
        MesProductionOrder order = entityForUpdate(id);
        if (!"RELEASED".equals(order.getStatus())) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_ISSUABLE", "只有已下达生产订单可以领料");
        }
        requireVersion(order.getVersion(), version);
        List<MesProductionMaterial> materialRows = materialRows(id);
        if (materialRows.isEmpty()) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产材料快照缺失");
        }
        Map<Long, MesProductionMaterial> materialById = materialRows.stream()
                .collect(Collectors.toMap(MesProductionMaterial::getId, Function.identity()));
        for (MesProductionMaterial material : materialRows) {
            if (material.getIssuedQty().signum() != 0) {
                throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产材料已发生领料");
            }
        }
        List<InvStockReservation> rows = lockedReservations(id);
        if (rows.size() != materialById.size()) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产预占与材料快照不一致");
        }
        for (InvStockReservation row : rows) {
            MesProductionMaterial material = materialById.get(row.getOwnerLineId());
            requireReservationMatches(row, material, order, "RESERVED");
        }
        for (InvStockReservation row : rows) {
            MesProductionMaterial material = materialById.get(row.getOwnerLineId());
            if (stocks.consumeReserved(row.getItemId(), row.getWarehouseId(), row.getQuantity()) != 1) {
                throw BusinessException.conflict("INV_STOCK_NOT_ENOUGH", "在手或预占库存不足，领料失败");
            }
            if (reservations.markConsumed(row.getId()) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "预占状态已变化");
            }
            if (materials.markIssued(material.getId(), material.getRequiredQty()) != 1) {
                throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "材料领用数量已变化");
            }
            appendLedger("MO-ISSUE:" + id, "PRODUCTION_ISSUE", "MOI", material.getLineNo(), order.getId(),
                    material.getId(), row.getItemId(), row.getWarehouseId(),
                    row.getQuantity().negate(), row.getQuantity().negate());
        }
        if (orders.transition(id, "RELEASED", "IN_PROGRESS", order.getVersion()) != 1) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_ISSUABLE", "生产订单已被其他请求修改");
        }
        return queries.get(id);
    }

    @Transactional(rollbackFor = Exception.class)
    public ProductionOrderResponse complete(long id, Integer version) {
        MesProductionOrder order = entityForUpdate(id);
        if (!"IN_PROGRESS".equals(order.getStatus())) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_COMPLETABLE", "只有在生产中的订单可以完工");
        }
        requireVersion(order.getVersion(), version);
        List<MesProductionMaterial> materialRows = materialRows(id);
        if (materialRows.isEmpty()) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产材料快照缺失");
        }
        Map<Long, MesProductionMaterial> materialById = materialRows.stream()
                .collect(Collectors.toMap(MesProductionMaterial::getId, Function.identity()));
        for (MesProductionMaterial material : materialRows) {
            if (material.getIssuedQty().compareTo(material.getRequiredQty()) != 0) {
                throw BusinessException.conflict("MES_PRODUCTION_NOT_COMPLETABLE", "生产材料尚未足额领用");
            }
        }
        List<InvStockReservation> rows = lockedReservations(id);
        if (rows.size() != materialById.size()) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT", "生产预占与材料快照不一致");
        }
        for (InvStockReservation row : rows) {
            MesProductionMaterial material = materialById.get(row.getOwnerLineId());
            requireReservationMatches(row, material, order, "CONSUMED");
        }
        if (items.selectById(order.getProductItemId()) == null) {
            throw BusinessException.conflict("MES_PRODUCTION_REFERENCE_INVALID", "生产产品引用不存在");
        }
        if (warehouses.selectById(order.getWarehouseId()) == null) {
            throw BusinessException.conflict("MES_PRODUCTION_REFERENCE_INVALID", "生产仓库引用不存在");
        }
        stocks.ensureStock(order.getProductItemId(), order.getWarehouseId());
        if (stocks.addOnHand(order.getProductItemId(), order.getWarehouseId(), order.getPlannedQty()) != 1) {
            throw BusinessException.conflict("INV_STOCK_NOT_ENOUGH", "产成品入库库存更新失败");
        }
        appendLedger("MO-COMPLETE:" + id, "PRODUCTION_COMPLETE", "MOF", 1, order.getId(), null,
                order.getProductItemId(), order.getWarehouseId(), order.getPlannedQty(), BigDecimal.ZERO);
        if (orders.transition(id, "IN_PROGRESS", "COMPLETED", order.getVersion()) != 1) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_COMPLETABLE", "生产订单已被其他请求修改");
        }
        return queries.get(id);
    }

    private MesProductionOrder entityForUpdate(long id) {
        MesProductionOrder order = orders.selectForUpdate(id);
        if (order == null) {
            throw BusinessException.notFound("生产订单不存在");
        }
        return order;
    }

    private void requireVersion(Integer current, Integer requested) {
        if (requested == null || !requested.equals(current)) {
            throw BusinessException.conflict("MES_PRODUCTION_VERSION_CONFLICT", "生产订单已被修改，请刷新后重试");
        }
    }

    private List<MesProductionMaterial> materialRows(long orderId) {
        return materials.selectList(Wrappers.<MesProductionMaterial>lambdaQuery()
                .eq(MesProductionMaterial::getProductionOrderId, orderId)
                .orderByAsc(MesProductionMaterial::getLineNo));
    }

    private List<InvStockReservation> lockedReservations(long orderId) {
        return reservations.selectList(Wrappers.<InvStockReservation>lambdaQuery()
                .eq(InvStockReservation::getOwnerType, OWNER_TYPE)
                .eq(InvStockReservation::getOwnerId, orderId)
                .orderByAsc(InvStockReservation::getItemId)
                .orderByAsc(InvStockReservation::getWarehouseId)
                .orderByAsc(InvStockReservation::getOwnerLineId)
                .last("FOR UPDATE"));
    }

    private void requireReservationMatches(InvStockReservation row, MesProductionMaterial material,
                                           MesProductionOrder order, String expectedStatus) {
        if (material == null
                || !("MO-RELEASE:" + order.getId()).equals(row.getRequestId())
                || !expectedStatus.equals(row.getStatus())
                || !material.getComponentItemId().equals(row.getItemId())
                || !order.getWarehouseId().equals(row.getWarehouseId())
                || material.getRequiredQty().compareTo(row.getQuantity()) != 0) {
            throw BusinessException.conflict("MES_PRODUCTION_MATERIAL_CONFLICT",
                    "生产预占与材料快照不一致");
        }
    }

    private BigDecimal requiredQuantity(BigDecimal componentQty, BigDecimal plannedQty, InvItem component) {
        BigDecimal required = componentQty.multiply(plannedQty);
        if (required.stripTrailingZeros().scale() > 3) {
            throw BusinessException.conflict("MES_PRODUCTION_QUANTITY_INVALID",
                    "组件 " + component.getCode() + " 的需求数量超过 3 位小数");
        }
        BigDecimal scaled = required.setScale(3, RoundingMode.UNNECESSARY);
        if (scaled.precision() - scaled.scale() > 15) {
            throw BusinessException.conflict("MES_PRODUCTION_QUANTITY_INVALID",
                    "组件 " + component.getCode() + " 的需求数量超出库存数量精度");
        }
        return scaled;
    }

    private void insertReservation(String requestId, long orderId, MesProductionMaterial material,
                                   long warehouseId) {
        InvStockReservation reservation = new InvStockReservation();
        reservation.setRequestId(requestId);
        reservation.setOwnerType(OWNER_TYPE);
        reservation.setOwnerId(orderId);
        reservation.setOwnerLineId(material.getId());
        reservation.setItemId(material.getComponentItemId());
        reservation.setWarehouseId(warehouseId);
        reservation.setQuantity(material.getRequiredQty());
        reservation.setStatus("RESERVED");
        try {
            if (reservations.insert(reservation) != 1) {
                throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "生产预占写入失败");
            }
        } catch (DuplicateKeyException ex) {
            throw BusinessException.conflict("INV_RESERVATION_CONFLICT", "生产预占记录已存在");
        }
    }

    private void appendLedger(String requestId, String movementType, String movementPrefix, int lineNo,
                              long orderId, Long bizLineId, long itemId, long warehouseId,
                              BigDecimal onHandDelta, BigDecimal reservedDelta) {
        InvStockLedger ledger = new InvStockLedger();
        ledger.setMovementNo(InventorySupport.movementNo(movementPrefix, lineNo));
        ledger.setRequestId(requestId);
        ledger.setMovementType(movementType);
        ledger.setLineNo(lineNo);
        ledger.setBizType(OWNER_TYPE);
        ledger.setBizId(orderId);
        ledger.setBizLineId(bizLineId);
        ledger.setItemId(itemId);
        ledger.setWarehouseId(warehouseId);
        ledger.setOnHandDelta(onHandDelta);
        ledger.setReservedDelta(reservedDelta);
        ledger.setOccurredAt(InventorySupport.utcNow());
        try {
            if (ledgers.insert(ledger) != 1) {
                throw BusinessException.conflict("INV_DUPLICATE_MOVEMENT", "生产库存流水写入失败");
            }
        } catch (DuplicateKeyException ex) {
            throw BusinessException.conflict("INV_DUPLICATE_MOVEMENT", "生产库存流水已存在，拒绝重复变更");
        }
    }

    private record PreparedMaterial(MesProductionMaterial material, InvItem component) {
    }
}
