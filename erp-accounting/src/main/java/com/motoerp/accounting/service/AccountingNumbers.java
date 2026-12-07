package com.motoerp.accounting.service;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.UUID;

final class AccountingNumbers {

    private static final DateTimeFormatter STAMP =
            DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss").withZone(ZoneOffset.UTC);

    private AccountingNumbers() {
    }

    static String receivableNo() {
        return number("AR");
    }

    static String payableNo() {
        return number("AP");
    }

    static String settlementNo() {
        return number("STL");
    }

    static String requestId(long userId, String operation, String idempotencyKey, long targetId) {
        String seed = userId + ":" + operation + ":" + idempotencyKey + ":" + targetId;
        return UUID.nameUUIDFromBytes(seed.getBytes(StandardCharsets.UTF_8)).toString();
    }

    private static String number(String prefix) {
        String suffix = UUID.randomUUID().toString().replace("-", "")
                .substring(0, 12).toUpperCase(Locale.ROOT);
        return prefix + "-" + STAMP.format(Instant.now()) + "-" + suffix;
    }
}
