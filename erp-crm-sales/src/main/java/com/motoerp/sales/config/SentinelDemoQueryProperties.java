package com.motoerp.sales.config;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.context.config.annotation.RefreshScope;
import org.springframework.stereotype.Component;

@Component
@RefreshScope
public class SentinelDemoQueryProperties {

    private static final long MAX_DELAY_MS = 5000;

    private final boolean demoEnabled;
    private final long slowQueryDelayMs;

    public SentinelDemoQueryProperties(@Value("${erp.demo.enabled:false}") boolean demoEnabled,
                                       @Value("${erp.demo.sentinel.slow-query-delay-ms:0}") long slowQueryDelayMs) {
        this.demoEnabled = demoEnabled;
        this.slowQueryDelayMs = slowQueryDelayMs;
    }

    public long slowQueryDelayMs() {
        if (!demoEnabled) {
            return 0;
        }
        return Math.min(MAX_DELAY_MS, Math.max(0, slowQueryDelayMs));
    }
}
