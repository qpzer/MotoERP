package com.motoerp.common.api;

import java.util.List;

public record ApiError(String code, String message, Object data, String traceId, List<FieldError> fieldErrors) {

    public static ApiError of(String code, String message, String traceId) {
        return of(code, message, traceId, List.of());
    }

    public static ApiError of(String code, String message, String traceId, List<FieldError> fieldErrors) {
        return new ApiError(code, message, null, traceId, fieldErrors == null ? List.of() : List.copyOf(fieldErrors));
    }

    public record FieldError(String field, String message) {
    }
}
