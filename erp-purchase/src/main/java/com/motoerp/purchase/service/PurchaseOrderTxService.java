package com.motoerp.purchase.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.purchase.api.PurchaseOrderDtos.PurchaseOrderResponse;
import com.motoerp.purchase.client.InventoryService;
import com.motoerp.purchase.domain.PurchaseOrder;
import com.motoerp.purchase.domain.PurchaseOrderLine;
import com.motoerp.purchase.mapper.PurchaseOrderMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

@Service
public class PurchaseOrderTxService {

    private final PurchaseOrderMapper orders;
    private final PurchaseOrderService purchases;
    private final InventoryService inventory;

    public PurchaseOrderTxService(PurchaseOrderMapper orders, PurchaseOrderService purchases,
                                  InventoryService inventory) {
        this.orders = orders;
        this.purchases = purchases;
        this.inventory = inventory;
    }

    @Transactional(rollbackFor = Exception.class)
    public PurchaseOrderResponse approve(long id, Integer version) {
        PurchaseOrder order = entityForUpdate(id);
        if (!"DRAFT".equals(order.getStatus())) {
            throw BusinessException.conflict("PURCHASE_ORDER_NOT_APPROVABLE", "只有草稿订单可以审批");
        }
        requireVersion(order.getVersion(), version);
        List<PurchaseOrderLine> orderLines = purchases.lines(id);
        if (orderLines.isEmpty()) {
            throw BusinessException.conflict("PURCHASE_ORDER_NOT_APPROVABLE", "采购订单至少需要一行");
        }
        purchases.requireActiveSupplierForTransition(order.getSupplierId());
        inventory.requireWarehouse(order.getWarehouseId());
        for (PurchaseOrderLine line : orderLines) {
            inventory.requireItem(line.getItemId());
        }
        if (orders.transitionStatus(id, "DRAFT", "APPROVED", version) != 1) {
            throw BusinessException.conflict("PURCHASE_ORDER_NOT_APPROVABLE", "订单已被其他请求修改，请刷新后重试");
        }
        return purchases.get(id);
    }

    @Transactional(rollbackFor = Exception.class)
    public PurchaseOrderResponse cancel(long id, Integer version) {
        PurchaseOrder order = entityForUpdate(id);
        String fromStatus = order.getStatus();
        if (!"DRAFT".equals(fromStatus) && !"APPROVED".equals(fromStatus)) {
            throw BusinessException.conflict("PURCHASE_ORDER_NOT_CANCELLABLE", "当前采购订单状态不能取消");
        }
        requireVersion(order.getVersion(), version);
        if (orders.transitionStatus(id, fromStatus, "CANCELLED", version) != 1) {
            throw BusinessException.conflict("PURCHASE_ORDER_NOT_CANCELLABLE", "订单已被其他请求修改，请刷新后重试");
        }
        return purchases.get(id);
    }

    private PurchaseOrder entityForUpdate(long id) {
        PurchaseOrder order = orders.selectForUpdate(id);
        if (order == null) {
            throw BusinessException.notFound("采购订单不存在");
        }
        return order;
    }

    private void requireVersion(Integer current, Integer requested) {
        if (requested != null && !requested.equals(current)) {
            throw BusinessException.conflict("COMMON_STATE_CONFLICT", "订单已被其他请求修改，请刷新后重试");
        }
    }
}
