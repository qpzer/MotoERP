FROM eclipse-temurin:25-jre

ENV TZ=UTC \
    LANG=C.UTF-8 \
    JAVA_TOOL_OPTIONS="-Duser.home=/app -Dcsp.sentinel.log.level=WARNING" \
    JAVA_OPTS="-Xms64m -Xmx160m -XX:MaxMetaspaceSize=96m -XX:MaxDirectMemorySize=48m -XX:ReservedCodeCacheSize=32m -Xss512k -XX:ActiveProcessorCount=2 -XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -Dfile.encoding=UTF-8 -Duser.timezone=UTC --enable-native-access=ALL-UNNAMED"

WORKDIR /app
RUN mkdir -p /app && chown 10001:10001 /app
COPY target/*.jar /app/app.jar
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/app.jar"]
