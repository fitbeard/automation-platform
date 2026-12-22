#!/usr/bin/env bash
#
# Build the multi-arch Redis-compatible Valkey 8 image from quay.io/sclorg/valkey-8-c10s.
#
# Provides native linux/amd64 + linux/arm64 support, numeric non-root USER 1001,
# redis-server/redis-cli symlinks, /var/lib/redis/data symlink, and a run-redis
# wrapper mapping REDIS_PASSWORD/REDIS_CONF to Valkey equivalents.
#
# Usage:
#   ./build.sh                          # local build for host arch
#   ./build.sh --push                   # multi-arch buildx push
#   ./build.sh --platform linux/arm64   # single-arch local build
#   ./build.sh --no-cache               # force fresh docker build
#
# Env overrides:
#   IMAGE_NAME=...     # default: quay.io/fitbeard/automation-platform/valkey
#   IMAGE_TAG=...      # default: 8
#   QUAY_REGISTRY=...  # default: quay.io
#   BASE_IMAGE=...     # default: ${QUAY_REGISTRY}/sclorg/valkey-8-c10s:c10s

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

QUAY_REGISTRY="${QUAY_REGISTRY:-quay.io}"
BASE_IMAGE="${BASE_IMAGE:-${QUAY_REGISTRY}/sclorg/valkey-8-c10s:c10s}"
IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/valkey}"
IMAGE_TAG="${IMAGE_TAG:-8}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"

PUSH=0
LOCAL_PLATFORM=""
NOC_ARG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)       PUSH=1; shift ;;
        --no-cache)   NOC_ARG="--no-cache"; shift ;;
        --platform)   [[ $# -ge 2 ]] || { echo "ERROR: --platform requires an argument" >&2; exit 2; }; LOCAL_PLATFORM="$2"; shift 2 ;;
        --platform=*) LOCAL_PLATFORM="${1#*=}"; shift ;;
        -h|--help)    sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

command -v docker &>/dev/null || { echo "ERROR: 'docker' not in PATH" >&2; exit 1; }

echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG} (base=${BASE_IMAGE})"
BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${SCRIPT_DIR}/Dockerfile"
    --build-arg "BASE_IMAGE=${BASE_IMAGE}"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "license=BSD-3-Clause"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Valkey 8 (Redis-compatible multi-arch non-root cache/broker)"
    --label "summary=Valkey 8 (Redis-compatible multi-arch non-root cache/broker)"
    --label "io.k8s.display-name=Valkey 8"
    --label "io.k8s.description=Valkey 8 (Redis-compatible multi-arch non-root cache/broker)"
    --label "org.opencontainers.image.title=Valkey 8"
    --label "org.opencontainers.image.description=Valkey 8 (Redis-compatible multi-arch non-root cache/broker)"
    --label "org.opencontainers.image.authors=Community"
    --label "org.opencontainers.image.vendor=Community"
    --label "org.opencontainers.image.licenses=BSD-3-Clause"
    --label "org.opencontainers.image.source=https://github.com/fitbeard/automation-platform"
    --label "org.opencontainers.image.version=${IMAGE_TAG}"
)

if [[ $PUSH -eq 1 ]]; then
    docker buildx inspect "${BUILDER_NAME}" >/dev/null 2>&1 || docker buildx create --name "${BUILDER_NAME}" --driver docker-container --use
    docker buildx use "${BUILDER_NAME}"
    docker buildx inspect --bootstrap >/dev/null
    echo "==> Multi-arch push: ${PLATFORMS}"
    docker buildx build --platform "${PLATFORMS}" --push ${NOC_ARG} "${BUILD_ARGS[@]}" "${SCRIPT_DIR}"
elif [[ -n "$LOCAL_PLATFORM" ]]; then
    echo "==> Local build (platform=${LOCAL_PLATFORM})"
    docker buildx build --platform "${LOCAL_PLATFORM}" --load ${NOC_ARG} "${BUILD_ARGS[@]}" "${SCRIPT_DIR}"
else
    echo "==> Local build (host platform)"
    docker build ${NOC_ARG} "${BUILD_ARGS[@]}" "${SCRIPT_DIR}"
fi
echo "==> Image: ${IMAGE_NAME}:${IMAGE_TAG}"
