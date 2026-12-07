package com.motoerp.inventory.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionMaterialResponse;
import com.motoerp.inventory.api.ProductionOrderDtos.ProductionOrderResponse;
import com.motoerp.inventory.domain.InvItem;
import com.motoerp.inventory.domain.InvWarehouse;
import com.motoerp.inventory.domain.MesProductionMaterial;
import com.motoerp.inventory.domain.MesProductionOrder;
import com.motoerp.inventory.mapper.InvItemMapper;
import com.motoerp.inventory.mapper.InvWarehouseMapper;
import com.motoerp.inventory.mapper.MesProductionMaterialMapper;
import com.motoerp.inventory.mapper.MesProductionOrderMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.Collection;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class ProductionOrderQueryService {

    private final MesProductionOrderMapper orders;
    private final MesProductionMaterialMapper materials;
    private final InvItemMapper items;
    private final InvWarehouseMapper warehouses;

    public ProductionOrderQueryService(MesProductionOrderMapper orders,
                                       MesProductionMaterialMapper materials,
                                       InvItemMapper items, InvWarehouseMapper warehouses) {
        this.orders = orders;
        this.materials = materials;
        this.items = items;
        this.warehouses = warehouses;
    }

    @Transactional(readOnly = true)
    public PageResult<ProductionOrderResponse> list(int page, int size, String keyword, String status,
                                                     Long productItemId, Long warehouseId, String sort) {
        LambdaQueryWrapper<MesProductionOrder> query = Wrappers.lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            List<Long> productIds = items.selectList(Wrappers.<InvItem>lambdaQuery()
                            .like(InvItem::getCode, value).or().like(InvItem::getName, value))
                    .stream().map(InvItem::getId).toList();
            query.and(wrapper -> {
                wrapper.like(MesProductionOrder::getOrderNo, value);
                if (!productIds.isEmpty()) {
                    wrapper.or().in(MesProductionOrder::getProductItemId, productIds);
                }
            });
        }
        if (status != null && !status.isBlank()) {
            query.eq(MesProductionOrder::getStatus, status);
        }
        if (productItemId != null) {
            query.eq(MesProductionOrder::getProductItemId, productItemId);
        }
        if (warehouseId != null) {
            query.eq(MesProductionOrder::getWarehouseId, warehouseId);
        }
        applySort(query, sort);
        query.orderByDesc(MesProductionOrder::getId);
        Page<MesProductionOrder> result = orders.selectPage(new Page<>(page, size), query);
        List<MesProductionOrder> records = result.getRecords();
        Map<Long, InvItem> productMap = itemMap(records.stream()
                .map(MesProductionOrder::getProductItemId).toList());
        Map<Long, InvWarehouse> warehouseMap = warehouseMap(records.stream()
                .map(MesProductionOrder::getWarehouseId).toList());
        List<Long> orderIds = records.stream().map(MesProductionOrder::getId).toList();
        Map<Long, List<MesProductionMaterial>> materialMap = orderIds.isEmpty() ? Map.of()
                : materials.selectList(Wrappers.<MesProductionMaterial>lambdaQuery()
                                .in(MesProductionMaterial::getProductionOrderId, orderIds)
                                .orderByAsc(MesProductionMaterial::getLineNo)).stream()
                        .collect(Collectors.groupingBy(MesProductionMaterial::getProductionOrderId));
        Map<Long, InvItem> componentMap = itemMap(materialMap.values().stream().flatMap(Collection::stream)
                .map(MesProductionMaterial::getComponentItemId).toList());
        List<ProductionOrderResponse> content = records.stream()
                .map(order -> response(order, productMap, warehouseMap,
                        materialMap.getOrDefault(order.getId(), List.of()), componentMap))
                .toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    @Transactional(readOnly = true)
    public ProductionOrderResponse get(long id) {
        MesProductionOrder order = orders.selectById(id);
        if (order == null) {
            throw BusinessException.notFound("生产订单不存在");
        }
        List<MesProductionMaterial> materialRows = materials(id);
        return response(order, itemMap(List.of(order.getProductItemId())),
                warehouseMap(List.of(order.getWarehouseId())), materialRows,
                itemMap(materialRows.stream().map(MesProductionMaterial::getComponentItemId).toList()));
    }

    public List<MesProductionMaterial> materials(long orderId) {
        return materials.selectList(Wrappers.<MesProductionMaterial>lambdaQuery()
                .eq(MesProductionMaterial::getProductionOrderId, orderId)
                .orderByAsc(MesProductionMaterial::getLineNo));
    }

    private void applySort(LambdaQueryWrapper<MesProductionOrder> query, String sort) {
        String key = (sort == null ? "createdAt,desc" : sort).toLowerCase(Locale.ROOT);
        boolean ascending = key.endsWith(",asc");
        if (key.startsWith("orderno,")) {
            query.orderBy(true, ascending, MesProductionOrder::getOrderNo);
        } else if (key.startsWith("plannedqty,")) {
            query.orderBy(true, ascending, MesProductionOrder::getPlannedQty);
        } else if (key.startsWith("status,")) {
            query.orderBy(true, ascending, MesProductionOrder::getStatus);
        } else if (key.startsWith("updatedat,")) {
            query.orderBy(true, ascending, MesProductionOrder::getUpdatedAt);
        } else {
            query.orderBy(true, ascending, MesProductionOrder::getCreatedAt);
        }
    }

    private ProductionOrderResponse response(MesProductionOrder order, Map<Long, InvItem> productMap,
                                              Map<Long, InvWarehouse> warehouseMap,
                                              List<MesProductionMaterial> materialRows,
                                              Map<Long, InvItem> componentMap) {
        InvItem product = productMap.get(order.getProductItemId());
        InvWarehouse warehouse = warehouseMap.get(order.getWarehouseId());
        List<ProductionMaterialResponse> materialResponses = materialRows.stream().map(material -> {
            InvItem component = componentMap.get(material.getComponentItemId());
            return new ProductionMaterialResponse(material.getId(), material.getLineNo(),
                    material.getComponentItemId(), component == null ? null : component.getCode(),
                    component == null ? null : component.getName(), component == null ? null : component.getUnit(),
                    material.getRequiredQty(), material.getIssuedQty());
        }).toList();
        return new ProductionOrderResponse(order.getId(), order.getOrderNo(), order.getProductItemId(),
                product == null ? null : product.getCode(), product == null ? null : product.getName(),
                product == null ? null : product.getUnit(), order.getWarehouseId(),
                warehouse == null ? null : warehouse.getCode(), warehouse == null ? null : warehouse.getName(),
                order.getPlannedQty(), order.getBomId(), order.getBomVersion(), order.getStatus(),
                order.getVersion(), order.getCreatedAt(), order.getUpdatedAt(), materialResponses);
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
