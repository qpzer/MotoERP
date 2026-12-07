package com.motoerp.sales.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.event.OutboxService;
import com.motoerp.sales.api.ShipmentDtos.ShipmentLine;
import com.motoerp.sales.api.ShipmentDtos.ShipmentPayload;
import com.motoerp.sales.api.ShipmentDtos.ShipmentResponse;
import com.motoerp.sales.client.InventoryService;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.domain.SalesOrder;
import com.motoerp.sales.domain.SalesOrderLine;
import com.motoerp.sales.domain.ShipmentInstruction;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import com.motoerp.sales.mapper.SalesOrderMapper;
import com.motoerp.sales.mapper.ShipmentInstructionMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.Locale;
import java.util.UUID;

@Service
public class ShipmentService {

    public static final String REQUESTED = "SalesShipmentRequestedV1";
    public static final String TOPIC = "erp-sales-shipment-requested";
    private static final DateTimeFormatter NUMBER_TIME =
            DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);

    private final ShipmentInstructionMapper shipments;
    private final SalesOrderMapper orders;
    private final CrmCustomerMapper customers;
    private final SalesOrderService salesOrders;
    private final InventoryService inventory;
    private final OutboxService outbox;

    public ShipmentService(ShipmentInstructionMapper shipments, SalesOrderMapper orders,
                           CrmCustomerMapper customers, SalesOrderService salesOrders,
                           InventoryService inventory, OutboxService outbox) {
        this.shipments = shipments;
        this.orders = orders;
        this.customers = customers;
        this.salesOrders = salesOrders;
        this.inventory = inventory;
        this.outbox = outbox;
    }

    @Transactional(rollbackFor = Exception.class)
    public ShipmentResponse create(long orderId, Integer version) {
        SalesOrder order = orders.selectForUpdate(orderId);
        if (order == null) {
            throw BusinessException.notFound("销售订单不存在");
        }
        if (!"CONFIRMED".equals(order.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_NOT_SHIPPABLE", "只有已确认订单可以创建发货指令");
        }
        if (version != null && !version.equals(order.getVersion())) {
            throw BusinessException.conflict("COMMON_STATE_CONFLICT", "订单已被其他请求修改，请刷新后重试");
        }
        CrmCustomer customer = customers.selectById(order.getCustomerId());
        if (customer == null || !"ACTIVE".equals(customer.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_CUSTOMER_DISABLED", "客户不存在或已停用");
        }
        inventory.requireWarehouse(order.getWarehouseId());
        List<SalesOrderLine> orderLines = salesOrders.lines(orderId);
        if (orderLines.isEmpty()) {
            throw BusinessException.conflict("SALES_ORDER_NOT_SHIPPABLE", "订单没有可发货明细");
        }

        ShipmentInstruction shipment = new ShipmentInstruction();
        shipment.setShipmentNo(number());
        shipment.setSalesOrderId(orderId);
        shipment.setWarehouseId(order.getWarehouseId());
        shipment.setRequestId(UUID.randomUUID().toString());
        shipment.setStatus("PROCESSING");
        shipment.setVersion(0);
        shipments.insert(shipment);
        if (orders.startShipping(orderId, order.getVersion(), shipment.getId()) != 1) {
            throw BusinessException.conflict("SALES_SHIPMENT_IN_PROGRESS", "订单已有处理中发货或状态已变化");
        }
        List<ShipmentLine> lines = orderLines.stream().map(line -> new ShipmentLine(line.getId(), line.getLineNo(),
                line.getItemId(), line.getItemCode(), line.getItemName(), line.getUnit(), line.getQuantity(),
                line.getUnitPrice(), line.getLineAmount())).toList();
        ShipmentPayload payload = new ShipmentPayload(shipment.getId(), shipment.getShipmentNo(), orderId,
                order.getOrderNo(), customer.getId(), customer.getCode(), customer.getName(), order.getWarehouseId(),
                order.getTotalAmount(), lines);
        outbox.append("SHIPMENT", shipment.getId(), REQUESTED, TOPIC, shipment.getShipmentNo(), payload);
        return response(shipment, order.getOrderNo());
    }

    public PageResult<ShipmentResponse> list(long orderId, int page, int size, String sort) {
        SalesOrder order = orders.selectById(orderId);
        if (order == null) {
            throw BusinessException.notFound("销售订单不存在");
        }
        var query = Wrappers.<ShipmentInstruction>lambdaQuery()
                .eq(ShipmentInstruction::getSalesOrderId, orderId);
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("shipmentno,")) {
            query.orderBy(true, ascending, ShipmentInstruction::getShipmentNo);
        } else if (sortKey.startsWith("status,")) {
            query.orderBy(true, ascending, ShipmentInstruction::getStatus);
        } else if (sortKey.startsWith("updatedat,")) {
            query.orderBy(true, ascending, ShipmentInstruction::getUpdatedAt);
        } else {
            query.orderBy(true, ascending, ShipmentInstruction::getCreatedAt);
        }
        query.orderByDesc(ShipmentInstruction::getId);
        Page<ShipmentInstruction> result = shipments.selectPage(new Page<>(page, size), query);
        List<ShipmentResponse> content = result.getRecords().stream()
                .map(value -> response(value, order.getOrderNo()))
                .toList();
        return PageResult.of(content, page, size, result.getTotal());
    }

    public ShipmentResponse get(long shipmentId) {
        ShipmentInstruction shipment = shipments.selectById(shipmentId);
        if (shipment == null) {
            throw BusinessException.notFound("发货指令不存在");
        }
        SalesOrder order = orders.selectById(shipment.getSalesOrderId());
        if (order == null) {
            throw BusinessException.conflict("COMMON_DATA_CONFLICT", "发货指令缺少所属订单");
        }
        return response(shipment, order.getOrderNo());
    }

    private ShipmentResponse response(ShipmentInstruction value, String orderNo) {
        return new ShipmentResponse(value.getId(), value.getShipmentNo(), value.getSalesOrderId(), orderNo,
                value.getWarehouseId(), value.getRequestId(), outbox.eventId("SHIPMENT", value.getId(), REQUESTED),
                value.getStatus(), value.getFailureReason(), value.getVersion(), value.getCreatedAt(), value.getUpdatedAt());
    }

    private String number() {
        return "SH-" + NUMBER_TIME.format(Instant.now()) + "-"
                + UUID.randomUUID().toString().substring(0, 8).toUpperCase(Locale.ROOT);
    }
}
