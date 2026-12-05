package com.motoerp.common.event;

public record EventEnvelope<T>(
        String eventId,
        String eventType,
        int eventVersion,
        String occurredAt,
        String traceId,
        String aggregateType,
        String aggregateId,
        T payload) {
}
