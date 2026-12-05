package com.motoerp.common.web;

import com.motoerp.common.trace.TraceContextSupport;
import com.motoerp.common.trace.Traceparent;
import io.micrometer.tracing.Span;
import io.micrometer.tracing.Tracer;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.MDC;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;

public class TraceIdFilter extends OncePerRequestFilter {

    private final ObjectProvider<Tracer> tracerProvider;

    public TraceIdFilter(ObjectProvider<Tracer> tracerProvider) {
        this.tracerProvider = tracerProvider;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        Tracer tracer = tracerProvider.getIfAvailable();
        Span span = tracer == null ? null : tracer.currentSpan();
        if (span != null && !span.isNoop()) {
            String traceId = span.context().traceId();
            response.setHeader(TraceContextSupport.TRACEPARENT_HEADER, Traceparent.format(
                    traceId, span.context().spanId(), Boolean.TRUE.equals(span.context().sampled())));
            MDC.put("traceId", traceId);
            MDC.put("spanId", span.context().spanId());
        }
        try {
            chain.doFilter(request, response);
        } finally {
            MDC.remove("traceId");
            MDC.remove("spanId");
        }
    }
}
