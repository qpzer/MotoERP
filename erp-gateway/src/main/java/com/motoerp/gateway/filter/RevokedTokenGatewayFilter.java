package com.motoerp.gateway.filter;

import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.core.Ordered;
import org.springframework.data.redis.core.ReactiveStringRedisTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import java.time.Duration;

@Component
public class RevokedTokenGatewayFilter implements GlobalFilter, Ordered {

    private final ReactiveStringRedisTemplate redis;

    public RevokedTokenGatewayFilter(ReactiveStringRedisTemplate redis) {
        this.redis = redis;
    }

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        String path = exchange.getRequest().getPath().value();
        if (path.equals("/api/auth/login") || path.startsWith("/actuator/health")
                || path.matches("/api/[^/]+/actuator/health(?:/.*)?")) {
            return chain.filter(exchange);
        }
        return exchange.getPrincipal()
                .cast(JwtAuthenticationToken.class)
                .flatMap(principal -> tokenState(principal)
                        .flatMap(state -> switch (state) {
                            case REVOKED -> GatewayErrorWriter.write(exchange, HttpStatus.UNAUTHORIZED,
                                    "AUTH_TOKEN_REVOKED", "登录状态已注销，请重新登录");
                            case UNAVAILABLE -> GatewayErrorWriter.write(exchange, HttpStatus.SERVICE_UNAVAILABLE,
                                    "DEPENDENCY_UNAVAILABLE", "认证状态暂不可验证，请稍后重试");
                            case ACTIVE -> chain.filter(exchange);
                        })
                        .thenReturn(Boolean.TRUE))
                .switchIfEmpty(Mono.defer(() -> GatewayErrorWriter.write(exchange, HttpStatus.UNAUTHORIZED,
                        "AUTH_UNAUTHENTICATED", "请先登录").thenReturn(Boolean.FALSE)))
                .then();
    }

    private Mono<TokenState> tokenState(JwtAuthenticationToken principal) {
        return redis.hasKey("erp:auth:revoked:" + principal.getToken().getId())
                .timeout(Duration.ofSeconds(2))
                .map(revoked -> Boolean.TRUE.equals(revoked) ? TokenState.REVOKED : TokenState.ACTIVE)
                .defaultIfEmpty(TokenState.ACTIVE)
                .onErrorReturn(TokenState.UNAVAILABLE);
    }

    private enum TokenState {
        ACTIVE, REVOKED, UNAVAILABLE
    }

    @Override
    public int getOrder() {
        return -50;
    }
}
