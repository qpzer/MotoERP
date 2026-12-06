package com.motoerp.gateway.filter;

import com.motoerp.common.api.ApiError;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;
import tools.jackson.databind.json.JsonMapper;

public final class GatewayErrorWriter {

    private static final JsonMapper MAPPER = JsonMapper.builder().build();

    private GatewayErrorWriter() {
    }

    public static Mono<Void> write(ServerWebExchange exchange, HttpStatus status, String code, String message) {
        String traceId = TraceResponseHeaderFilter.currentTraceId(exchange);
        byte[] body = MAPPER.writeValueAsBytes(ApiError.of(code, message, traceId));
        exchange.getResponse().setStatusCode(status);
        exchange.getResponse().getHeaders().setContentType(MediaType.APPLICATION_JSON);
        return exchange.getResponse().writeWith(Mono.just(exchange.getResponse().bufferFactory().wrap(body)));
    }
}
