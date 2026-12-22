# valkey

Multi-arch (`linux/amd64` + `linux/arm64`) non-root Redis-compatible Valkey 8 image (BSD-3-Clause) wrapping `quay.io/sclorg/valkey-8-c10s:c10s` (`USER 1001`).

## Compatibility Shims

Designed as a drop-in multi-arch replacement for amd64-only `sclorg/redis-6-c9s` across both Automation Orchestrator and Automation Platform components:

- Symlinks `/usr/bin/redis-server -> /usr/bin/valkey-server` and `/usr/bin/redis-cli -> /usr/bin/valkey-cli`
- Symlinks `/var/lib/valkey/data -> /var/lib/redis/data` (`1001:0`, `g=u`) so volume mounts on `/var/lib/redis/data` work transparently
- Ships `/usr/bin/run-redis` (`CMD ["run-redis"]`) mapping `REDIS_PASSWORD` and `REDIS_CONF` to `VALKEY_PASSWORD` and `VALKEY_CONF` before invoking `run-valkey`
- Works under strict Kubernetes security contexts (`runAsNonRoot: true` without explicit `runAsUser`, `readOnlyRootFilesystem: true`)

## Usage

```bash
# Local single-arch build
./build.sh --platform linux/arm64 --no-cache

# Multi-arch push
./build.sh --push --no-cache
```
