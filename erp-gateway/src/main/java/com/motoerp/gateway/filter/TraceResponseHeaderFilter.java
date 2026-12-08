package com.motoerp.gateway.filter;

import com.motoerp.common.trace.TraceContextSupport;
import com.motoerp.common.trace.Traceparent;
import io.micrometer.tracing.Span;
import io.micrometer.tracing.handler.TracingObservationHandler;
import io.micrometer.tracing.propagation.Propagator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.core.Ordered;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.server.reactive.observation.ServerRequestObservationContext;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import org.springframework.web.server.WebFilter;
import org.springframework.web.server.WebFilterChain;
import reactor.core.publisher.Mono;

import java.util.Optional;

@Component
public class TraceResponseHeaderFilter implements WebFilter, Ordered {

    private static final Logger log = LoggerFactory.getLogger(TraceResponseHeaderFilter.class);
    private static final String TRACEPARENT_HEADER = "traceparent";
    private static final String CAPTURED_TRACEPARENT =
            TraceResponseHeaderFilter.class.getName() + ".traceparent";

    private final ObjectProvider<Propagator> propagatorProvider;

    public TraceResponseHeaderFilter(ObjectProvider<Propagator> propagatorProvider) {
        this.propagatorProvider = propagatorProvider;
    }

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, WebFilterChain chain) {
        Traceparent traceparent = currentTraceparent(exchange);
        if (traceparent != null) {
            exchange.getAttributes().put(CAPTURED_TRACEPARENT, traceparent.value());
        }
        logRequest(exchange, traceparent);

        exchange.getResponse().beforeCommit(() -> {
            String captured = exchange.getAttribute(CAPTURED_TRACEPARENT);
            if (captured == null) {
                exchange.getResponse().getHeaders().remove(TRACEPARENT_HEADER);
                log.warn("gateway response method={} path={} status={} has no traceparent",
                        method(exchange), path(exchange), status(exchange));
                return Mono.empty();
            }
            exchange.getResponse().getHeaders().set(TRACEPARENT_HEADER, captured);
            logResponse(exchange, captured);
            return Mono.empty();
        });

        return chain.filter(exchange);
    }

    public static String currentTraceId(ServerWebExchange exchange) {
        String captured = exchange.getAttribute(CAPTURED_TRACEPARENT);
        if (captured != null) {
            Optional<Traceparent> parsed = Traceparent.parse(captured);
            if (parsed.isPresent()) {
                return parsed.get().traceId();
            }
        }
        Optional<ServerRequestObservationContext> observationContext =
                ServerRequestObservationContext.findCurrent(exchange.getAttributes());
        if (observationContext.isEmpty()) {
            return null;
        }
        TracingObservationHandler.TracingContext tracingContext =
                observationContext.get().get(TracingObservationHandler.TracingContext.class);
        Span span = tracingContext == null ? null : tracingContext.getSpan();
        return span == null || span.isNoop() ? null : span.context().traceId();
    }

    private Traceparent currentTraceparent(ServerWebExchange exchange) {
        Optional<ServerRequestObservationContext> observationContext =
                ServerRequestObservationContext.findCurrent(exchange.getAttributes());
        if (observationContext.isEmpty()) {
            return null;
        }
        TracingObservationHandler.TracingContext tracingContext =
                observationContext.get().get(TracingObservationHandler.TracingContext.class);
        Span span = tracingContext == null ? null : tracingContext.getSpan();
        if (span == null || span.isNoop()) {
            return null;
        }

        Propagator propagator = propagatorProvider.getIfAvailable();
        if (propagator != null) {
            Optional<Traceparent> standard = TraceContextSupport.traceparent(span.context(), propagator)
                    .flatMap(Traceparent::parse);
            if (standard.isPresent()) {
                return standard.get();
            }
        }

        try {
            String value = Traceparent.format(
                    span.context().traceId(),
                    span.context().spanId(),
                    Boolean.TRUE.equals(span.context().sampled()));
            return Traceparent.parse(value).orElse(null);
        } catch (IllegalArgumentException ex) {
            log.warn("gateway could not format traceparent from the server span: {}", ex.getMessage());
            return null;
        }
    }

    private void logRequest(ServerWebExchange exchange, Traceparent traceparent) {
        if (traceparent == null) {
            log.warn("gateway request method={} path={} has no traceparent",
                    method(exchange), path(exchange));
            return;
        }
        withMdc(traceparent, () -> log.info(
                "gateway request method={} path={} traceId={} spanId={}",
                method(exchange), path(exchange), traceparent.traceId(), traceparent.spanId()));
    }

    private void logResponse(ServerWebExchange exchange, String captured) {
        Optional<Traceparent> traceparent = Traceparent.parse(captured);
        if (traceparent.isEmpty()) {
            log.warn("gateway response method={} path={} status={} has an invalid traceparent",
                    method(exchange), path(exchange), status(exchange));
            return;
        }
        Traceparent value = traceparent.get();
        HttpStatusCode status = exchange.getResponse().getStatusCode();
        withMdc(value, () -> {
            if (status != null && status.isError()) {
                log.warn("gateway response method={} path={} status={} traceId={} spanId={}",
                        method(exchange), path(exchange), status.value(), value.traceId(), value.spanId());
            } else {
                log.info("gateway response method={} path={} status={} traceId={} spanId={}",
                        method(exchange), path(exchange), status == null ? "" : status.value(),
                        value.traceId(), value.spanId());
            }
        });
    }

    private void withMdc(Traceparent traceparent, Runnable action) {
        MDC.put("traceId", traceparent.traceId());
        MDC.put("spanId", traceparent.spanId());
        try {
            action.run();
        } finally {
            MDC.remove("traceId");
            MDC.remove("spanId");
        }
    }

    private static String method(ServerWebExchange exchange) {
        return exchange.getRequest().getMethod() == null
                ? "" : exchange.getRequest().getMethod().name();
    }

    private static String path(ServerWebExchange exchange) {
        return exchange.getRequest().getURI().getPath();
    }

    private static String status(ServerWebExchange exchange) {
        HttpStatusCode status = exchange.getResponse().getStatusCode();
        return status == null ? "" : Integer.toString(status.value());
    }

    @Override
    public int getOrder() {
        return Ordered.HIGHEST_PRECEDENCE;
    }
}
