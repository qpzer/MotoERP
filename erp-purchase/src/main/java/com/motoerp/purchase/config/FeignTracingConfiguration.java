package com.motoerp.purchase.config;

import com.motoerp.common.trace.TraceContextSupport;
import feign.RequestInterceptor;
import feign.RequestTemplate;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpHeaders;
import org.springframework.web.context.request.RequestAttributes;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

@Configuration(proxyBeanMethods = false)
public class FeignTracingConfiguration {

    @Bean
    public RequestInterceptor traceparentRequestInterceptor(Tracer tracer, Propagator propagator) {
        return template -> {
            if (!template.headers().containsKey(TraceContextSupport.TRACEPARENT_HEADER)) {
                TraceContextSupport.currentTraceparent(tracer, propagator)
                        .ifPresent(value -> template.header(TraceContextSupport.TRACEPARENT_HEADER, value));
            }
        };
    }

    @Bean
    public RequestInterceptor authorizationRequestInterceptor() {
        return template -> {
            if (hasHeader(template, HttpHeaders.AUTHORIZATION)) {
                return;
            }
            RequestAttributes attributes = RequestContextHolder.getRequestAttributes();
            if (!(attributes instanceof ServletRequestAttributes servletAttributes)) {
                return;
            }
            String bearer = normalizedBearer(servletAttributes.getRequest().getHeader(HttpHeaders.AUTHORIZATION));
            if (bearer != null) {
                template.header(HttpHeaders.AUTHORIZATION, bearer);
            }
        };
    }

    private static boolean hasHeader(RequestTemplate template, String name) {
        return template.headers().keySet().stream().anyMatch(name::equalsIgnoreCase);
    }

    private static String normalizedBearer(String value) {
        if (value == null || value.isBlank()) {
            return null;
        }
        String header = value.trim();
        if (header.length() <= 7 || !header.regionMatches(true, 0, "Bearer ", 0, 7)) {
            return null;
        }
        String token = header.substring(7).trim();
        return token.isEmpty() ? null : "Bearer " + token;
    }
}
