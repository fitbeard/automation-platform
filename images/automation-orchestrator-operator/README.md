# automation-orchestrator-operator

Builds the community Automation Orchestrator Kubernetes operator (`AutomationOrchestrator`, `aap.ansible.com/v1alpha1`) for `linux/amd64` and `linux/arm64`.

## Source & License Gate

Because the operator Go module has no public upstream Git repository, `build.sh` extracts the nested-OCI source archive from the vendor `-source` container image (`extract-operator-source.sh`), verifies that the extracted tree ships a recognized OSS `LICENSE` (Apache-2.0), snapshots the generated CRD to `crds/`, strips vendor OCI `LABEL` blocks, replaces hardcoded `Default*Image` fallback constants with community images, and builds the image.

## Usage

```bash
# Authenticate once against the source registry
docker login registry.redhat.io

# Local single-arch build
./build.sh --platform linux/arm64 --no-cache

# Multi-arch push
./build.sh --push --no-cache
```

Sample manifests for local/dev Kubernetes clusters live in `deploy/` (`postgres-dev.yaml`, `ao-sample.yaml`).
