package com.motoerp.gateway.config;

import com.alibaba.csp.sentinel.adapter.gateway.sc.callback.BlockRequestHandler;
import com.alibaba.csp.sentinel.slots.block.BlockException;
import com.motoerp.common.api.ApiError;
import com.motoerp.gateway.filter.TraceResponseHeaderFilter;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.web.reactive.function.server.ServerResponse;

@Configuration(proxyBeanMethods = false)
public class GatewaySentinelConfiguration {

    private static final Logger log = LoggerFactory.getLogger(GatewaySentinelConfiguration.class);

    @Bean
    public BlockRequestHandler sentinelBlockRequestHandler() {
        return (exchange, throwable) -> {
            String path = exchange.getRequest().getURI().getPath();
            String traceId = TraceResponseHeaderFilter.currentTraceId(exchange);
            String rule = throwable instanceof BlockException block && block.getRule() != null
                    ? block.getRule().getResource() : "";
            log.warn("gateway request rate limited method={} path={} rule={} traceId={}",
                    exchange.getRequest().getMethod(), path, rule, traceId);
            return ServerResponse.status(HttpStatus.TOO_MANY_REQUESTS)
                    .contentType(MediaType.APPLICATION_JSON)
                    .bodyValue(ApiError.of("COMMON_RATE_LIMITED", "请求过于频繁，请稍后重试", traceId));
        };
    }
}
