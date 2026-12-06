package com.motoerp.common.api;

import java.util.List;
import java.util.function.Function;

public record PageResult<T>(List<T> content, int page, int size, long total, int totalPages) {

    public static <T> PageResult<T> of(List<T> content, int page, int size, long total) {
        return new PageResult<>(List.copyOf(content), page, size, total,
                total == 0 ? 0 : (int) ((total + size - 1) / size));
    }

    public <R> PageResult<R> map(Function<T, R> mapper) {
        return of(content.stream().map(mapper).toList(), page, size, total);
    }
}
