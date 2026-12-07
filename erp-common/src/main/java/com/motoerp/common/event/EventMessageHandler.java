package com.motoerp.common.event;

import com.motoerp.common.trace.TraceContextSupport;
import io.micrometer.tracing.Span;
import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.messaging.Message;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import java.nio.charset.StandardCharsets;
import java.util.function.Consumer;

public class EventMessageHandler {

    private static final Logger log = LoggerFactory.getLogger(EventMessageHandler.class);
    private static final ThreadLocal<String> CURRENT_EVENT_ID = new ThreadLocal<>();

    private final JsonMapper jsonMapper;
    private final EventEnvelopeReader reader;
    private final InboxService inbox;
    private final TransactionTemplate transactions;
    private final Tracer tracer;
    private final Propagator propagator;

    public EventMessageHandler(JsonMapper jsonMapper, InboxService inbox, PlatformTransactionManager manager,
                               Tracer tracer, Propagator propagator) {
        this.jsonMapper = jsonMapper;
        this.reader = new EventEnvelopeReader(jsonMapper);
        this.inbox = inbox;
        this.transactions = new TransactionTemplate(manager);
        this.tracer = tracer;
        this.propagator = propagator;
    }

    public void handle(Message<?> message, String consumerName, String eventType, Consumer<JsonNode> action) {
        try {
            process(message, consumerName, eventType, action);
        } catch (EventContractException ex) {
            log.warn("event contract rejected consumer={} eventType={} code=EVENT_CONTRACT_INVALID",
                    consumerName, eventType);
            throw ex;
        }
    }

    private void process(Message<?> message, String consumerName, String eventType, Consumer<JsonNode> action) {
        String raw = payload(message.getPayload());
        Object header = message.getHeaders().get(TraceContextSupport.TRACEPARENT_HEADER);
        JsonNode envelope = reader.read(raw, eventType, header == null ? null : header.toString());
        String eventId = envelope.path("eventId").stringValue();
        Span span = TraceContextSupport.startRemoteSpan(tracer, propagator, header.toString(), "event.consume");
        try (Tracer.SpanInScope ignored = tracer.withSpan(span)) {
            TraceContextSupport.putMdc(span);
            MDC.put("eventId", eventId);
            MDC.put("consumerName", consumerName);
            CURRENT_EVENT_ID.set(eventId);
            transactions.executeWithoutResult(status -> {
                if (inbox.begin(consumerName, eventId, raw)) {
                    action.accept(envelope.path("payload"));
                    log.info("event consumed eventId={} eventType={} consumer={} traceId={}",
                            eventId, eventType, consumerName, envelope.path("traceId").stringValue());
                } else {
                    log.info("duplicate event acknowledged eventId={} consumer={}", eventId, consumerName);
                }
            });
        } catch (RuntimeException ex) {
            log.warn("event consume failed eventId={} consumer={} exception={} code={}",
                    eventId, consumerName, ex.getClass().getSimpleName(),
                    ex instanceof EventPayloadConflictException ? "EVENT_ID_PAYLOAD_CONFLICT" : "RETRY_OR_DLQ");
            throw ex;
        } finally {
            CURRENT_EVENT_ID.remove();
            MDC.remove("eventId");
            MDC.remove("consumerName");
            TraceContextSupport.clearMdc();
            span.end();
        }
    }

    public String currentEventId() {
        String eventId = CURRENT_EVENT_ID.get();
        if (eventId == null) {
            throw new IllegalStateException("no event is being consumed");
        }
        return eventId;
    }

    public <T> T payload(JsonNode payload, Class<T> type) {
        try {
            return jsonMapper.treeToValue(payload, type);
        } catch (RuntimeException ex) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: business payload", ex);
        }
    }

    private String payload(Object value) {
        if (value instanceof String text) {
            return text;
        }
        if (value instanceof byte[] bytes) {
            return new String(bytes, StandardCharsets.UTF_8);
        }
        throw new EventContractException("EVENT_CONTRACT_INVALID: payload must be JSON text");
    }
}
