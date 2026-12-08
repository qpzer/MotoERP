package com.motoerp.sales.service;

import com.motoerp.sales.config.SentinelDemoQueryProperties;
import org.springframework.stereotype.Service;

@Service
public class SentinelSlowQueryDemo {

    private final SentinelDemoQueryProperties properties;

    public SentinelSlowQueryDemo(SentinelDemoQueryProperties properties) {
        this.properties = properties;
    }

    public void pauseIfConfigured() {
        long delayMs = properties.slowQueryDelayMs();
        if (delayMs <= 0) {
            return;
        }
        try {
            Thread.sleep(delayMs);
        } catch (InterruptedException ex) {
            Thread.currentThread().interrupt();
        }
    }
}
