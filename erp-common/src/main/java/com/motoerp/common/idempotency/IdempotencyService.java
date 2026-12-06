package com.motoerp.common.idempotency;

import com.motoerp.common.api.BusinessException;
import com.motoerp.common.event.PayloadHasher;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.json.JsonMapper;

import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.function.Function;
import java.util.function.Supplier;

public class IdempotencyService {

    private final IdempotencyRecordStore store;
    private final TransactionTemplate transactions;
    private final JsonMapper jsonMapper;

    public IdempotencyService(IdempotencyRecordStore store, TransactionTemplate transactions, JsonMapper jsonMapper) {
        this.store = store;
        this.transactions = transactions;
        this.jsonMapper = jsonMapper;
    }

    public <T> IdempotencyResult<T> execute(long userId, String operation, String key, Object request,
                                            Class<T> responseType, Function<T, String> resourceId,
                                            Supplier<T> action) {
        validateIdentity(operation, key);
        String requestHash = PayloadHasher.sha256Canonical(jsonMapper.writeValueAsString(request));
        IdempotencyRecord record = start(userId, operation, key, requestHash);
        if (record != null && "COMPLETED".equals(record.status())) {
            return new IdempotencyResult<>(jsonMapper.readValue(record.responseSnapshot(), responseType), true);
        }
        long recordId = record.id();
        try {
            IdempotencyResult<T> result = transactions.execute(status -> {
                T data = action.get();
                store.complete(recordId, resourceId.apply(data), jsonMapper.writeValueAsString(data));
                return new IdempotencyResult<>(data, false);
            });
            if (result == null) {
                throw new IllegalStateException("idempotent transaction returned no result");
            }
            return result;
        } catch (RuntimeException | Error ex) {
            store.fail(recordId);
            throw ex;
        }
    }

    private IdempotencyRecord start(long userId, String operation, String key, String hash) {
        var existing = store.find(userId, operation, key);
        if (existing.isPresent()) {
            return resume(existing.get(), hash);
        }
        IdempotencyRecord created = new IdempotencyRecord(0, userId, operation, key, hash,
                "IN_PROGRESS", null, null, Instant.now().plus(24, ChronoUnit.HOURS));
        try {
            store.insert(created);
            return store.find(userId, operation, key).orElseThrow();
        } catch (DuplicateKeyException ex) {
            return resume(store.find(userId, operation, key).orElseThrow(() -> ex), hash);
        }
    }

    private IdempotencyRecord resume(IdempotencyRecord record, String requestHash) {
        if (!record.requestHash().equals(requestHash)) {
            throw BusinessException.conflict("IDEMPOTENCY_CONFLICT", "同一 Idempotency-Key 不能用于不同请求");
        }
        if ("COMPLETED".equals(record.status())) {
            return record;
        }
        if ("FAILED".equals(record.status())
                && store.claimFailed(record.id(), Instant.now().plus(24, ChronoUnit.HOURS))) {
            return store.find(record.userId(), record.operation(), record.idemKey()).orElseThrow();
        }
        throw BusinessException.conflict("IDEMPOTENCY_IN_PROGRESS", "相同请求正在处理中，请稍后查询结果");
    }

    private void validateIdentity(String operation, String key) {
        if (operation == null || operation.isBlank() || operation.length() > 64) {
            throw new IllegalArgumentException("idempotency operation is invalid");
        }
        if (key == null || !key.matches("[A-Za-z0-9._:-]{8,128}")) {
            throw BusinessException.badRequest("Idempotency-Key 须为 8～128 位字母、数字、点、冒号、下划线或连字符");
        }
    }
}
