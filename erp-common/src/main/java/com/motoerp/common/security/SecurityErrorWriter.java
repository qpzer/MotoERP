package com.motoerp.common.security;

import com.motoerp.common.api.ApiError;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.MDC;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import tools.jackson.databind.json.JsonMapper;

import java.io.IOException;

public final class SecurityErrorWriter {

    private static final JsonMapper MAPPER = JsonMapper.builder().build();

    private SecurityErrorWriter() {
    }

    public static void write(HttpServletResponse response, HttpStatus status, String code, String message)
            throws IOException {
        response.setStatus(status.value());
        response.setContentType(MediaType.APPLICATION_JSON_VALUE);
        response.setCharacterEncoding("UTF-8");
        MAPPER.writeValue(response.getWriter(), ApiError.of(code, message, MDC.get("traceId")));
    }
}
