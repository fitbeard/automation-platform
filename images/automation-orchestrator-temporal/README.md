# automation-orchestrator-temporal

Builds the Automation Orchestrator Temporal Server image from 100% public upstream MIT-licensed Go repositories — no vendor registry login required:

- `github.com/temporalio/temporal` (`temporal-server`, `temporal-sql-tool`, PostgreSQL v12 schemas)
- `github.com/temporalio/cli` (`temporal` CLI)

Compiled statically (`CGO_ENABLED=0`, `-trimpath -ldflags="-s -w"`) and packaged onto `rockylinux/rockylinux:9-minimal` (`USER 1000`) with `envsubst`, `config/server-config.yaml`, `scripts/entrypoint.sh`, and `scripts/register-namespace.sh` matching the Automation Orchestrator operator's runtime, mTLS, migration, and namespace-registration contracts.

## Usage

```bash
# Local single-arch build
./build.sh --platform linux/arm64 --no-cache

# Multi-arch push
./build.sh --push --no-cache

# Override pinned versions
TEMPORAL_SERVER_VERSION=v1.25.2 TEMPORAL_CLI_VERSION=v1.5.1 ./build.sh --no-cache
```
