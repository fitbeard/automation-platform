#!/usr/bin/env bash
#
# Build the Automation Orchestrator PYTHON SCRIPT runner image from public upstream.
#
# Upstream = public github.com/syntara-orchestration/syntara-step-types
# (Apache-2.0), subdirectory script-python/ + shared script-runtime/ and
# runtime-common/. The container runs a gRPC plugin runtime server on port
# 50051 invoked by the Execution Plane for Python script workflow steps.
#
# Built from PUBLIC git pinned to the exact commit the vendor's "-source" OCI
# was built from (recovered from its Cachi2 tarball name, verified public).
# The clone's script-python/Containerfile is adapted at build time to use Rocky
# Linux 9 bases (rockylinux:9 builder -> rockylinux:9-minimal runtime, both
# overridable via BASE_REGISTRY / BUILDER_IMAGE / RUNTIME_IMAGE). The cloned
# source stays in the gitignored src/.
#
# Usage:
#   ./build.sh [--push|--platform <p>|--prep-only|--no-cache]
# Env:
#   IMAGE_NAME=...    STEP_TYPES_SHA=...   IMAGE_TAG=...
#   BASE_REGISTRY=... (default: docker.io)
#   BUILDER_IMAGE=... (default: ${BASE_REGISTRY}/rockylinux/rockylinux:9)
#   RUNTIME_IMAGE=... (default: ${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SCRIPT_DIR}/src"

STEP_TYPES_URL="https://github.com/syntara-orchestration/syntara-step-types"
STEP_TYPES_SHA="${STEP_TYPES_SHA:-59ced44db73199531b506eae2d8409954e3deed5}"

PUSH=0; PREP_ONLY=0; LOCAL_PLATFORM=""; NOC_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)       PUSH=1; shift ;;
        --no-cache)   NOC_ARG="--no-cache"; shift ;;
        --prep-only)  PREP_ONLY=1; shift ;;
        --platform)   [[ $# -ge 2 ]] || { echo "ERROR: --platform requires an argument" >&2; exit 2; }; LOCAL_PLATFORM="$2"; shift 2 ;;
        --platform=*) LOCAL_PLATFORM="${1#*=}"; shift ;;
        -h|--help)    sed -n '2,23p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/automation-orchestrator-script-python}"
BASE_REGISTRY="${BASE_REGISTRY:-docker.io}"
BUILDER_IMAGE="${BUILDER_IMAGE:-${BASE_REGISTRY}/rockylinux/rockylinux:9}"
RUNTIME_IMAGE="${RUNTIME_IMAGE:-${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"
CONTAINERFILE_SUBPATH="script-python/Containerfile"

for cmd in git docker; do command -v "$cmd" &>/dev/null || { echo "ERROR: '$cmd' not in PATH" >&2; exit 1; }; done

echo "==> Wiping ${SRC_DIR} and starting fresh"; rm -rf "$SRC_DIR"
echo "==> Cloning ${STEP_TYPES_URL}"
git clone --quiet "$STEP_TYPES_URL" "$SRC_DIR"
( cd "$SRC_DIR" && git checkout --quiet "$STEP_TYPES_SHA" )
SHORT_SHA="$(cd "$SRC_DIR" && git rev-parse --short=8 HEAD)"
IMAGE_TAG="${IMAGE_TAG:-$SHORT_SHA}"
test -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}" || { echo "ERROR: ${CONTAINERFILE_SUBPATH} missing — upstream layout changed" >&2; exit 1; }

echo "==> Rewriting cloned Containerfile to use Rocky Linux 9 bases and stripping vendor LABELs"
python3 - "${SRC_DIR}/${CONTAINERFILE_SUBPATH}" <<'PY'
import re, sys
p = sys.argv[1]
out, skip = [], False
for line in open(p):
    if skip:
        s = line.strip()
        if s and not s.startswith('#') and not line.rstrip('\r\n').endswith('\\'):
            skip = False
        continue
    if re.match(r'^(?:ENV|ARG)\s+DESCRIPTION=|^LABEL\s+', line):
        if line.rstrip('\r\n').endswith('\\'):
            skip = True
        continue
    out.append(line)

text = "".join(out)
text = (
    "ARG BUILDER_IMAGE=docker.io/rockylinux/rockylinux:9\n"
    "ARG RUNTIME_IMAGE=docker.io/rockylinux/rockylinux:9-minimal\n"
    + text
)

text, n_build = re.subn(
    r'(?m)^FROM\s+registry\.access\.redhat\.com/ubi9/python-312:\S+\s+AS\s+builder\s*$',
    (
        'FROM ${BUILDER_IMAGE} AS builder\n\n'
        'USER 0\n'
        'RUN dnf install --setopt=install_weak_deps=0 --nodocs -y python3.12 python3.12-pip \\\n'
        '    && dnf clean all'
    ),
    text,
)
if n_build != 1:
    raise SystemExit(f"ERROR: expected 1 python-312 builder FROM in {p}, got {n_build}")

text, n_rt = re.subn(
    r'(?m)^FROM\s+registry\.access\.redhat\.com/ubi9/python-312-minimal:\S+\s+AS\s+runtime\s*$',
    'FROM ${RUNTIME_IMAGE} AS runtime',
    text,
)
if n_rt != 1:
    raise SystemExit(f"ERROR: expected 1 python-312-minimal runtime FROM in {p}, got {n_rt}")

text, n_upg = re.subn(
    r'(?m)^RUN\s+microdnf\s+upgrade\s+-y\s+[^\n]+&&\s+microdnf\s+clean\s+all\s*$',
    (
        'RUN microdnf install --setopt=install_weak_deps=0 --nodocs -y python3.12 \\\n'
        '    && microdnf update --nodocs -y \\\n'
        '    && microdnf clean all'
    ),
    text,
)
if n_upg != 1:
    raise SystemExit(f"ERROR: expected 1 runtime microdnf upgrade in {p}, got {n_upg}")

if "registry.access.redhat.com" in text:
    raise SystemExit(f"ERROR: remaining registry.access.redhat.com reference in {p}")

open(p, 'w').write(text)
PY
echo "==> Pinned: syntara-step-types $(cd "$SRC_DIR" && git log -1 --format='%h %ai - %s')"

[[ $PREP_ONLY -eq 1 ]] && { echo "==> --prep-only: skipping docker build"; exit 0; }

echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG}"
BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}"
    --build-arg "BUILDER_IMAGE=${BUILDER_IMAGE}"
    --build-arg "RUNTIME_IMAGE=${RUNTIME_IMAGE}"
    --build-arg "SOURCE_COMMIT=${STEP_TYPES_SHA}"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Automation Orchestrator Python Script Runner (Syntara)"
    --label "summary=Automation Orchestrator Python Script Runner (Syntara)"
    --label "io.k8s.display-name=Automation Orchestrator Python Script Runner"
    --label "io.k8s.description=Automation Orchestrator Python Script Runner (Syntara)"
    --label "org.opencontainers.image.title=Automation Orchestrator Python Script Runner"
    --label "org.opencontainers.image.description=Automation Orchestrator Python Script Runner (Syntara)"
    --label "org.opencontainers.image.authors=Community"
    --label "org.opencontainers.image.vendor=Community"
    --label "org.opencontainers.image.licenses=Apache-2.0"
    --label "org.opencontainers.image.source=https://github.com/fitbeard/automation-platform"
    --label "org.opencontainers.image.version=${IMAGE_TAG}"
)
CONTEXT="${SRC_DIR}"

if [[ $PUSH -eq 1 ]]; then
    docker buildx inspect "${BUILDER_NAME}" >/dev/null 2>&1 || docker buildx create --name "${BUILDER_NAME}" --driver docker-container --use
    docker buildx use "${BUILDER_NAME}"; docker buildx inspect --bootstrap >/dev/null
    echo "==> Multi-arch push: ${PLATFORMS}"
    docker buildx build --platform "${PLATFORMS}" --push ${NOC_ARG} "${BUILD_ARGS[@]}" "${CONTEXT}"
elif [[ -n "$LOCAL_PLATFORM" ]]; then
    echo "==> Local build (platform=${LOCAL_PLATFORM})"
    docker buildx build --platform "${LOCAL_PLATFORM}" --load ${NOC_ARG} "${BUILD_ARGS[@]}" "${CONTEXT}"
else
    echo "==> Local build (host platform)"
    docker build ${NOC_ARG} "${BUILD_ARGS[@]}" "${CONTEXT}"
    echo "==> Image: ${IMAGE_NAME}:${IMAGE_TAG}"
fi
