package com.motoerp.sales.config;

import com.motoerp.common.trace.TraceContextSupport;
import feign.RequestInterceptor;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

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
}
