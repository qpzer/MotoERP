package com.motoerp.common.idempotency;

import java.time.Instant;

public record IdempotencyRecord(long id, long userId, String operation, String idemKey, String requestHash,
                                String status, String resourceId, String responseSnapshot, Instant expiresAt) {
}
