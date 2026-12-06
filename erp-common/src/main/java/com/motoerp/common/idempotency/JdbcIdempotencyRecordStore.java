package com.motoerp.common.idempotency;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;

import java.sql.Timestamp;
import java.time.Instant;
import java.util.Optional;

public class JdbcIdempotencyRecordStore implements IdempotencyRecordStore {

    private static final RowMapper<IdempotencyRecord> ROW_MAPPER = (rs, rowNum) -> new IdempotencyRecord(
            rs.getLong("id"), rs.getLong("user_id"), rs.getString("operation"), rs.getString("idem_key"),
            rs.getString("request_hash"), rs.getString("status"), rs.getString("resource_id"),
            rs.getString("response_snapshot"), rs.getTimestamp("expires_at").toInstant());

    private final JdbcTemplate jdbc;

    public JdbcIdempotencyRecordStore(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public Optional<IdempotencyRecord> find(long userId, String operation, String key) {
        return jdbc.query("SELECT * FROM idempotency_record WHERE user_id = ? AND operation = ? AND idem_key = ?",
                ROW_MAPPER, userId, operation, key).stream().findFirst();
    }

    @Override
    public void insert(IdempotencyRecord record) {
        jdbc.update("INSERT INTO idempotency_record (user_id, operation, idem_key, request_hash, status, expires_at) "
                        + "VALUES (?, ?, ?, ?, ?, ?)", record.userId(), record.operation(), record.idemKey(),
                record.requestHash(), record.status(), Timestamp.from(record.expiresAt()));
    }

    @Override
    public boolean claimFailed(long id, Instant expiresAt) {
        return jdbc.update("UPDATE idempotency_record SET status = 'IN_PROGRESS', expires_at = ? "
                + "WHERE id = ? AND status = 'FAILED'", Timestamp.from(expiresAt), id) == 1;
    }

    @Override
    public void complete(long id, String resourceId, String responseSnapshot) {
        if (jdbc.update("UPDATE idempotency_record SET status = 'COMPLETED', resource_id = ?, response_snapshot = ? "
                + "WHERE id = ? AND status = 'IN_PROGRESS'", resourceId, responseSnapshot, id) != 1) {
            throw new IllegalStateException("idempotency record is not in progress");
        }
    }

    @Override
    public void fail(long id) {
        jdbc.update("UPDATE idempotency_record SET status = 'FAILED', response_snapshot = NULL "
                + "WHERE id = ? AND status = 'IN_PROGRESS'", id);
    }
}
