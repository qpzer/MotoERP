package com.motoerp.common.event;

import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.Map;

public final class PayloadHasher {

    private static final JsonMapper MAPPER = JsonMapper.builder().build();

    private PayloadHasher() {
    }

    public static String sha256Canonical(String json) {
        try {
            JsonNode tree = MAPPER.readTree(json);
            if (tree == null) {
                throw new IllegalArgumentException("event payload is empty");
            }
            String canonical = MAPPER.writeValueAsString(canonicalize(tree));
            return sha256Hex(canonical);
        } catch (RuntimeException ex) {
            throw new IllegalArgumentException("event payload is not valid JSON", ex);
        }
    }

    private static JsonNode canonicalize(JsonNode node) {
        if (node.isObject()) {
            ObjectNode sorted = MAPPER.createObjectNode();
            node.properties().stream()
                    .sorted(Map.Entry.comparingByKey())
                    .forEach(entry -> sorted.set(entry.getKey(), canonicalize(entry.getValue())));
            return sorted;
        }
        if (node.isArray()) {
            ArrayNode array = MAPPER.createArrayNode();
            for (JsonNode child : node.values()) {
                array.add(canonicalize(child));
            }
            return array;
        }
        return node;
    }

    public static String sha256Hex(String value) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(digest.digest(value.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException("SHA-256 is not available", ex);
        }
    }
}
