package com.motoerp.inventory.config;

import org.flywaydb.core.Flyway;
import org.springframework.beans.factory.config.BeanFactoryPostProcessor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.Environment;

// Seata wraps the DataSource before Flyway runs and requires undo_log to
// exist at proxy creation. Run the service's own migrations on the raw JDBC
// connection before any DataSource bean is instantiated.
@Configuration(proxyBeanMethods = false)
public class EarlyFlywayConfiguration {

    @Bean
    public static BeanFactoryPostProcessor earlyFlyway(Environment environment) {
        return beanFactory -> {
            if (!environment.getProperty("spring.flyway.enabled", Boolean.class, true)) {
                return;
            }
            String url = environment.getProperty("spring.datasource.url");
            if (url == null || url.isBlank()) {
                return;
            }
            Flyway.configure()
                    .dataSource(url,
                            environment.getProperty("spring.datasource.username"),
                            environment.getProperty("spring.datasource.password"))
                    .locations("classpath:db/migration")
                    .baselineOnMigrate(false)
                    .validateOnMigrate(true)
                    .load()
                    .migrate();
        };
    }
}
