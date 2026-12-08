package com.motoerp.gateway;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

@SpringBootApplication
public class ErpGatewayApplication {

    public static void main(String[] args) {
        System.setProperty("csp.sentinel.log.level",
                System.getProperty("csp.sentinel.log.level", "WARNING"));
        SpringApplication.run(ErpGatewayApplication.class, args);
    }
}
