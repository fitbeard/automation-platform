#!/usr/bin/env bash
#
# Build the Automation Orchestrator Temporal image from PUBLIC upstream sources.
#
# Compiles upstream MIT-licensed Temporal Server + temporal-sql-tool
# (github.com/temporalio/temporal) and Temporal CLI (github.com/temporalio/cli)
# onto Rocky Linux 9 minimal, adding envsubst, server-config.yaml, and the
# entrypoint / namespace-registration scripts expected by the Automation
# Orchestrator operator (numeric USER 1000).
#
# No vendor registry authentication is required. When tracking a new Automation
# Orchestrator release, check the corresponding vendor "-source" image once to
# verify pinned Temporal server/CLI versions and any script/config contract
# changes before updating the pins below.
#
# Usage:
#   ./build.sh                          # local build for host arch
#   ./build.sh --push                   # multi-arch buildx push
#   ./build.sh --platform linux/arm64   # single-arch local build
#   ./build.sh --prep-only              # clone upstream repos, skip docker
#   ./build.sh --no-cache               # force fresh docker build
#
# Env overrides:
#   IMAGE_NAME=...               # default: quay.io/fitbeard/automation-platform/automation-orchestrator-temporal
#   TEMPORAL_SERVER_VERSION=...  # default: v1.25.2
#   TEMPORAL_CLI_VERSION=...     # default: v1.5.1
#   IMAGE_TAG=...                # default: 1.25.2 (TEMPORAL_SERVER_VERSION without leading 'v')
#   BASE_REGISTRY=...            # default: docker.io
#   GO_IMAGE=...                 # default: ${BASE_REGISTRY}/library/golang:1.25
#   RUNTIME_IMAGE=...            # default: ${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SCRIPT_DIR}/src"

TEMPORAL_SERVER_URL="https://github.com/temporalio/temporal.git"
TEMPORAL_SERVER_VERSION="${TEMPORAL_SERVER_VERSION:-v1.25.2}"

TEMPORAL_CLI_URL="https://github.com/temporalio/cli.git"
TEMPORAL_CLI_VERSION="${TEMPORAL_CLI_VERSION:-v1.5.1}"

PUSH=0
PREP_ONLY=0
LOCAL_PLATFORM=""
NOC_ARG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)       PUSH=1; shift ;;
        --no-cache)   NOC_ARG="--no-cache"; shift ;;
        --prep-only)  PREP_ONLY=1; shift ;;
        --platform)   [[ $# -ge 2 ]] || { echo "ERROR: --platform requires an argument" >&2; exit 2; }; LOCAL_PLATFORM="$2"; shift 2 ;;
        --platform=*) LOCAL_PLATFORM="${1#*=}"; shift ;;
        -h|--help)    sed -n '2,28p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/automation-orchestrator-temporal}"
IMAGE_TAG="${IMAGE_TAG:-${TEMPORAL_SERVER_VERSION#v}}"
BASE_REGISTRY="${BASE_REGISTRY:-docker.io}"
GO_IMAGE="${GO_IMAGE:-${BASE_REGISTRY}/library/golang:1.25}"
RUNTIME_IMAGE="${RUNTIME_IMAGE:-${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"

for cmd in git docker; do
    command -v "$cmd" &>/dev/null || { echo "ERROR: '$cmd' not in PATH" >&2; exit 1; }
done

echo "==> Wiping ${SRC_DIR} and cloning public Temporal sources"
rm -rf "$SRC_DIR"
mkdir -p "$SRC_DIR"

echo "==> Cloning ${TEMPORAL_SERVER_URL} (${TEMPORAL_SERVER_VERSION})"
git clone --quiet --depth 1 --branch "${TEMPORAL_SERVER_VERSION}" "${TEMPORAL_SERVER_URL}" "${SRC_DIR}/temporal-server"

echo "==> Cloning ${TEMPORAL_CLI_URL} (${TEMPORAL_CLI_VERSION})"
git clone --quiet --depth 1 --branch "${TEMPORAL_CLI_VERSION}" "${TEMPORAL_CLI_URL}" "${SRC_DIR}/temporal-cli"

echo "==> Pinned server: $(cd "${SRC_DIR}/temporal-server" && git log -1 --format='%h %ai - %s')"
echo "==> Pinned cli:    $(cd "${SRC_DIR}/temporal-cli" && git log -1 --format='%h %ai - %s')"

if [[ $PREP_ONLY -eq 1 ]]; then
    echo "==> --prep-only: skipping docker build"
    exit 0
fi

echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG}"
BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${SCRIPT_DIR}/Dockerfile"
    --build-arg "GO_IMAGE=${GO_IMAGE}"
    --build-arg "RUNTIME_IMAGE=${RUNTIME_IMAGE}"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "license=MIT"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Automation Orchestrator Temporal Server"
    --label "summary=Automation Orchestrator Temporal Server"
    --label "io.k8s.display-name=Automation Orchestrator Temporal Server"
    --label "io.k8s.description=Automation Orchestrator Temporal Server"
    --label "org.opencontainers.image.title=Automation Orchestrator Temporal Server"
    --label "org.opencontainers.image.description=Automation Orchestrator Temporal Server"
    --label "org.opencontainers.image.authors=Community"
    --label "org.opencontainers.image.vendor=Community"
    --label "org.opencontainers.image.licenses=MIT"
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
