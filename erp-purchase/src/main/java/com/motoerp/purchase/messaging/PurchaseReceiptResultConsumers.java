package com.motoerp.purchase.messaging;

import com.motoerp.common.event.EventMessageHandler;
import com.motoerp.purchase.api.PurchaseReceiptEvents;
import com.motoerp.purchase.service.ReceiptResultService;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.messaging.Message;

import java.util.function.Consumer;

@Configuration(proxyBeanMethods = false)
public class PurchaseReceiptResultConsumers {

    @Bean
    public Consumer<Message<String>> purchaseCompletedResultConsumer(EventMessageHandler handler,
                                                                     ReceiptResultService results) {
        return message -> handler.handle(message, "erp-purchase-receipt-completed-purchase",
                "PurchaseReceiptCompletedV1",
                payload -> results.complete(handler.payload(payload, PurchaseReceiptEvents.Completed.class)));
    }

    @Bean
    public Consumer<Message<String>> purchaseFailedResultConsumer(EventMessageHandler handler,
                                                                  ReceiptResultService results) {
        return message -> handler.handle(message, "erp-purchase-receipt-failed-purchase",
                "PurchaseReceiptFailedV1",
                payload -> results.fail(handler.payload(payload, PurchaseReceiptEvents.Failed.class)));
    }
}
