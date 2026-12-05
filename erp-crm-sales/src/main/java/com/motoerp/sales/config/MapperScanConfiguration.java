package com.motoerp.sales.config;

import org.mybatis.spring.annotation.MapperScan;
import org.springframework.context.annotation.Configuration;

@Configuration(proxyBeanMethods = false)
@MapperScan("com.motoerp.sales.mapper")
public class MapperScanConfiguration {
}
