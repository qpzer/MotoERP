package com.motoerp.common.event;

import com.motoerp.common.trace.Traceparent;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.UUID;

public class EventEnvelopeReader {

    private final JsonMapper jsonMapper;

    public EventEnvelopeReader(JsonMapper jsonMapper) {
        this.jsonMapper = jsonMapper;
    }

    public JsonNode read(String raw, String expectedEventType, String wireTraceparent) {
        JsonNode envelope;
        try {
            envelope = jsonMapper.readTree(raw);
        } catch (RuntimeException ex) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: malformed JSON", ex);
        }
        String eventId = text(envelope, "eventId");
        String eventType = text(envelope, "eventType");
        String occurredAt = text(envelope, "occurredAt");
        String traceId = text(envelope, "traceId");
        text(envelope, "aggregateType");
        text(envelope, "aggregateId");
        if (envelope == null || !envelope.path("eventVersion").isInt()
                || envelope.path("eventVersion").intValue() != 1 || !envelope.has("payload")
                || !envelope.path("payload").isObject()) {
            throw invalid("eventVersion or payload");
        }
        if (!expectedEventType.equals(eventType)) {
            throw invalid("unexpected eventType");
        }
        try {
            UUID.fromString(eventId);
            Instant.parse(occurredAt);
        } catch (IllegalArgumentException | DateTimeParseException ex) {
            throw new EventContractException("EVENT_CONTRACT_INVALID: eventId or occurredAt", ex);
        }
        Traceparent parent = Traceparent.parse(wireTraceparent)
                .orElseThrow(() -> invalid("traceparent"));
        if (!parent.traceId().equals(traceId)) {
            throw invalid("traceId does not match traceparent");
        }
        return envelope;
    }

    private String text(JsonNode envelope, String field) {
        if (envelope == null || !envelope.path(field).isString()
                || envelope.path(field).stringValue().isBlank()) {
            throw invalid(field);
        }
        return envelope.path(field).stringValue();
    }

    private EventContractException invalid(String field) {
        return new EventContractException("EVENT_CONTRACT_INVALID: " + field);
    }
}
