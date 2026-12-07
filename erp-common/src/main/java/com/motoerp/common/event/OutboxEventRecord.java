package com.motoerp.common.event;

public record OutboxEventRecord(long id, String eventId, String aggregateType, String aggregateId,
                                String eventType, String topic, String messageKey, String payload,
                                String traceId, String traceparent, int retryCount) {
}
