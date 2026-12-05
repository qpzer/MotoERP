package com.motoerp.inventory.config;

import org.mybatis.spring.annotation.MapperScan;
import org.springframework.context.annotation.Configuration;

@Configuration(proxyBeanMethods = false)
@MapperScan("com.motoerp.inventory.mapper")
public class MapperScanConfiguration {
}
