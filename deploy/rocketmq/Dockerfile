# Thin wrapper around the pinned Apache image. It only prepares the two
# directories that are mounted as named volumes, so the unprivileged
# rocketmq uid (3000) can write to them on a fresh volume.
FROM apache/rocketmq:5.3.1

USER root
RUN mkdir -p /home/rocketmq/store /home/rocketmq/logs \
    && chown -R rocketmq:rocketmq /home/rocketmq/store /home/rocketmq/logs
USER rocketmq
