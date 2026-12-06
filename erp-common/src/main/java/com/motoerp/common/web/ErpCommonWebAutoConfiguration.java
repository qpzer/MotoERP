package com.motoerp.common.web;

import io.micrometer.tracing.Tracer;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.boot.autoconfigure.AutoConfiguration;
import org.springframework.boot.autoconfigure.condition.ConditionalOnClass;
import org.springframework.boot.autoconfigure.condition.ConditionalOnMissingBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnWebApplication;
import org.springframework.boot.web.servlet.FilterRegistrationBean;
import org.springframework.context.annotation.Bean;
import org.springframework.core.Ordered;

@AutoConfiguration
@ConditionalOnWebApplication(type = ConditionalOnWebApplication.Type.SERVLET)
@ConditionalOnClass(name = "jakarta.servlet.Filter")
public class ErpCommonWebAutoConfiguration {

    @Bean
    @ConditionalOnMissingBean(name = "erpTraceIdFilterRegistration")
    public FilterRegistrationBean<TraceIdFilter> erpTraceIdFilterRegistration(ObjectProvider<Tracer> tracerProvider) {
        FilterRegistrationBean<TraceIdFilter> registration =
                new FilterRegistrationBean<>(new TraceIdFilter(tracerProvider));
        registration.setOrder(Ordered.HIGHEST_PRECEDENCE + 100);
        registration.setName("erpTraceIdFilter");
        registration.addUrlPatterns("/*");
        return registration;
    }

    @Bean
    @ConditionalOnMissingBean
    public ApiResponses apiResponses(ObjectProvider<Tracer> tracerProvider) {
        return new ApiResponses(tracerProvider);
    }

    @Bean
    @ConditionalOnMissingBean
    public ApiExceptionHandler apiExceptionHandler(ObjectProvider<Tracer> tracerProvider) {
        return new ApiExceptionHandler(tracerProvider);
    }
}
