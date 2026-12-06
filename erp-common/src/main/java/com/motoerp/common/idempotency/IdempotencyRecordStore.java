package com.motoerp.common.idempotency;

import java.time.Instant;
import java.util.Optional;

public interface IdempotencyRecordStore {

    Optional<IdempotencyRecord> find(long userId, String operation, String key);

    void insert(IdempotencyRecord record);

    boolean claimFailed(long id, Instant expiresAt);

    void complete(long id, String resourceId, String responseSnapshot);

    void fail(long id);
}
