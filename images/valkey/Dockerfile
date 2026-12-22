###
### valkey (Redis-compatible multi-arch non-root cache/broker image)
###
### Wraps upstream multi-arch (amd64 + arm64) quay.io/sclorg/valkey-8-c10s
### (Valkey 8, BSD-3-Clause, numeric USER 1001) with thin Redis compatibility
### shims so it works as a drop-in replacement across:
###   - Automation Orchestrator (redis-server / redis-cli, runAsNonRoot, readOnlyRootFilesystem)
###   - AP Gateway Operator     (run-redis, REDIS_PASSWORD, /var/lib/redis/data, redis-cli)
###   - Containerized roles     (REDIS_CONF=/etc/redis.conf, default CMD)
###

ARG BASE_IMAGE=quay.io/sclorg/valkey-8-c10s:c10s
FROM ${BASE_IMAGE}

USER 0

# Redis CLI/server command symlinks for operators & probes invoking redis-*
RUN ln -sf /usr/bin/valkey-server /usr/bin/redis-server \
    && ln -sf /usr/bin/valkey-cli /usr/bin/redis-cli \
    && mkdir -p /var/lib/redis/data \
    && chown -R 1001:0 /var/lib/redis \
    && chmod -R g=u /var/lib/redis \
    && rm -rf /var/lib/valkey/data \
    && ln -s /var/lib/redis/data /var/lib/valkey/data

COPY scripts/run-redis /usr/bin/run-redis
RUN chmod 755 /usr/bin/run-redis

USER 1001

CMD ["run-redis"]
