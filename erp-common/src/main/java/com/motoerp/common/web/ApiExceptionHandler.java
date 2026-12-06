package com.motoerp.common.web;

import com.motoerp.common.api.ApiError;
import com.motoerp.common.api.BusinessException;
import io.micrometer.tracing.Span;
import jakarta.validation.ConstraintViolationException;
import io.micrometer.tracing.Tracer;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.validation.BindException;
import org.springframework.web.HttpRequestMethodNotSupportedException;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.MissingRequestHeaderException;
import org.springframework.web.bind.MissingServletRequestParameterException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.HandlerMethodValidationException;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;
import org.springframework.web.servlet.resource.NoResourceFoundException;

import java.util.List;

@RestControllerAdvice
public class ApiExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    private final ObjectProvider<Tracer> tracerProvider;

    public ApiExceptionHandler(ObjectProvider<Tracer> tracerProvider) {
        this.tracerProvider = tracerProvider;
    }

    @ExceptionHandler(BusinessException.class)
    public ResponseEntity<ApiError> handleBusiness(BusinessException ex) {
        return error(ex.getStatus(), ex.getCode(), ex.getMessage(), List.of(), ex, false);
    }

    @ExceptionHandler({MethodArgumentNotValidException.class, BindException.class})
    public ResponseEntity<ApiError> handleValidation(BindException ex) {
        var fieldErrors = ex.getBindingResult().getFieldErrors().stream()
                .map(error -> new ApiError.FieldError(error.getField(), error.getDefaultMessage()))
                .toList();
        return error(HttpStatus.BAD_REQUEST, "COMMON_VALIDATION_FAILED", "请求参数校验失败", fieldErrors, ex, false);
    }

    @ExceptionHandler(HandlerMethodValidationException.class)
    public ResponseEntity<ApiError> handleMethodValidation(HandlerMethodValidationException ex) {
        var fieldErrors = ex.getParameterValidationResults().stream()
                .flatMap(result -> result.getResolvableErrors().stream()
                        .map(error -> new ApiError.FieldError(result.getMethodParameter().getParameterName(),
                                safeValidationMessage(error.getDefaultMessage()))))
                .toList();
        return error(HttpStatus.BAD_REQUEST, "COMMON_VALIDATION_FAILED", "请求参数校验失败", fieldErrors, ex, false);
    }

    @ExceptionHandler(ConstraintViolationException.class)
    public ResponseEntity<ApiError> handleConstraintViolation(ConstraintViolationException ex) {
        var fieldErrors = ex.getConstraintViolations().stream()
                .map(violation -> new ApiError.FieldError(
                        safeValidationPath(violation.getPropertyPath().toString()),
                        safeValidationMessage(violation.getMessage())))
                .toList();
        return error(HttpStatus.BAD_REQUEST, "COMMON_VALIDATION_FAILED", "请求参数校验失败", fieldErrors, ex, false);
    }

    @ExceptionHandler({MissingServletRequestParameterException.class, MissingRequestHeaderException.class,
            MethodArgumentTypeMismatchException.class, HttpMessageNotReadableException.class})
    public ResponseEntity<ApiError> handleMalformed(Exception ex) {
        return error(HttpStatus.BAD_REQUEST, "COMMON_VALIDATION_FAILED", "请求参数或 JSON 格式不正确", List.of(), ex, false);
    }

    @ExceptionHandler(IllegalArgumentException.class)
    public ResponseEntity<ApiError> handleIllegalArgument(IllegalArgumentException ex) {
        return error(HttpStatus.BAD_REQUEST, "COMMON_VALIDATION_FAILED", ex.getMessage(), List.of(), ex, false);
    }

    @ExceptionHandler(AccessDeniedException.class)
    public ResponseEntity<ApiError> handleForbidden(AccessDeniedException ex) {
        return error(HttpStatus.FORBIDDEN, "AUTH_FORBIDDEN", "当前账号没有执行此操作的权限", List.of(), ex, false);
    }

    @ExceptionHandler(HttpRequestMethodNotSupportedException.class)
    public ResponseEntity<ApiError> handleMethodNotSupported(HttpRequestMethodNotSupportedException ex) {
        return error(HttpStatus.METHOD_NOT_ALLOWED, "COMMON_METHOD_NOT_ALLOWED", "请求方法不被支持",
                List.of(), ex, false);
    }

    @ExceptionHandler(NoResourceFoundException.class)
    public ResponseEntity<ApiError> handleNotFound(NoResourceFoundException ex) {
        return error(HttpStatus.NOT_FOUND, "COMMON_RESOURCE_NOT_FOUND", "请求的资源不存在", List.of(), ex, false);
    }

    @ExceptionHandler(DuplicateKeyException.class)
    public ResponseEntity<ApiError> handleDuplicate(DuplicateKeyException ex) {
        return error(HttpStatus.CONFLICT, "COMMON_DUPLICATE_RESOURCE", "编码或唯一字段已存在", List.of(), ex, false);
    }

    @ExceptionHandler(DataIntegrityViolationException.class)
    public ResponseEntity<ApiError> handleDataIntegrity(DataIntegrityViolationException ex) {
        return error(HttpStatus.CONFLICT, "COMMON_DATA_CONFLICT", "数据不满足唯一性或完整性约束", List.of(), ex, false);
    }

    @ExceptionHandler(Exception.class)
    public ResponseEntity<ApiError> handleUnexpected(Exception ex) {
        return error(HttpStatus.INTERNAL_SERVER_ERROR, "COMMON_INTERNAL_ERROR", "服务暂时无法处理请求",
                List.of(), ex, true);
    }

    private ResponseEntity<ApiError> error(HttpStatus status, String code, String message,
                                           List<ApiError.FieldError> fieldErrors, Exception ex, boolean unexpected) {
        String traceId = traceId();
        if (unexpected) {
            log.error("request failed code={} traceId={}", code, traceId, ex);
        } else if (status.is5xxServerError()) {
            log.error("request failed code={} traceId={} message={}", code, traceId, ex.getMessage(), ex);
        } else {
            log.debug("request rejected code={} traceId={} message={}", code, traceId, ex.getMessage());
        }
        return ResponseEntity.status(status).body(ApiError.of(code, message, traceId, fieldErrors));
    }

    private String safeValidationPath(String path) {
        if (path == null || path.isBlank()) {
            return "request";
        }
        return path.length() > 160 ? path.substring(0, 160) : path;
    }

    private String safeValidationMessage(String message) {
        if (message == null || message.isBlank()) {
            return "参数不合法";
        }
        String safe = message.replace('\r', ' ').replace('\n', ' ').replace('\t', ' ').trim();
        return safe.length() > 200 ? safe.substring(0, 200) : safe;
    }

    private String traceId() {
        Tracer tracer = tracerProvider.getIfAvailable();
        if (tracer != null) {
            Span span = tracer.currentSpan();
            if (span != null) {
                return span.context().traceId();
            }
        }
        return MDC.get("traceId");
    }
}
