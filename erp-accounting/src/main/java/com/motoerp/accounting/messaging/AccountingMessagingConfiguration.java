package com.motoerp.accounting.messaging;

import com.motoerp.accounting.api.AccountingEventDtos.PurchaseReceiptCompletedPayload;
import com.motoerp.accounting.api.AccountingEventDtos.SalesShipmentCompletedPayload;
import com.motoerp.accounting.service.AccountingEventService;
import com.motoerp.common.event.EventContractException;
import com.motoerp.common.event.EventMessageHandler;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.messaging.Message;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import java.nio.charset.StandardCharsets;
import java.util.function.Consumer;

@Configuration(proxyBeanMethods = false)
public class AccountingMessagingConfiguration {

    public static final String SALES_COMPLETED_CONSUMER = "erp-accounting-sales-shipment-completed";
    public static final String PURCHASE_COMPLETED_CONSUMER = "erp-accounting-purchase-receipt-completed";
    public static final String SALES_COMPLETED_EVENT = "SalesShipmentCompletedV1";
    public static final String PURCHASE_COMPLETED_EVENT = "PurchaseReceiptCompletedV1";

    @Bean
    public Consumer<Message<String>> salesCompletedAccountingConsumer(EventMessageHandler handler,
                                                                      AccountingEventService events,
                                                                      JsonMapper jsonMapper) {
        return message -> handler.handle(message, SALES_COMPLETED_CONSUMER, SALES_COMPLETED_EVENT,
                payload -> events.recordSalesShipment(eventId(jsonMapper, message),
                        handler.payload(payload, SalesShipmentCompletedPayload.class)));
    }

    @Bean
    public Consumer<Message<String>> purchaseCompletedAccountingConsumer(EventMessageHandler handler,
                                                                        AccountingEventService events,
                                                                        JsonMapper jsonMapper) {
        return message -> handler.handle(message, PURCHASE_COMPLETED_CONSUMER, PURCHASE_COMPLETED_EVENT,
                payload -> events.recordPurchaseReceipt(eventId(jsonMapper, message),
                        handler.payload(payload, PurchaseReceiptCompletedPayload.class)));
    }

    private String eventId(JsonMapper jsonMapper, Message<String> message) {
        try {
            JsonNode envelope = jsonMapper.readTree(rawPayload(message));
            JsonNode eventId = envelope.path("eventId");
            if (!eventId.isString() || eventId.stringValue().isBlank()) {
                throw new EventContractException("EVENT_CONTRACT_INVALID: eventId");
            }
            return eventId.stringValue();
        } catch (EventContractException ex) {
            throw ex;
        } catch (RuntimeException ex) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: eventId", ex);
        }
    }

    private String rawPayload(Message<String> message) {
        Object payload = message.getPayload();
        if (payload instanceof String text) {
            return text;
        }
        if (payload instanceof byte[] bytes) {
            return new String(bytes, StandardCharsets.UTF_8);
        }
        throw new EventContractException("EVENT_CONTRACT_INVALID: payload must be JSON text");
    }
}
