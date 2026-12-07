package com.motoerp.inventory.messaging;

import com.motoerp.common.api.BusinessException;
import com.motoerp.common.event.EventMessageHandler;
import com.motoerp.common.event.OutboxService;
import com.motoerp.inventory.api.InventoryEventDtos.PurchaseReceiptCommand;
import com.motoerp.inventory.api.InventoryEventDtos.SalesShipmentCommand;
import com.motoerp.inventory.service.InventoryMovementService;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.messaging.Message;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

import java.time.Instant;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.Consumer;

@Configuration(proxyBeanMethods = false)
public class InventoryCommandConsumer {

    private final EventMessageHandler events;
    private final InventoryMovementService movements;
    private final OutboxService outbox;
    private final JsonMapper jsonMapper;
    private final TransactionTemplate businessTransactions;

    public InventoryCommandConsumer(EventMessageHandler events, InventoryMovementService movements,
                                    OutboxService outbox, JsonMapper jsonMapper, PlatformTransactionManager manager) {
        this.events = events;
        this.movements = movements;
        this.outbox = outbox;
        this.jsonMapper = jsonMapper;
        this.businessTransactions = new TransactionTemplate(manager);
        this.businessTransactions.setPropagationBehavior(TransactionTemplate.PROPAGATION_NESTED);
    }

    @Bean
    public Consumer<Message<String>> salesShipmentRequestedInventoryConsumer() {
        return message -> events.handle(message, "erp-inventory-sales-shipment",
                "SalesShipmentRequestedV1", this::ship);
    }

    @Bean
    public Consumer<Message<String>> purchaseReceiptRequestedInventoryConsumer() {
        return message -> events.handle(message, "erp-inventory-purchase-receipt",
                "PurchaseReceiptRequestedV1", this::receive);
    }

    private void ship(JsonNode payload) {
        SalesShipmentCommand command = events.payload(payload, SalesShipmentCommand.class);
        try {
            businessTransactions.executeWithoutResult(status -> movements.ship(command, events.currentEventId()));
        } catch (BusinessException ex) {
            Map<String, Object> failure = failure(ex);
            failure.put("shipmentId", command.shipmentId());
            failure.put("salesOrderId", command.salesOrderId());
            outbox.append("SHIPMENT", command.shipmentId(), "SalesShipmentFailedV1",
                    "erp-sales-shipment-failed", command.shipmentNo(), failure);
            return;
        }
        ObjectNode completed = jsonMapper.valueToTree(command);
        completed.put("completedAt", Instant.now().toString());
        outbox.append("SHIPMENT", command.shipmentId(), "SalesShipmentCompletedV1",
                "erp-sales-shipment-completed", command.shipmentNo(), completed);
    }

    private void receive(JsonNode payload) {
        PurchaseReceiptCommand command = events.payload(payload, PurchaseReceiptCommand.class);
        try {
            businessTransactions.executeWithoutResult(status -> movements.receive(command, events.currentEventId()));
        } catch (BusinessException ex) {
            Map<String, Object> failure = failure(ex);
            failure.put("receiptId", command.receiptId());
            failure.put("purchaseOrderId", command.purchaseOrderId());
            outbox.append("RECEIPT", command.receiptId(), "PurchaseReceiptFailedV1",
                    "erp-purchase-receipt-failed", command.receiptNo(), failure);
            return;
        }
        ObjectNode completed = jsonMapper.valueToTree(command);
        completed.put("completedAt", Instant.now().toString());
        outbox.append("RECEIPT", command.receiptId(), "PurchaseReceiptCompletedV1",
                "erp-purchase-receipt-completed", command.receiptNo(), completed);
    }

    private Map<String, Object> failure(BusinessException ex) {
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("errorCode", ex.getCode());
        result.put("errorMessage", ex.getMessage());
        result.put("failedAt", Instant.now().toString());
        return result;
    }
}
