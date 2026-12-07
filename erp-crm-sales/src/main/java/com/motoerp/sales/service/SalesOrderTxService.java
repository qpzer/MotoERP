package com.motoerp.sales.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.sales.api.SalesOrderDtos.SalesOrderResponse;
import com.motoerp.sales.client.InventoryClientDtos.ReleaseRequest;
import com.motoerp.sales.client.InventoryClientDtos.ReservationLine;
import com.motoerp.sales.client.InventoryClientDtos.ReservationRequest;
import com.motoerp.sales.client.InventoryClientDtos.ReservationResponse;
import com.motoerp.sales.client.InventoryService;
import com.motoerp.sales.domain.CrmCustomer;
import com.motoerp.sales.domain.SalesOrder;
import com.motoerp.sales.domain.SalesOrderLine;
import com.motoerp.sales.mapper.CrmCustomerMapper;
import com.motoerp.sales.mapper.SalesOrderMapper;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

@Service
public class SalesOrderTxService {

    private final SalesOrderMapper orders;
    private final CrmCustomerMapper customers;
    private final SalesOrderService salesOrders;
    private final InventoryService inventory;
    private final DemoFaultService faults;

    public SalesOrderTxService(SalesOrderMapper orders, CrmCustomerMapper customers,
                               SalesOrderService salesOrders, InventoryService inventory,
                               DemoFaultService faults) {
        this.orders = orders;
        this.customers = customers;
        this.salesOrders = salesOrders;
        this.inventory = inventory;
        this.faults = faults;
    }

    @Transactional(rollbackFor = Exception.class)
    public SalesOrderResponse confirm(long id, Integer version) {
        SalesOrder order = entityForUpdate(id);
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CONFIRMABLE", "只有草稿订单可以确认");
        }
        requireVersion(order.getVersion(), version);
        List<SalesOrderLine> orderLines = salesOrders.lines(id);
        if (orderLines.isEmpty()) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CONFIRMABLE", "订单至少需要一行");
        }
        CrmCustomer customer = customers.selectById(order.getCustomerId());
        if (customer == null || !"ACTIVE".equals(customer.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_CUSTOMER_DISABLED", "客户不存在或已停用");
        }
        inventory.requireWarehouse(order.getWarehouseId());
        for (SalesOrderLine line : orderLines) {
            inventory.requireItem(line.getItemId());
        }
        if (orders.transitionStatus(id, "DRAFT", "CONFIRMED", version) != 1) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CONFIRMABLE", "订单已被其他请求修改，请刷新后重试");
        }
        ReservationResponse reserved = inventory.reserve(new ReservationRequest(
                "SO-CONFIRM:" + id, "SALES_ORDER", id, order.getWarehouseId(),
                orderLines.stream().map(line -> new ReservationLine(line.getId(), line.getLineNo(),
                        line.getItemId(), line.getQuantity())).toList()));
        if (!"RESERVED".equals(reserved.status())) {
            throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE,
                    "DEPENDENCY_UNAVAILABLE", "库存预占未返回有效状态");
        }
        faults.failAfterReservation(id);
        return salesOrders.get(id);
    }

    @Transactional(rollbackFor = Exception.class)
    public SalesOrderResponse cancelConfirmed(long id, Integer version) {
        SalesOrder order = entityForUpdate(id);
        if (!"CONFIRMED".equals(order.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CANCELLABLE", "当前订单状态不能取消");
        }
        requireVersion(order.getVersion(), version);
        if (orders.transitionStatus(id, "CONFIRMED", "CANCELLED", version) != 1) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CANCELLABLE", "订单已被其他请求修改，请刷新后重试");
        }
        ReservationResponse released = inventory.release(new ReleaseRequest(
                "SO-CANCEL:" + id, "SALES_ORDER", id));
        if (!"RELEASED".equals(released.status())) {
            throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE,
                    "DEPENDENCY_UNAVAILABLE", "库存释放未返回有效状态");
        }
        return salesOrders.get(id);
    }

    @Transactional(rollbackFor = Exception.class)
    public SalesOrderResponse cancelDraft(long id, Integer version) {
        SalesOrder order = entityForUpdate(id);
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CANCELLABLE", "当前订单状态不能取消");
        }
        requireVersion(order.getVersion(), version);
        if (orders.transitionStatus(id, "DRAFT", "CANCELLED", version) != 1) {
            throw BusinessException.conflict("SALES_ORDER_NOT_CANCELLABLE", "订单已被其他请求修改，请刷新后重试");
        }
        return salesOrders.get(id);
    }

    private SalesOrder entityForUpdate(long id) {
        SalesOrder order = orders.selectForUpdate(id);
        if (order == null) {
            throw BusinessException.notFound("销售订单不存在");
        }
        return order;
    }

    private void requireVersion(Integer current, Integer requested) {
        if (requested != null && !requested.equals(current)) {
            throw BusinessException.conflict("COMMON_STATE_CONFLICT", "订单已被其他请求修改，请刷新后重试");
        }
    }
}
