package com.motoerp.common.event;

import com.motoerp.common.trace.TraceContextSupport;
import com.motoerp.common.trace.Traceparent;
import io.micrometer.tracing.Span;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.stream.function.StreamBridge;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.messaging.support.MessageBuilder;
import org.springframework.scheduling.annotation.Scheduled;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;

public class OutboxRelay {

    private static final Logger log = LoggerFactory.getLogger(OutboxRelay.class);

    private final JdbcTemplate jdbc;
    private final StreamBridge streamBridge;
    private final Tracer tracer;
    private final Propagator propagator;
    private final int batchSize;

    public OutboxRelay(JdbcTemplate jdbcTemplate, StreamBridge streamBridge, Tracer tracer, Propagator propagator,
                       @Value("${erp.messaging.outbox.batch-size:50}") int batchSize) {
        this.jdbc = jdbcTemplate;
        this.streamBridge = streamBridge;
        this.tracer = tracer;
        this.propagator = propagator;
        this.batchSize = batchSize;
    }

    @Scheduled(fixedDelayString = "${erp.messaging.outbox.relay-interval-ms:2000}",
            initialDelayString = "${erp.messaging.outbox.initial-delay-ms:2000}")
    public void publishDueEvents() {
        List<OutboxEventRecord> events = jdbc.query("SELECT id, event_id, aggregate_type, aggregate_id, "
                        + "event_type, topic, message_key, payload, trace_id, traceparent, retry_count "
                        + "FROM outbox_event WHERE status = 'NEW' AND next_retry_at <= UTC_TIMESTAMP(6) "
                        + "ORDER BY id LIMIT " + batchSize, this::map);
        for (OutboxEventRecord event : events) {
            publish(event);
        }
    }

    private void publish(OutboxEventRecord event) {
        if (Traceparent.parse(event.traceparent()).isEmpty()) {
            markFailed(event, "Invalid persisted traceparent");
            return;
        }
        Span span = TraceContextSupport.startRemoteSpan(tracer, propagator, event.traceparent(), "outbox.publish");
        try (Tracer.SpanInScope ignored = tracer.withSpan(span)) {
            TraceContextSupport.putMdc(span);
            MDC.put("eventId", event.eventId());
            String wireTraceparent = TraceContextSupport.currentTraceparent(tracer, propagator).orElseThrow();
            boolean sent = streamBridge.send(event.topic(), MessageBuilder.withPayload(event.payload())
                    .setHeader(TraceContextSupport.TRACEPARENT_HEADER, wireTraceparent)
                    .setHeader("eventId", event.eventId())
                    .setHeader("eventType", event.eventType())
                    .setHeader("rocketmq_KEYS", event.messageKey())
                    .setHeader("rocketmq_TAGS", event.eventType())
                    .build());
            if (!sent) {
                throw new IllegalStateException("RocketMQ binder did not accept the message");
            }
            int updated = jdbc.update("UPDATE outbox_event SET status = 'PUBLISHED', "
                    + "published_at = UTC_TIMESTAMP(6), last_error = NULL WHERE id = ? AND status = 'NEW'", event.id());
            if (updated != 1) {
                throw new IllegalStateException("outbox publish state was not updated");
            }
            log.info("outbox published eventId={} topic={} messageKey={} traceId={}",
                    event.eventId(), event.topic(), event.messageKey(), event.traceId());
        } catch (RuntimeException ex) {
            markFailed(event, ex.getClass().getSimpleName());
            log.warn("outbox publish failed eventId={} topic={} attempt={} exception={}",
                    event.eventId(), event.topic(), event.retryCount() + 1, ex.getClass().getSimpleName());
        } finally {
            MDC.remove("eventId");
            TraceContextSupport.clearMdc();
            span.end();
        }
    }

    private void markFailed(OutboxEventRecord event, String error) {
        int retry = event.retryCount() + 1;
        long delaySeconds = Math.min(300L, 1L << Math.min(retry, 8));
        jdbc.update("UPDATE outbox_event SET retry_count = retry_count + 1, "
                        + "next_retry_at = DATE_ADD(UTC_TIMESTAMP(6), INTERVAL ? SECOND), last_error = LEFT(?, 1000) "
                        + "WHERE id = ? AND status = 'NEW'", delaySeconds, error, event.id());
    }

    private OutboxEventRecord map(ResultSet rs, int rowNum) throws SQLException {
        return new OutboxEventRecord(rs.getLong("id"), rs.getString("event_id"), rs.getString("aggregate_type"),
                rs.getString("aggregate_id"), rs.getString("event_type"), rs.getString("topic"),
                rs.getString("message_key"), rs.getString("payload"), rs.getString("trace_id"),
                rs.getString("traceparent"), rs.getInt("retry_count"));
    }
}
