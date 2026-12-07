package com.motoerp.purchase.client;

import com.motoerp.common.api.ApiError;
import com.motoerp.common.api.BusinessException;
import feign.Response;
import feign.codec.ErrorDecoder;
import org.springframework.http.HttpStatus;
import tools.jackson.databind.json.JsonMapper;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

public class InventoryErrorDecoder implements ErrorDecoder {

    private static final int MAX_BODY_BYTES = 64 * 1024;
    private static final JsonMapper MAPPER = JsonMapper.builder().build();

    @Override
    public Exception decode(String methodKey, Response response) {
        HttpStatus status = HttpStatus.resolve(response.status());
        ApiError error = body(response);
        if (status != null && error != null && error.code() != null) {
            return new BusinessException(status, error.code(), error.message());
        }
        return new BusinessException(HttpStatus.SERVICE_UNAVAILABLE, "DEPENDENCY_UNAVAILABLE",
                "库存服务暂时不可用，请稍后重试");
    }

    private ApiError body(Response response) {
        if (response.body() == null) {
            return null;
        }
        try (InputStream input = response.body().asInputStream()) {
            byte[] bytes = input.readNBytes(MAX_BODY_BYTES);
            if (bytes.length == 0) {
                return null;
            }
            return MAPPER.readValue(new String(bytes, StandardCharsets.UTF_8), ApiError.class);
        } catch (IOException | RuntimeException ex) {
            return null;
        }
    }
}
