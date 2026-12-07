package com.motoerp.gateway.config;

import com.motoerp.gateway.filter.GatewayErrorWriter;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.webflux.error.ErrorWebExceptionHandler;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.annotation.Order;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.web.server.ResponseStatusException;

import java.util.concurrent.TimeoutException;

@Configuration(proxyBeanMethods = false)
public class GatewayErrorConfiguration {

    private static final Logger log = LoggerFactory.getLogger(GatewayErrorConfiguration.class);

    @Bean
    @Order(-2)
    public ErrorWebExceptionHandler errorWebExceptionHandler() {
        return (exchange, exception) -> {
            if (exchange.getResponse().isCommitted()) {
                return reactor.core.publisher.Mono.error(exception);
            }
            HttpStatusCode statusCode = exception instanceof ResponseStatusException responseStatus
                    ? responseStatus.getStatusCode() : HttpStatus.INTERNAL_SERVER_ERROR;
            if (exception instanceof TimeoutException) {
                statusCode = HttpStatus.SERVICE_UNAVAILABLE;
            }
            HttpStatus status = HttpStatus.resolve(statusCode.value());
            if (status == null) {
                status = HttpStatus.INTERNAL_SERVER_ERROR;
            }
            String code;
            String message;
            if (status.is5xxServerError()) {
                code = "DEPENDENCY_UNAVAILABLE";
                message = "下游服务暂不可用，请稍后重试";
            } else if (status == HttpStatus.NOT_FOUND) {
                code = "COMMON_RESOURCE_NOT_FOUND";
                message = "请求的资源不存在";
            } else if (status == HttpStatus.METHOD_NOT_ALLOWED) {
                code = "COMMON_METHOD_NOT_ALLOWED";
                message = "请求方法不被支持";
            } else {
                code = "COMMON_VALIDATION_FAILED";
                message = "请求参数或格式不正确";
            }
            log.warn("gateway request failed method={} path={} status={} code={} exception={}",
                    exchange.getRequest().getMethod(), exchange.getRequest().getURI().getPath(),
                    status.value(), code, exception.getClass().getSimpleName());
            return GatewayErrorWriter.write(exchange, status, code, message);
        };
    }
}
