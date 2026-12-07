package com.motoerp.purchase.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderLineRequest;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderLineResponse;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderRequest;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderResponse;
import com.motoerp.purchase.client.InventoryClientDtos.ItemView;
import com.motoerp.purchase.client.InventoryService;
import com.motoerp.purchase.domain.PurSupplier;
import com.motoerp.purchase.domain.PurchaseOrder;
import com.motoerp.purchase.domain.PurchaseOrderLine;
import com.motoerp.purchase.mapper.PurSupplierMapper;
import com.motoerp.purchase.mapper.PurchaseOrderLineMapper;
import com.motoerp.purchase.mapper.PurchaseOrderMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class PurchaseOrderService {

    private static final DateTimeFormatter ORDER_TIME =
            DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);

    private final PurchaseOrderMapper orders;
    private final PurchaseOrderLineMapper lines;
    private final PurSupplierMapper suppliers;
    private final InventoryService inventory;

    public PurchaseOrderService(PurchaseOrderMapper orders, PurchaseOrderLineMapper lines,
                                PurSupplierMapper suppliers, InventoryService inventory) {
        this.orders = orders;
        this.lines = lines;
        this.suppliers = suppliers;
        this.inventory = inventory;
    }

    public PageResult<PurchaseOrderResponse> list(int page, int size, String keyword, String orderNo,
                                                  Long supplierId, String status, String sort) {
        LambdaQueryWrapper<PurchaseOrder> query = Wrappers.<PurchaseOrder>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            query.like(PurchaseOrder::getOrderNo, "%" + keyword.trim() + "%");
        }
        if (orderNo != null && !orderNo.isBlank()) {
            query.like(PurchaseOrder::getOrderNo, "%" + orderNo.trim() + "%");
        }
        if (supplierId != null) {
            query.eq(PurchaseOrder::getSupplierId, supplierId);
        }
        if (status != null && !status.isBlank()) {
            query.eq(PurchaseOrder::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("orderno,")) {
            query.orderBy(true, ascending, PurchaseOrder::getOrderNo);
        } else if (sortKey.startsWith("totalamount,")) {
            query.orderBy(true, ascending, PurchaseOrder::getTotalAmount);
        } else if (sortKey.startsWith("status,")) {
            query.orderBy(true, ascending, PurchaseOrder::getStatus);
        } else if (sortKey.startsWith("updatedat,")) {
            query.orderBy(true, ascending, PurchaseOrder::getUpdatedAt);
        } else {
            query.orderBy(true, ascending, PurchaseOrder::getCreatedAt);
        }
        query.orderByDesc(PurchaseOrder::getId);
        Page<PurchaseOrder> result = orders.selectPage(new Page<>(page, size), query);
        List<PurchaseOrder> records = result.getRecords();
        Map<Long, PurSupplier> supplierMap = supplierMap(records.stream()
                .map(PurchaseOrder::getSupplierId).toList());
        Map<Long, List<PurchaseOrderLine>> linesByOrder = lineMap(records.stream()
                .map(PurchaseOrder::getId).toList());
        List<PurchaseOrderResponse> content = records.stream()
                .map(order -> response(order, supplierMap.get(order.getSupplierId()),
                        linesByOrder.getOrDefault(order.getId(), List.of())))
                .toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public PurchaseOrderResponse get(long id) {
        PurchaseOrder order = entity(id);
        return response(order, suppliers.selectById(order.getSupplierId()), lines(id));
    }

    public List<PurchaseOrderLine> lines(long orderId) {
        return lines.selectList(Wrappers.<PurchaseOrderLine>lambdaQuery()
                .eq(PurchaseOrderLine::getOrderId, orderId).orderByAsc(PurchaseOrderLine::getLineNo));
    }

    @Transactional
    public PurchaseOrderResponse create(PurchaseOrderRequest request, long userId) {
        PurSupplier supplier = requireActiveSupplier(request.supplierId());
        inventory.requireWarehouse(request.warehouseId());
        List<PreparedLine> prepared = prepareLines(request.lines());
        PurchaseOrder order = new PurchaseOrder();
        order.setOrderNo(newOrderNo());
        order.setSupplierId(supplier.getId());
        order.setWarehouseId(request.warehouseId());
        order.setStatus("DRAFT");
        order.setTotalAmount(total(prepared));
        order.setCurrency("CNY");
        order.setCreatedBy(userId);
        order.setVersion(0);
        orders.insert(order);
        insertLines(order.getId(), prepared);
        return get(order.getId());
    }

    @Transactional
    public PurchaseOrderResponse update(long id, PurchaseOrderRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        PurchaseOrder order = entity(id);
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("PURCHASE_ORDER_NOT_DRAFT", "只有草稿订单可以修改");
        }
        PurSupplier supplier = requireActiveSupplier(request.supplierId());
        inventory.requireWarehouse(request.warehouseId());
        List<PreparedLine> prepared = prepareLines(request.lines());
        order.setSupplierId(supplier.getId());
        order.setWarehouseId(request.warehouseId());
        order.setTotalAmount(total(prepared));
        order.setVersion(request.version());
        order.setCreatedAt(null);
        order.setUpdatedAt(null);
        if (orders.updateById(order) != 1) {
            throw BusinessException.conflict("订单已被其他请求修改，请刷新后重试");
        }
        lines.delete(Wrappers.<PurchaseOrderLine>lambdaQuery().eq(PurchaseOrderLine::getOrderId, id));
        insertLines(id, prepared);
        return get(id);
    }

    public PurSupplier requireActiveSupplier(long supplierId) {
        PurSupplier supplier = suppliers.selectById(supplierId);
        if (supplier == null || !"ACTIVE".equals(supplier.getStatus())) {
            throw BusinessException.badRequest("供应商不存在或已停用");
        }
        return supplier;
    }

    public PurSupplier requireActiveSupplierForTransition(long supplierId) {
        PurSupplier supplier = suppliers.selectById(supplierId);
        if (supplier == null || !"ACTIVE".equals(supplier.getStatus())) {
            throw BusinessException.conflict("PURCHASE_ORDER_SUPPLIER_DISABLED", "供应商不存在或已停用");
        }
        return supplier;
    }

    public PurchaseOrder entity(long id) {
        PurchaseOrder order = orders.selectById(id);
        if (order == null) {
            throw BusinessException.notFound("采购订单不存在");
        }
        return order;
    }

    private List<PreparedLine> prepareLines(List<PurchaseOrderLineRequest> requested) {
        if (requested == null || requested.isEmpty()) {
            throw BusinessException.badRequest("采购订单至少需要一行");
        }
        Set<Long> itemIds = new HashSet<>();
        List<PreparedLine> prepared = new ArrayList<>();
        for (PurchaseOrderLineRequest value : requested) {
            if (value == null || value.itemId() == null) {
                throw BusinessException.badRequest("采购订单行产品不能为空");
            }
            if (!itemIds.add(value.itemId())) {
                throw BusinessException.badRequest("同一产品不能重复出现在采购订单中");
            }
            if (value.quantity() == null || value.quantity().signum() <= 0
                    || fractionDigits(value.quantity()) > 3) {
                throw BusinessException.badRequest("采购数量必须大于 0 且最多 3 位小数");
            }
            if (value.unitPrice() == null || value.unitPrice().signum() < 0
                    || fractionDigits(value.unitPrice()) > 2) {
                throw BusinessException.badRequest("采购单价不能为负且最多 2 位小数");
            }
            ItemView item = inventory.requireItem(value.itemId());
            BigDecimal amount = value.quantity().multiply(value.unitPrice())
                    .setScale(2, RoundingMode.HALF_UP);
            prepared.add(new PreparedLine(item, value.quantity(), value.unitPrice(), amount));
        }
        return prepared;
    }

    private int fractionDigits(BigDecimal value) {
        BigDecimal stripped = value.stripTrailingZeros();
        return Math.max(0, stripped.scale());
    }

    private BigDecimal total(List<PreparedLine> prepared) {
        return prepared.stream().map(PreparedLine::lineAmount)
                .reduce(BigDecimal.ZERO, BigDecimal::add)
                .setScale(2, RoundingMode.HALF_UP);
    }

    private void insertLines(long orderId, List<PreparedLine> prepared) {
        int lineNo = 1;
        for (PreparedLine value : prepared) {
            PurchaseOrderLine line = new PurchaseOrderLine();
            line.setOrderId(orderId);
            line.setLineNo(lineNo++);
            line.setItemId(value.item().id());
            line.setItemCode(value.item().code());
            line.setItemName(value.item().name());
            line.setUnit(value.item().unit());
            line.setQuantity(value.quantity());
            line.setUnitPrice(value.unitPrice());
            line.setLineAmount(value.lineAmount());
            lines.insert(line);
        }
    }

    private String newOrderNo() {
        return "PO-" + ORDER_TIME.format(Instant.now()) + "-"
                + UUID.randomUUID().toString().substring(0, 8).toUpperCase(Locale.ROOT);
    }

    private Map<Long, PurSupplier> supplierMap(Collection<Long> ids) {
        List<Long> distinct = ids.stream().filter(Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return suppliers.selectByIds(distinct).stream()
                .collect(Collectors.toMap(PurSupplier::getId, Function.identity()));
    }

    private Map<Long, List<PurchaseOrderLine>> lineMap(Collection<Long> orderIds) {
        List<Long> distinct = orderIds.stream().filter(Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return lines.selectList(Wrappers.<PurchaseOrderLine>lambdaQuery()
                        .in(PurchaseOrderLine::getOrderId, distinct)
                        .orderByAsc(PurchaseOrderLine::getLineNo))
                .stream().collect(Collectors.groupingBy(PurchaseOrderLine::getOrderId));
    }

    private PurchaseOrderResponse response(PurchaseOrder order, PurSupplier supplier,
                                           List<PurchaseOrderLine> orderLines) {
        return new PurchaseOrderResponse(order.getId(), order.getOrderNo(), order.getSupplierId(),
                supplier == null ? null : supplier.getCode(), supplier == null ? null : supplier.getName(),
                order.getWarehouseId(), order.getCurrentReceiptId(), order.getStatus(), order.getLastError(),
                order.getTotalAmount(), order.getCurrency(), order.getCreatedBy(), order.getVersion(),
                order.getCreatedAt(), order.getUpdatedAt(),
                orderLines.stream().map(line -> new PurchaseOrderLineResponse(line.getId(), line.getLineNo(),
                        line.getItemId(), line.getItemCode(), line.getItemName(), line.getUnit(),
                        line.getQuantity(), line.getUnitPrice(), line.getLineAmount())).toList());
    }

    private record PreparedLine(ItemView item, BigDecimal quantity, BigDecimal unitPrice,
                                BigDecimal lineAmount) {
    }
}
