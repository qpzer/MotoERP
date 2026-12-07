package com.motoerp.inventory.service;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.UUID;

final class InventorySupport {

    private static final DateTimeFormatter MOVEMENT_TIME =
            DateTimeFormatter.ofPattern("yyyyMMddHHmmssSSS").withZone(ZoneOffset.UTC);

    private InventorySupport() {
    }

    static String movementNo(String prefix, int lineNo) {
        return prefix + "-" + MOVEMENT_TIME.format(Instant.now()) + "-" + lineNo + "-"
                + UUID.randomUUID().toString().substring(0, 8);
    }

    static LocalDateTime utcNow() {
        return LocalDateTime.now(ZoneOffset.UTC);
    }

    static Instant toInstant(LocalDateTime value) {
        return value == null ? null : value.toInstant(ZoneOffset.UTC);
    }
}
