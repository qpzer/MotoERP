package com.motoerp.common.security;

import jakarta.servlet.http.HttpServletResponse;
import org.springframework.boot.autoconfigure.AutoConfiguration;
import org.springframework.boot.autoconfigure.condition.ConditionalOnClass;
import org.springframework.boot.autoconfigure.condition.ConditionalOnMissingBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnWebApplication;
import org.springframework.context.annotation.Bean;
import org.springframework.core.env.Environment;
import org.springframework.core.io.ResourceLoader;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.security.config.annotation.method.configuration.EnableMethodSecurity;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configurers.AbstractHttpConfigurer;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.converter.RsaKeyConverters;
import org.springframework.security.core.AuthenticationException;
import org.springframework.security.core.GrantedAuthority;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.security.oauth2.core.DelegatingOAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2Error;
import org.springframework.security.oauth2.core.OAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2TokenValidatorResult;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.jwt.JwtDecoder;
import org.springframework.security.oauth2.jwt.JwtValidators;
import org.springframework.security.oauth2.jwt.NimbusJwtDecoder;
import org.springframework.security.oauth2.server.resource.InvalidBearerTokenException;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationConverter;
import org.springframework.security.oauth2.server.resource.web.authentication.BearerTokenAuthenticationFilter;
import org.springframework.security.web.SecurityFilterChain;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.interfaces.RSAPublicKey;
import java.util.List;

@AutoConfiguration
@ConditionalOnWebApplication(type = ConditionalOnWebApplication.Type.SERVLET)
@ConditionalOnClass(BearerTokenAuthenticationFilter.class)
@EnableMethodSecurity
public class ErpSecurityAutoConfiguration {

    @Bean
    @ConditionalOnMissingBean
    public JwtDecoder erpJwtDecoder(ResourceLoader resources, Environment environment) throws IOException {
        String location = environment.getProperty("erp.security.jwt.public-key", "file:/run/secrets/erp-jwt-public.pem");
        RSAPublicKey publicKey;
        try (var input = resources.getResource(location).getInputStream()) {
            publicKey = RsaKeyConverters.x509().convert(input);
        }
        if (publicKey == null) {
            throw new IOException("ERP JWT public key is not a valid X.509 public key");
        }
        NimbusJwtDecoder decoder = NimbusJwtDecoder.withPublicKey(publicKey).build();
        OAuth2TokenValidator<Jwt> audience = jwt -> jwt.getAudience().contains("moto-erp")
                ? OAuth2TokenValidatorResult.success()
                : OAuth2TokenValidatorResult.failure(new OAuth2Error("invalid_token", "Invalid audience", null));
        decoder.setJwtValidator(new DelegatingOAuth2TokenValidator<>(
                JwtValidators.createDefaultWithIssuer("moto-erp"), audience));
        return decoder;
    }

    @Bean
    @ConditionalOnMissingBean
    public JwtAuthenticationConverter erpJwtAuthenticationConverter() {
        JwtAuthenticationConverter converter = new JwtAuthenticationConverter();
        converter.setPrincipalClaimName("username");
        converter.setJwtGrantedAuthoritiesConverter(jwt -> {
            List<String> authorities = jwt.getClaimAsStringList("authorities");
            if (authorities == null) {
                return List.of();
            }
            return authorities.stream().map(value -> (GrantedAuthority) new SimpleGrantedAuthority(value)).toList();
        });
        return converter;
    }

    @Bean
    @ConditionalOnMissingBean
    public SecurityFilterChain erpSecurityFilterChain(HttpSecurity http, JwtAuthenticationConverter converter)
            throws Exception {
        return http
                .csrf(AbstractHttpConfigurer::disable)
                .httpBasic(AbstractHttpConfigurer::disable)
                .formLogin(AbstractHttpConfigurer::disable)
                .logout(AbstractHttpConfigurer::disable)
                .sessionManagement(session -> session.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
                .exceptionHandling(errors -> errors
                        .authenticationEntryPoint((request, response, exception) ->
                                writeResourceServerAuthenticationError(response, exception))
                        .accessDeniedHandler((request, response, exception) -> SecurityErrorWriter.write(
                                response, HttpStatus.FORBIDDEN, "AUTH_FORBIDDEN", "当前账号没有执行此操作的权限")))
                .authorizeHttpRequests(requests -> requests
                        .requestMatchers("/actuator/health", "/actuator/health/**", "/auth/login").permitAll()
                        .anyRequest().authenticated())
                .oauth2ResourceServer(oauth2 -> oauth2
                        .authenticationEntryPoint((request, response, exception) ->
                                writeResourceServerAuthenticationError(response, exception))
                        .accessDeniedHandler((request, response, exception) ->
                                writeResourceServerAccessDenied(response, exception))
                        .jwt(jwt -> jwt.jwtAuthenticationConverter(converter)))
                .build();
    }

    private void writeResourceServerAuthenticationError(HttpServletResponse response,
                                                        AuthenticationException exception) throws IOException {
        boolean invalidBearer = exception instanceof InvalidBearerTokenException;
        boolean expired = tokenExpired(exception);
        String code = expired ? "AUTH_TOKEN_EXPIRED" : "AUTH_UNAUTHENTICATED";
        String message = expired ? "登录已过期，请重新登录"
                : invalidBearer ? "登录凭证无效，请重新登录" : "请先登录";
        response.setHeader(HttpHeaders.WWW_AUTHENTICATE, invalidBearer ? "Bearer error=\"invalid_token\"" : "Bearer");
        SecurityErrorWriter.write(response, HttpStatus.UNAUTHORIZED, code, message);
    }

    private void writeResourceServerAccessDenied(HttpServletResponse response, AccessDeniedException exception)
            throws IOException {
        response.setHeader(HttpHeaders.WWW_AUTHENTICATE, "Bearer error=\"insufficient_scope\"");
        SecurityErrorWriter.write(response, HttpStatus.FORBIDDEN, "AUTH_FORBIDDEN", "当前账号没有执行此操作的权限");
    }

    @Bean
    @ConditionalOnMissingBean
    public UserDetailsService erpUserDetailsService() {
        return username -> {
            throw new UsernameNotFoundException(username);
        };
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
