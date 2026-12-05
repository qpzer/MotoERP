package com.motoerp.common.trace;

import java.util.Optional;
import java.util.regex.Pattern;

public record Traceparent(String version, String traceId, String spanId, String flags) {

    private static final Pattern TRACE_ID = Pattern.compile("[0-9a-f]{32}");
    private static final Pattern SPAN_ID = Pattern.compile("[0-9a-f]{16}");
    private static final Pattern FLAGS = Pattern.compile("[0-9a-f]{2}");
    private static final String ZERO_TRACE_ID = "00000000000000000000000000000000";
    private static final String ZERO_SPAN_ID = "0000000000000000";

    public static Optional<Traceparent> parse(String value) {
        if (value == null || value.isBlank()) {
            return Optional.empty();
        }
        String candidate = value.trim();
        String[] parts = candidate.split("-", -1);
        if (parts.length != 4) {
            return Optional.empty();
        }
        if (!"00".equals(parts[0])
                || !TRACE_ID.matcher(parts[1]).matches()
                || !SPAN_ID.matcher(parts[2]).matches()
                || !FLAGS.matcher(parts[3]).matches()
                || ZERO_TRACE_ID.equals(parts[1])
                || ZERO_SPAN_ID.equals(parts[2])) {
            return Optional.empty();
        }
        return Optional.of(new Traceparent(parts[0], parts[1], parts[2], parts[3]));
    }

    public static String format(String traceId, String spanId, boolean sampled) {
        if (traceId == null || !TRACE_ID.matcher(traceId).matches() || ZERO_TRACE_ID.equals(traceId)) {
            throw new IllegalArgumentException("invalid W3C traceId");
        }
        if (spanId == null || !SPAN_ID.matcher(spanId).matches() || ZERO_SPAN_ID.equals(spanId)) {
            throw new IllegalArgumentException("invalid W3C spanId");
        }
        return "00-" + traceId + "-" + spanId + (sampled ? "-01" : "-00");
    }

    public boolean sampled() {
        return (Integer.parseInt(flags, 16) & 1) == 1;
    }

    public String value() {
        return version + "-" + traceId + "-" + spanId + "-" + flags;
    }
}
