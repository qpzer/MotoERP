package com.motoerp.inventory.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderRequest;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.domain.MesBom;
import com.motoerp.inventory.domain.MesProductionOrder;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import com.motoerp.inventory.mapper.MesBomMapper;
import com.motoerp.inventory.mapper.MesProductionOrderMapper;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

@Service
public class ProductionOrderService {

    private static final Set<String> PRODUCT_TYPES = Set.of("COMPONENT", "FINISHED_GOOD");
    private static final DateTimeFormatter ORDER_DATE =
            DateTimeFormatter.ofPattern("yyyyMMdd").withZone(ZoneOffset.UTC);

    private final MesProductionOrderMapper orders;
    private final MesBomMapper boms;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;
    private final ProductionOrderQueryService queries;

    public ProductionOrderService(MesProductionOrderMapper orders, MesBomMapper boms,
                                  InvItemMapper items, InvWarehouseMapper warehouses,
                                  ProductionOrderQueryService queries) {
        this.orders = orders;
        this.boms = boms;
        this.items = items;
        this.warehouses = warehouses;
        this.queries = queries;
    }

    @Transactional(rollbackFor = Exception.class)
    public ProductionOrderResponse create(ProductionOrderRequest request) {
        MesBom bom = validateDraft(request);
        MesProductionOrder order = new MesProductionOrder();
        order.setOrderNo(newOrderNo());
        order.setProductItemId(request.productItemId());
        order.setWarehouseId(request.warehouseId());
        order.setPlannedQty(request.plannedQty());
        order.setBomId(bom.getId());
        order.setBomVersion(bom.getBomVersion());
        order.setStatus("DRAFT");
        order.setVersion(0);
        orders.insert(order);
        return queries.get(order.getId());
    }

    @Transactional(rollbackFor = Exception.class)
    public ProductionOrderResponse update(long id, ProductionOrderRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        MesProductionOrder order = orders.selectForUpdate(id);
        if (order == null) {
            throw BusinessException.notFound("生产订单不存在");
        }
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("MES_PRODUCTION_NOT_DRAFT", "只有草稿生产订单可以修改");
        }
        if (!request.version().equals(order.getVersion())) {
            throw BusinessException.conflict("MES_PRODUCTION_VERSION_CONFLICT", "生产订单已被修改，请刷新后重试");
        }
        MesBom bom = validateDraft(request);
        order.setProductItemId(request.productItemId());
        order.setWarehouseId(request.warehouseId());
        order.setPlannedQty(request.plannedQty());
        order.setBomId(bom.getId());
        order.setBomVersion(bom.getBomVersion());
        order.setVersion(request.version());
        order.setCreatedAt(null);
        order.setUpdatedAt(null);
        if (orders.updateById(order) != 1) {
            throw BusinessException.conflict("MES_PRODUCTION_VERSION_CONFLICT", "生产订单已被修改，请刷新后重试");
        }
        return queries.get(id);
    }

    private MesBom validateDraft(ProductionOrderRequest request) {
        MesBom bom = boms.selectForUpdate(request.bomId());
        if (bom == null || !"ACTIVE".equals(bom.getStatus())) {
            throw new BusinessException(HttpStatus.BAD_REQUEST, "MES_BOM_NOT_ACTIVE", "生产订单必须选择生效 BOM");
        }
        if (!request.productItemId().equals(bom.getProductItemId())) {
            throw new BusinessException(HttpStatus.BAD_REQUEST, "MES_PRODUCTION_BOM_MISMATCH",
                    "BOM 与生产产品不匹配");
        }
        InvItem product = items.selectById(request.productItemId());
        if (product == null || !"ACTIVE".equals(product.getStatus())
                || !PRODUCT_TYPES.contains(product.getItemType())) {
            throw new BusinessException(HttpStatus.BAD_REQUEST, "MES_PRODUCTION_PRODUCT_INVALID",
                    "产品必须是启用的组件或产成品");
        }
        InvWarehouse warehouse = warehouses.selectById(request.warehouseId());
        if (warehouse == null || !"ACTIVE".equals(warehouse.getStatus())) {
            throw new BusinessException(HttpStatus.BAD_REQUEST, "MES_PRODUCTION_WAREHOUSE_INVALID",
                    "仓库不存在或已停用");
        }
        return bom;
    }

    private String newOrderNo() {
        return "MO-" + ORDER_DATE.format(Instant.now()) + "-"
                + UUID.randomUUID().toString().substring(0, 8).toUpperCase(Locale.ROOT);
    }
}
