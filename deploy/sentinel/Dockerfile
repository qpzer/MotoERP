# Sentinel Dashboard 1.8.9 is built for Java 8 bytecode and is run on the
# official Eclipse Temurin 8 JRE. The application services stay on JDK 25.
# The dashboard jar is a pinned, checksum-verified build input in this
# directory, matching the approach used for the Seata JDBC driver.
FROM eclipse-temurin:8-jre-jammy

RUN groupadd --gid 10001 sentinel \
    && useradd --uid 10001 --gid sentinel --home-dir /opt/sentinel --shell /usr/sbin/nologin sentinel \
    && mkdir -p /opt/sentinel/logs \
    && chown -R sentinel:sentinel /opt/sentinel

COPY sentinel-dashboard-1.8.9.jar /opt/sentinel/sentinel-dashboard.jar
COPY docker-entrypoint.sh /usr/local/bin/sentinel-dashboard-entrypoint

RUN echo "7b5ddee69f9e0593088995db22043de234a3bc60739d772d5fb5bf8447670cab  /opt/sentinel/sentinel-dashboard.jar" \
        | sha256sum -c - \
    && chown sentinel:sentinel /opt/sentinel/sentinel-dashboard.jar \
    && chmod 0444 /opt/sentinel/sentinel-dashboard.jar \
    && chmod 0555 /usr/local/bin/sentinel-dashboard-entrypoint

USER sentinel
WORKDIR /opt/sentinel

ENV JAVA_OPTS="-Xms96m -Xmx128m -XX:MaxMetaspaceSize=64m -XX:MaxDirectMemorySize=8m -XX:ReservedCodeCacheSize=16m -Xss512k -XX:ActiveProcessorCount=1 -XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -Dfile.encoding=UTF-8 -Duser.timezone=UTC -Dserver.port=8858 -Dcsp.sentinel.dashboard.server=127.0.0.1:8858 -Dproject.name=sentinel-dashboard -Dcsp.sentinel.log.dir=/opt/sentinel/logs"

EXPOSE 8858

ENTRYPOINT ["/usr/local/bin/sentinel-dashboard-entrypoint"]
