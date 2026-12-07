package com.motoerp.common.event;

import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;

public class InboxService {

    private final JdbcTemplate jdbc;

    public InboxService(JdbcTemplate jdbcTemplate) {
        this.jdbc = jdbcTemplate;
    }

    public boolean begin(String consumerName, String eventId, String rawEnvelope) {
        String hash = PayloadHasher.sha256Canonical(rawEnvelope);
        String existing = findHash(consumerName, eventId, false);
        if (existing != null) {
            return verifyDuplicate(existing, hash, eventId, consumerName);
        }
        try {
            jdbc.update("INSERT INTO inbox_message(event_id, consumer_name, payload_hash, processed_at) "
                    + "VALUES (?, ?, ?, UTC_TIMESTAMP(6))", eventId, consumerName, hash);
            return true;
        } catch (DuplicateKeyException ex) {
            String concurrent = findHash(consumerName, eventId, true);
            if (concurrent == null) {
                throw ex;
            }
            return verifyDuplicate(concurrent, hash, eventId, consumerName);
        }
    }

    private String findHash(String consumerName, String eventId, boolean lock) {
        var rows = jdbc.query("SELECT payload_hash FROM inbox_message WHERE consumer_name = ? AND event_id = ?"
                        + (lock ? " FOR UPDATE" : ""),
                (rs, rowNum) -> rs.getString(1), consumerName, eventId);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private boolean verifyDuplicate(String storedHash, String incomingHash, String eventId, String consumerName) {
        if (!storedHash.equals(incomingHash)) {
            org.slf4j.LoggerFactory.getLogger(InboxService.class).warn(
                    "event payload hash conflict eventId={} consumer={} storedHash={} incomingHash={}",
                    eventId, consumerName, storedHash, incomingHash);
            throw new EventPayloadConflictException(eventId, consumerName);
        }
        return false;
    }
}
