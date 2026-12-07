package com.motoerp.purchase;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.cloud.openfeign.EnableFeignClients;

@SpringBootApplication
@EnableFeignClients
public class ErpPurchaseApplication {

    public static void main(String[] args) {
        SpringApplication.run(ErpPurchaseApplication.class, args);
    }
}
