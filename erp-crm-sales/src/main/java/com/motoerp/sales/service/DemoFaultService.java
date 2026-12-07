package com.motoerp.sales.service;

import com.motoerp.common.api.BusinessException;
import org.apache.seata.core.context.RootContext;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.slf4j.MDC;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

import java.util.concurrent.atomic.AtomicBoolean;

@Service
public class DemoFaultService {

    private static final Logger log = LoggerFactory.getLogger(DemoFaultService.class);

    private final boolean demoEnabled;
    private final AtomicBoolean atFailureEnabled = new AtomicBoolean(false);

    public DemoFaultService(@Value("${erp.demo.enabled:false}") boolean demoEnabled) {
        this.demoEnabled = demoEnabled;
    }

    public boolean enabled() {
        requireDemo();
        return atFailureEnabled.get();
    }

    public boolean set(boolean enabled) {
        requireDemo();
        atFailureEnabled.set(enabled);
        return atFailureEnabled.get();
    }

    public void failAfterReservation(long orderId) {
        if (!demoEnabled || !atFailureEnabled.get()) {
            return;
        }
        log.warn("demo AT rollback triggered traceId={} xid={} orderId={}",
                MDC.get("traceId"), RootContext.getXID(), orderId);
        throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE, "DEMO_AT_ROLLBACK",
                "演示故障：库存预占成功后回滚");
    }

    private void requireDemo() {
        if (!demoEnabled) {
            throw new BusinessException(HttpStatus.FORBIDDEN, "DEMO_FAULT_DISABLED",
                    "当前环境未启用演示故障开关");
        }
    }
}
