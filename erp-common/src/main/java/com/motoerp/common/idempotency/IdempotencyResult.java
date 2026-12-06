package com.motoerp.common.idempotency;

public record IdempotencyResult<T>(T data, boolean replayed) {
}
