package com.motoerp.sales.messaging;

import com.motoerp.common.event.EventMessageHandler;
import com.motoerp.sales.api.ShipmentDtos.ShipmentResult;
import com.motoerp.sales.service.ShipmentResultService;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.messaging.Message;

import java.util.function.Consumer;

@Configuration(proxyBeanMethods = false)
public class ShipmentResultConsumer {

    @Bean
    public Consumer<Message<String>> salesCompletedResultConsumer(EventMessageHandler events,
                                                                  ShipmentResultService results) {
        return message -> events.handle(message, "erp-crm-sales-shipment-completed",
                "SalesShipmentCompletedV1", payload -> results.apply(
                        events.payload(payload, ShipmentResult.class), true));
    }

    @Bean
    public Consumer<Message<String>> salesFailedResultConsumer(EventMessageHandler events,
                                                               ShipmentResultService results) {
        return message -> events.handle(message, "erp-crm-sales-shipment-failed",
                "SalesShipmentFailedV1", payload -> results.apply(
                        events.payload(payload, ShipmentResult.class), false));
    }
}
