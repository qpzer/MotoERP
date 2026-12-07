package com.motoerp.common.event;

import io.micrometer.tracing.Tracer;
import io.micrometer.tracing.propagation.Propagator;
import org.springframework.boot.autoconfigure.AutoConfiguration;
import org.springframework.boot.autoconfigure.AutoConfigureAfter;
import org.springframework.boot.autoconfigure.condition.ConditionalOnBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnClass;
import org.springframework.boot.autoconfigure.condition.ConditionalOnMissingBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.cloud.stream.function.StreamBridge;
import org.springframework.context.annotation.Bean;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.transaction.PlatformTransactionManager;
import tools.jackson.databind.json.JsonMapper;

import javax.sql.DataSource;

@AutoConfiguration
@AutoConfigureAfter(name = {
        "org.springframework.boot.jdbc.autoconfigure.DataSourceAutoConfiguration",
        "org.springframework.boot.jdbc.autoconfigure.JdbcTemplateAutoConfiguration"
})
@ConditionalOnClass({JdbcTemplate.class, StreamBridge.class})
@ConditionalOnBean(DataSource.class)
@EnableScheduling
public class MessagingAutoConfiguration {

    @Bean
    @ConditionalOnMissingBean
    @ConditionalOnProperty(name = "erp.messaging.inbox.enabled", havingValue = "true")
    public InboxService inboxService(JdbcTemplate jdbcTemplate) {
        return new InboxService(jdbcTemplate);
    }

    @Bean
    @ConditionalOnMissingBean
    @ConditionalOnProperty(name = "erp.messaging.inbox.enabled", havingValue = "true")
    public EventMessageHandler eventMessageHandler(JsonMapper jsonMapper, InboxService inbox,
                                                   PlatformTransactionManager manager,
                                                   Tracer tracer, Propagator propagator) {
        return new EventMessageHandler(jsonMapper, inbox, manager, tracer, propagator);
    }

    @Bean
    @ConditionalOnMissingBean
    @ConditionalOnProperty(name = "erp.messaging.outbox.enabled", havingValue = "true")
    public OutboxService outboxService(JdbcTemplate jdbcTemplate, JsonMapper jsonMapper,
                                       Tracer tracer, Propagator propagator) {
        return new OutboxService(jdbcTemplate, jsonMapper, tracer, propagator);
    }

    @Bean
    @ConditionalOnMissingBean
    @ConditionalOnBean(OutboxService.class)
    @ConditionalOnProperty(name = "erp.messaging.outbox.enabled", havingValue = "true")
    public OutboxRelay outboxRelay(JdbcTemplate jdbcTemplate, StreamBridge streamBridge,
                                   Tracer tracer, Propagator propagator,
                                   org.springframework.core.env.Environment environment) {
        int batchSize = environment.getProperty("erp.messaging.outbox.batch-size", Integer.class, 50);
        return new OutboxRelay(jdbcTemplate, streamBridge, tracer, propagator, batchSize);
    }
}
