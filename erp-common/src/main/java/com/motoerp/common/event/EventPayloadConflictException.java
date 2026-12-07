package com.motoerp.common.event;

public class EventPayloadConflictException extends RuntimeException {

    public EventPayloadConflictException(String eventId, String consumerName) {
        super("EVENT_ID_PAYLOAD_CONFLICT eventId=" + eventId + " consumer=" + consumerName);
    }
}
