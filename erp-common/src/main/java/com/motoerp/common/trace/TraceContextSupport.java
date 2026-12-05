package com.motoerp.common.trace;

import io.micrometer.tracing.Span;
import io.micrometer.tracing.TraceContext;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.slf4j.MDC;

import java.util.HashMap;
import java.util.Map;
import java.util.Optional;

public final class TraceContextSupport {

    public static final String TRACEPARENT_HEADER = "traceparent";

    private TraceContextSupport() {
    }

    public static String currentTraceId(Tracer tracer) {
        if (tracer == null) {
            return null;
        }
        Span span = tracer.currentSpan();
        return span == null ? null : span.context().traceId();
    }

    public static Optional<String> currentTraceparent(Tracer tracer, Propagator propagator) {
        if (tracer == null || propagator == null) {
            return Optional.empty();
        }
        Span span = tracer.currentSpan();
        if (span == null || span.isNoop()) {
            return Optional.empty();
        }
        return traceparent(span.context(), propagator);
    }

    public static Optional<String> traceparent(TraceContext traceContext, Propagator propagator) {
        if (traceContext == null || propagator == null) {
            return Optional.empty();
        }
        Map<String, String> carrier = new HashMap<>();
        propagator.inject(traceContext, carrier, (map, key, value) -> map.put(key, value));
        return Optional.ofNullable(carrier.get(TRACEPARENT_HEADER))
                .filter(value -> Traceparent.parse(value).isPresent());
    }

    public static Optional<Traceparent> currentTraceparentObject(Tracer tracer) {
        if (tracer == null) {
            return Optional.empty();
        }
        Span span = tracer.currentSpan();
        if (span == null || span.isNoop()) {
            return Optional.empty();
        }
        return Optional.of(new Traceparent(
                "00",
                span.context().traceId(),
                span.context().spanId(),
                Boolean.TRUE.equals(span.context().sampled()) ? "01" : "00"));
    }

    public static Span startRemoteSpan(Tracer tracer, Propagator propagator, String traceparent, String name) {
        if (Traceparent.parse(traceparent).isEmpty()) {
            throw new IllegalArgumentException("invalid or missing W3C traceparent");
        }
        Map<String, String> carrier = Map.of(TRACEPARENT_HEADER, traceparent);
        return propagator.extract(carrier, Map::get).name(name).start();
    }

    public static void putMdc(Span span) {
        if (span == null || span.isNoop()) {
            return;
        }
        MDC.put("traceId", span.context().traceId());
        MDC.put("spanId", span.context().spanId());
    }

    public static void clearMdc() {
        MDC.remove("traceId");
        MDC.remove("spanId");
    }
}
