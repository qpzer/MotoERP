package com.motoerp.purchase.client;

import feign.Retryer;
import org.springframework.context.annotation.Bean;

public class InventoryFeignConfiguration {

    @Bean
    public Retryer inventoryRetryer() {
        return Retryer.NEVER_RETRY;
    }

    @Bean
    public InventoryErrorDecoder inventoryErrorDecoder() {
        return new InventoryErrorDecoder();
    }
}
