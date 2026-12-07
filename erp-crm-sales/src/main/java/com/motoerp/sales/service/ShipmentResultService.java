package com.motoerp.sales.service;

import com.motoerp.common.api.BusinessException;
import com.motoerp.common.event.EventContractException;
import com.motoerp.sales.api.ShipmentDtos.ShipmentResult;
import com.motoerp.sales.domain.SalesOrder;
import com.motoerp.sales.domain.ShipmentInstruction;
import com.motoerp.sales.mapper.SalesOrderMapper;
import com.motoerp.sales.mapper.ShipmentInstructionMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.util.Objects;

@Service
public class ShipmentResultService {

    private static final Logger log = LoggerFactory.getLogger(ShipmentResultService.class);

    private final ShipmentInstructionMapper shipments;
    private final SalesOrderMapper orders;

    public ShipmentResultService(ShipmentInstructionMapper shipments, SalesOrderMapper orders) {
        this.shipments = shipments;
        this.orders = orders;
    }

    public void apply(ShipmentResult result, boolean succeeded) {
        if (result.shipmentId() == null || result.salesOrderId() == null) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: shipment result identity");
        }
        ShipmentInstruction shipment = shipments.selectForUpdate(result.shipmentId());
        if (shipment == null || !result.salesOrderId().equals(shipment.getSalesOrderId())) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: shipment ownership");
        }
        SalesOrder order = orders.selectForUpdate(result.salesOrderId());
        if (order == null) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: sales order");
        }
        if (!Objects.equals(order.getCurrentShipmentId(), shipment.getId())) {
            log.info("SALES_STALE_SHIPMENT_RESULT shipmentId={} orderId={} currentShipmentId={}",
                    shipment.getId(), order.getId(), order.getCurrentShipmentId());
            return;
        }
        if (!"PROCESSING".equals(shipment.getStatus()) || !"SHIPPING".equals(order.getStatus())) {
            throw BusinessException.conflict("SALES_SHIPMENT_STATE_CONFLICT", "发货指令或订单状态已变化");
        }
        String error = succeeded ? null : safeError(result);
        if (shipments.finish(shipment.getId(), shipment.getVersion(), succeeded ? "SUCCEEDED" : "FAILED", error) != 1
                || orders.finishShipping(order.getId(), order.getVersion(), shipment.getId(),
                        succeeded ? "SHIPPED" : "CONFIRMED", error) != 1) {
            throw BusinessException.conflict("SALES_SHIPMENT_STATE_CONFLICT", "发货结果与其他请求冲突");
        }
        log.info("shipment result applied shipmentId={} orderId={} succeeded={}", shipment.getId(), order.getId(), succeeded);
    }

    private String safeError(ShipmentResult result) {
        String code = result.errorCode() == null || result.errorCode().isBlank()
                ? "SALES_SHIPMENT_FAILED" : result.errorCode();
        String message = result.errorMessage() == null || result.errorMessage().isBlank()
                ? "库存服务未能完成发货" : result.errorMessage();
        String value = code + ": " + message.replace('\r', ' ').replace('\n', ' ');
        return value.length() > 1000 ? value.substring(0, 1000) : value;
    }
}
