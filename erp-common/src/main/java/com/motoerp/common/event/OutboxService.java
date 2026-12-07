package com.motoerp.common.event;

import com.motoerp.common.trace.TraceContextSupport;
import io.micrometer.tracing.Span;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.springframework.jdbc.core.JdbcTemplate;
import tools.jackson.databind.json.JsonMapper;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

public class OutboxService {

    private final JdbcTemplate jdbc;
    private final JsonMapper jsonMapper;
    private final Tracer tracer;
    private final Propagator propagator;

    public OutboxService(JdbcTemplate jdbcTemplate, JsonMapper jsonMapper, Tracer tracer, Propagator propagator) {
        this.jdbc = jdbcTemplate;
        this.jsonMapper = jsonMapper;
        this.tracer = tracer;
        this.propagator = propagator;
    }

    public String append(String aggregateType, long aggregateId, String eventType, String topic,
                         String messageKey, Object payload) {
        Span current = tracer.currentSpan();
        if (current != null && !current.isNoop()) {
            return insert(aggregateType, aggregateId, eventType, topic, messageKey, payload);
        }
        Span root = tracer.nextSpan().name("outbox.create").start();
        try (Tracer.SpanInScope ignored = tracer.withSpan(root)) {
            return insert(aggregateType, aggregateId, eventType, topic, messageKey, payload);
        } finally {
            root.end();
        }
    }

    public String eventId(String aggregateType, long aggregateId, String eventType) {
        List<String> rows = jdbc.query("SELECT event_id FROM outbox_event "
                        + "WHERE aggregate_type = ? AND aggregate_id = ? AND event_type = ?",
                (rs, rowNum) -> rs.getString(1), aggregateType, Long.toString(aggregateId), eventType);
        if (rows.size() != 1) {
            throw new IllegalStateException("outbox event identity is missing or ambiguous");
        }
        return rows.getFirst();
    }

    private String insert(String aggregateType, long aggregateId, String eventType, String topic,
                          String messageKey, Object payload) {
        String eventId = UUID.randomUUID().toString();
        String traceId = TraceContextSupport.currentTraceId(tracer);
        String traceparent = TraceContextSupport.currentTraceparent(tracer, propagator)
                .orElseThrow(() -> new IllegalStateException("outbox requires a valid tracing context"));
        EventEnvelope<Object> envelope = new EventEnvelope<>(eventId, eventType, 1, Instant.now().toString(),
                traceId, aggregateType, Long.toString(aggregateId), payload);
        String raw = jsonMapper.writeValueAsString(envelope);
        jdbc.update("INSERT INTO outbox_event(event_id, aggregate_type, aggregate_id, event_type, event_version, "
                        + "topic, message_key, payload, trace_id, traceparent, status, retry_count, next_retry_at) "
                        + "VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?, ?, 'NEW', 0, UTC_TIMESTAMP(6))",
                eventId, aggregateType, Long.toString(aggregateId), eventType, topic, messageKey,
                raw, traceId, traceparent);
        return eventId;
    }
}
