package com.motoerp.sales.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.sales.api.OpportunityDtos.ConvertRequest;
import com.motoerp.sales.api.SalesOrderDtos.OrderLineRequest;
import com.motoerp.sales.api.SalesOrderDtos.OrderLineResponse;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderRequest;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import com.motoerp.sales.client.InventoryClientDtos.ItemView;
import com.motoerp.sales.client.InventoryService;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.domain.CrmOpportunity;
import com.motoerp.sales.domain.SalesOrder;
import com.motoerp.sales.domain.SalesOrderLine;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import com.motoerp.sales.mapper.SalesOrderLineMapper;
import com.motoerp.sales.mapper.SalesOrderMapper;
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
import java.util.Set;
import java.util.UUID;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
public class SalesOrderService {

    private static final DateTimeFormatter ORDER_TIME =
            DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);

    private final SalesOrderMapper orders;
    private final SalesOrderLineMapper lines;
    private final CrmCustomerMapper customers;
    private final InventoryService inventory;

    public SalesOrderService(SalesOrderMapper orders, SalesOrderLineMapper lines,
                             CrmCustomerMapper customers, InventoryService inventory) {
        this.orders = orders;
        this.lines = lines;
        this.customers = customers;
        this.inventory = inventory;
    }

    public PageResult<SalesOrderResponse> list(int page, int size, String keyword, String orderNo,
                                               Long customerId, String status, String sort) {
        LambdaQueryWrapper<SalesOrder> query = Wrappers.<SalesOrder>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            query.like(SalesOrder::getOrderNo, "%" + keyword.trim() + "%");
        }
        if (orderNo != null && !orderNo.isBlank()) {
            query.like(SalesOrder::getOrderNo, "%" + orderNo.trim() + "%");
        }
        if (customerId != null) {
            query.eq(SalesOrder::getCustomerId, customerId);
        }
        if (status != null && !status.isBlank()) {
            query.eq(SalesOrder::getStatus, status);
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("orderno,")) {
            query.orderBy(true, ascending, SalesOrder::getOrderNo);
        } else if (sortKey.startsWith("totalamount,")) {
            query.orderBy(true, ascending, SalesOrder::getTotalAmount);
        } else if (sortKey.startsWith("status,")) {
            query.orderBy(true, ascending, SalesOrder::getStatus);
        } else if (sortKey.startsWith("updatedat,")) {
            query.orderBy(true, ascending, SalesOrder::getUpdatedAt);
        } else {
            query.orderBy(true, ascending, SalesOrder::getCreatedAt);
        }
        query.orderByDesc(SalesOrder::getId);
        Page<SalesOrder> result = orders.selectPage(new Page<>(page, size), query);
        List<SalesOrder> records = result.getRecords();
        Map<Long, CrmCustomer> customerMap = customerMap(records.stream()
                .map(SalesOrder::getCustomerId).toList());
        Map<Long, List<SalesOrderLine>> linesByOrder = lineMap(records.stream()
                .map(SalesOrder::getId).toList());
        List<SalesOrderResponse> content = records.stream()
                .map(order -> response(order, customerMap.get(order.getCustomerId()),
                        linesByOrder.getOrDefault(order.getId(), List.of())))
                .toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public SalesOrderResponse get(long id) {
        SalesOrder order = entity(id);
        return response(order, customers.selectById(order.getCustomerId()), lines(id));
    }

    public List<SalesOrderLine> lines(long orderId) {
        return lines.selectList(Wrappers.<SalesOrderLine>lambdaQuery()
                .eq(SalesOrderLine::getOrderId, orderId).orderByAsc(SalesOrderLine::getLineNo));
    }

    public boolean existsByOpportunityId(long opportunityId) {
        return orders.selectCount(Wrappers.<SalesOrder>lambdaQuery()
                .eq(SalesOrder::getOpportunityId, opportunityId)) > 0;
    }

    @Transactional
    public SalesOrderResponse create(SalesOrderRequest request, long userId) {
        if (request.opportunityId() != null) {
            throw BusinessException.badRequest("普通创建不能指定商机，请使用商机转单");
        }
        return createOrder(request.customerId(), request.warehouseId(), null, request.lines(), userId);
    }

    @Transactional
    public SalesOrderResponse createConverted(CrmOpportunity opportunity, ConvertRequest request, long userId) {
        return createOrder(opportunity.getCustomerId(), request.warehouseId(), opportunity.getId(),
                request.lines(), userId);
    }

    @Transactional
    public SalesOrderResponse update(long id, SalesOrderRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        SalesOrder order = entity(id);
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_NOT_DRAFT", "只有草稿订单可以修改");
        }
        if (request.opportunityId() != null && !request.opportunityId().equals(order.getOpportunityId())) {
            throw BusinessException.badRequest("商机来源只能通过商机转单设置");
        }
        if (order.getOpportunityId() != null && !request.customerId().equals(order.getCustomerId())) {
            throw BusinessException.badRequest("商机转单订单不能修改客户");
        }
        requireActiveCustomer(request.customerId());
        inventory.requireWarehouse(request.warehouseId());
        List<PreparedLine> prepared = prepareLines(request.lines());
        order.setCustomerId(request.customerId());
        order.setWarehouseId(request.warehouseId());
        order.setTotalAmount(total(prepared));
        order.setVersion(request.version());
        order.setCreatedAt(null);
        order.setUpdatedAt(null);
        if (orders.updateById(order) != 1) {
            throw BusinessException.conflict("订单已被其他请求修改，请刷新后重试");
        }
        lines.delete(Wrappers.<SalesOrderLine>lambdaQuery().eq(SalesOrderLine::getOrderId, id));
        insertLines(id, prepared);
        return get(id);
    }

    private SalesOrderResponse createOrder(long customerId, long warehouseId, Long opportunityId,
                                           List<OrderLineRequest> requestedLines, long userId) {
        requireActiveCustomer(customerId);
        inventory.requireWarehouse(warehouseId);
        List<PreparedLine> prepared = prepareLines(requestedLines);
        SalesOrder order = new SalesOrder();
        order.setOrderNo(newOrderNo());
        order.setCustomerId(customerId);
        order.setOpportunityId(opportunityId);
        order.setWarehouseId(warehouseId);
        order.setStatus("DRAFT");
        order.setTotalAmount(total(prepared));
        order.setCurrency("CNY");
        order.setCreatedBy(userId);
        order.setVersion(0);
        orders.insert(order);
        insertLines(order.getId(), prepared);
        return get(order.getId());
    }

    private List<PreparedLine> prepareLines(List<OrderLineRequest> requested) {
        if (requested == null || requested.isEmpty()) {
            throw BusinessException.badRequest("订单至少需要一行");
        }
        Set<Long> itemIds = new HashSet<>();
        List<PreparedLine> prepared = new ArrayList<>();
        for (OrderLineRequest value : requested) {
            if (value == null || value.itemId() == null) {
                throw BusinessException.badRequest("订单行产品不能为空");
            }
            if (!itemIds.add(value.itemId())) {
                throw BusinessException.badRequest("同一产品不能重复出现在订单中");
            }
            if (value.quantity() == null || value.quantity().signum() <= 0
                    || fractionDigits(value.quantity()) > 3) {
                throw BusinessException.badRequest("订单数量必须大于 0 且最多 3 位小数");
            }
            if (value.unitPrice() == null || value.unitPrice().signum() < 0
                    || fractionDigits(value.unitPrice()) > 2) {
                throw BusinessException.badRequest("订单单价不能为负且最多 2 位小数");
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

    private BigDecimal total(List<PreparedLine> lines) {
        return lines.stream().map(PreparedLine::lineAmount)
                .reduce(BigDecimal.ZERO, BigDecimal::add)
                .setScale(2, RoundingMode.HALF_UP);
    }

    private void insertLines(long orderId, List<PreparedLine> prepared) {
        int lineNo = 1;
        for (PreparedLine value : prepared) {
            SalesOrderLine line = new SalesOrderLine();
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

    private CrmCustomer requireActiveCustomer(long customerId) {
        CrmCustomer customer = customers.selectById(customerId);
        if (customer == null || !"ACTIVE".equals(customer.getStatus())) {
            throw BusinessException.badRequest("客户不存在或已停用");
        }
        return customer;
    }

    private SalesOrder entity(long id) {
        SalesOrder order = orders.selectById(id);
        if (order == null) {
            throw BusinessException.notFound("销售订单不存在");
        }
        return order;
    }

    private String newOrderNo() {
        return "SO-" + ORDER_TIME.format(Instant.now()) + "-"
                + UUID.randomUUID().toString().substring(0, 8).toUpperCase(Locale.ROOT);
    }

    private Map<Long, CrmCustomer> customerMap(Collection<Long> ids) {
        List<Long> distinct = ids.stream().filter(java.util.Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return customers.selectByIds(distinct).stream()
                .collect(Collectors.toMap(CrmCustomer::getId, Function.identity()));
    }

    private Map<Long, List<SalesOrderLine>> lineMap(Collection<Long> orderIds) {
        List<Long> distinct = orderIds.stream().filter(java.util.Objects::nonNull).distinct().toList();
        if (distinct.isEmpty()) {
            return Map.of();
        }
        return lines.selectList(Wrappers.<SalesOrderLine>lambdaQuery()
                        .in(SalesOrderLine::getOrderId, distinct).orderByAsc(SalesOrderLine::getLineNo))
                .stream().collect(Collectors.groupingBy(SalesOrderLine::getOrderId));
    }

    private SalesOrderResponse response(SalesOrder order, CrmCustomer customer,
                                        List<SalesOrderLine> orderLines) {
        return new SalesOrderResponse(order.getId(), order.getOrderNo(), order.getCustomerId(),
                customer == null ? null : customer.getCode(), customer == null ? null : customer.getName(),
                order.getOpportunityId(), order.getWarehouseId(), order.getStatus(), order.getLastError(),
                order.getTotalAmount(), order.getCurrency(), order.getCreatedBy(), order.getVersion(),
                order.getCreatedAt(), order.getUpdatedAt(),
                orderLines.stream().map(line -> new OrderLineResponse(line.getId(), line.getLineNo(),
                        line.getItemId(), line.getItemCode(), line.getItemName(), line.getUnit(),
                        line.getQuantity(), line.getUnitPrice(), line.getLineAmount())).toList());
    }

    private record PreparedLine(ItemView item, BigDecimal quantity, BigDecimal unitPrice,
                                BigDecimal lineAmount) {
    }
}
