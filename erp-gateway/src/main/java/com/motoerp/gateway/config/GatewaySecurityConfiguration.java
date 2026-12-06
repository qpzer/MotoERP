package com.motoerp.gateway.config;

import com.motoerp.gateway.filter.GatewayErrorWriter;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.io.Resource;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.config.web.server.ServerHttpSecurity;
import org.springframework.security.core.AuthenticationException;
import org.springframework.security.core.GrantedAuthority;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.oauth2.core.DelegatingOAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2Error;
import org.springframework.security.oauth2.core.OAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2TokenValidatorResult;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.server.resource.InvalidBearerTokenException;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.security.oauth2.jwt.JwtValidators;
import org.springframework.security.oauth2.jwt.NimbusReactiveJwtDecoder;
import org.springframework.security.oauth2.jwt.ReactiveJwtDecoder;
import org.springframework.security.converter.RsaKeyConverters;
import org.springframework.security.core.userdetails.ReactiveUserDetailsService;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.security.web.server.SecurityWebFilterChain;
import reactor.core.publisher.Mono;

import java.io.IOException;
import java.security.interfaces.RSAPublicKey;
import java.util.List;

@Configuration(proxyBeanMethods = false)
public class GatewaySecurityConfiguration {

    @Bean
    public ReactiveJwtDecoder reactiveJwtDecoder(@Value("${erp.security.jwt.public-key}") Resource publicKey)
            throws IOException {
        RSAPublicKey rsa;
        try (var input = publicKey.getInputStream()) {
            rsa = RsaKeyConverters.x509().convert(input);
        }
        if (rsa == null) {
            throw new IOException("ERP JWT public key is not a valid X.509 public key");
        }
        NimbusReactiveJwtDecoder decoder = NimbusReactiveJwtDecoder.withPublicKey(rsa).build();
        OAuth2TokenValidator<Jwt> audience = jwt -> jwt.getAudience().contains("moto-erp")
                ? OAuth2TokenValidatorResult.success()
                : OAuth2TokenValidatorResult.failure(new OAuth2Error("invalid_token", "Invalid audience", null));
        decoder.setJwtValidator(new DelegatingOAuth2TokenValidator<>(
                JwtValidators.createDefaultWithIssuer("moto-erp"), audience));
        return decoder;
    }

    @Bean
    public ReactiveUserDetailsService reactiveUserDetailsService() {
        return username -> Mono.error(new UsernameNotFoundException(username));
    }

    @Bean
    public SecurityWebFilterChain gatewaySecurityWebFilterChain(ServerHttpSecurity http) {
        return http
                .csrf(ServerHttpSecurity.CsrfSpec::disable)
                .httpBasic(ServerHttpSecurity.HttpBasicSpec::disable)
                .formLogin(ServerHttpSecurity.FormLoginSpec::disable)
                .logout(ServerHttpSecurity.LogoutSpec::disable)
                .exceptionHandling(exception -> exception
                        .authenticationEntryPoint(this::writeResourceServerAuthenticationError)
                        .accessDeniedHandler((exchange, ex) -> GatewayErrorWriter.write(exchange,
                                HttpStatus.FORBIDDEN, "AUTH_FORBIDDEN", "当前账号没有执行此操作的权限")))
                .authorizeExchange(exchange -> exchange
                        .pathMatchers("/actuator/health", "/actuator/health/**", "/api/auth/login").permitAll()
                        .pathMatchers("/api/*/actuator/health", "/api/*/actuator/health/**").permitAll()
                        .anyExchange().authenticated())
                .oauth2ResourceServer(oauth2 -> oauth2
                        .authenticationEntryPoint(this::writeResourceServerAuthenticationError)
                        .accessDeniedHandler(this::writeResourceServerAccessDenied)
                        .jwt(jwt -> jwt.jwtAuthenticationConverter(token -> {
                            List<String> values = token.getClaimAsStringList("authorities");
                            List<GrantedAuthority> authorities = values == null ? List.of()
                                    : values.stream()
                                    .map(value -> (GrantedAuthority) new SimpleGrantedAuthority(value)).toList();
                            return Mono.just(new JwtAuthenticationToken(token, authorities,
                                    token.getClaimAsString("username")));
                        })))
                .build();
    }

    private Mono<Void> writeResourceServerAuthenticationError(org.springframework.web.server.ServerWebExchange exchange,
                                                              AuthenticationException exception) {
        boolean invalidBearer = exception instanceof InvalidBearerTokenException;
        boolean expired = tokenExpired(exception);
        String code = expired ? "AUTH_TOKEN_EXPIRED" : "AUTH_UNAUTHENTICATED";
        String message = expired ? "登录已过期，请重新登录"
                : invalidBearer ? "登录凭证无效，请重新登录" : "请先登录";
        exchange.getResponse().getHeaders().set(HttpHeaders.WWW_AUTHENTICATE,
                invalidBearer ? "Bearer error=\"invalid_token\"" : "Bearer");
        return GatewayErrorWriter.write(exchange, HttpStatus.UNAUTHORIZED, code, message);
    }

    private Mono<Void> writeResourceServerAccessDenied(org.springframework.web.server.ServerWebExchange exchange,
                                                       AccessDeniedException exception) {
        exchange.getResponse().getHeaders().set(HttpHeaders.WWW_AUTHENTICATE, "Bearer error=\"insufficient_scope\"");
        return GatewayErrorWriter.write(exchange, HttpStatus.FORBIDDEN, "AUTH_FORBIDDEN",
                "当前账号没有执行此操作的权限");
    }

    private boolean tokenExpired(Throwable exception) {
        Throwable current = exception;
        while (current != null) {
            String message = current.getMessage();
            if (message != null && message.toLowerCase().contains("expired")) {
                return true;
            }
            current = current.getCause();
        }
        return false;
    }
}
