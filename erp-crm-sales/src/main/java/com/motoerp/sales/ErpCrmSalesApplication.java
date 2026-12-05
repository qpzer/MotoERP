package com.motoerp.sales;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.cloud.openfeign.EnableFeignClients;

@SpringBootApplication
@EnableFeignClients
public class ErpCrmSalesApplication {

    public static void main(String[] args) {
        SpringApplication.run(ErpCrmSalesApplication.class, args);
    }
}
