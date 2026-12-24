#!/usr/bin/env bash
#
# Build the Automation Orchestrator EXECUTION PLANE image from public upstream.
#
# Upstream = public github.com/syntara-orchestration/syntara-execution-plane
# (Apache-2.0). The Execution Plane (EP) accepts and runs work dispatched by the
# Syntara backend over its HTTP API, owns execution state in its own PostgreSQL
# schema, and speaks gRPC to nodes via the syntara-plugin-sdk protobuf contract.
# Built from PUBLIC git pinned to the exact commit the vendor's ep "-source" OCI
# was built from (recovered from its Cachi2 tarball name, verified public). The
# clone's repo-root Containerfile is adapted at build time to use Rocky Linux 9
# bases (rockylinux:9 builder -> rockylinux:9-minimal runtime, overridable via
# BASE_REGISTRY / BUILDER_IMAGE / RUNTIME_IMAGE). The cloned source stays in
# the gitignored src/.
#
# Usage:
#   ./build.sh [--push|--platform <p>|--prep-only|--no-cache]
# Env:
#   IMAGE_NAME=...    EP_SHA=...   IMAGE_TAG=...
#   BASE_REGISTRY=... (default: docker.io)
#   BUILDER_IMAGE=... (default: ${BASE_REGISTRY}/rockylinux/rockylinux:9)
#   RUNTIME_IMAGE=... (default: ${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SCRIPT_DIR}/src"

EP_URL="https://github.com/syntara-orchestration/syntara-execution-plane"
EP_SHA="${EP_SHA:-d7eaccbb87bd9ef761ff0e04d94fe7917b94fe91}"

PUSH=0; PREP_ONLY=0; LOCAL_PLATFORM=""; NOC_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)       PUSH=1; shift ;;
        --no-cache)   NOC_ARG="--no-cache"; shift ;;
        --prep-only)  PREP_ONLY=1; shift ;;
        --platform)   [[ $# -ge 2 ]] || { echo "ERROR: --platform requires an argument" >&2; exit 2; }; LOCAL_PLATFORM="$2"; shift 2 ;;
        --platform=*) LOCAL_PLATFORM="${1#*=}"; shift ;;
        -h|--help)    sed -n '2,18p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/automation-orchestrator-execution-plane}"
BASE_REGISTRY="${BASE_REGISTRY:-docker.io}"
BUILDER_IMAGE="${BUILDER_IMAGE:-${BASE_REGISTRY}/rockylinux/rockylinux:9}"
RUNTIME_IMAGE="${RUNTIME_IMAGE:-${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"
CONTAINERFILE_SUBPATH="Containerfile"

for cmd in git docker; do command -v "$cmd" &>/dev/null || { echo "ERROR: '$cmd' not in PATH" >&2; exit 1; }; done

echo "==> Wiping ${SRC_DIR} and starting fresh"; rm -rf "$SRC_DIR"
echo "==> Cloning ${EP_URL}"
git clone --quiet "$EP_URL" "$SRC_DIR"
( cd "$SRC_DIR" && git checkout --quiet "$EP_SHA" )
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
text, n_b_arg = re.subn(
    r'(?m)^ARG\s+BUILDER_IMAGE=registry\.access\.redhat\.com/\S+\s*$',
    'ARG BUILDER_IMAGE=docker.io/rockylinux/rockylinux:9\nARG RUNTIME_IMAGE=docker.io/rockylinux/rockylinux:9-minimal',
    text,
)
if n_b_arg != 1:
    raise SystemExit(f"ERROR: expected 1 BUILDER_IMAGE ARG in {p}, got {n_b_arg}")

text, n_uv = re.subn(
    r'(?m)^RUN \(command -v uv >/dev/null 2>&1 \|\| pip3\.12 install',
    'RUN dnf install --setopt=install_weak_deps=0 --nodocs -y python3.12 python3.12-pip \\\n    && dnf clean all \\\n    && (command -v uv >/dev/null 2>&1 || pip3.12 install',
    text,
)
if n_uv != 1:
    raise SystemExit(f"ERROR: expected 1 uv install RUN in {p}, got {n_uv}")

text, n_rt = re.subn(
    r'(?m)^FROM\s+registry\.access\.redhat\.com/ubi9/ubi-minimal:\S+\s+AS\s+runtime\s*$',
    'FROM ${RUNTIME_IMAGE} AS runtime',
    text,
)
if n_rt != 1:
    raise SystemExit(f"ERROR: expected 1 runtime FROM in {p}, got {n_rt}")

text = text.replace('microdnf --disableplugin=subscription-manager ', 'microdnf ')
text, n_upg = re.subn(
    r'(?m)^RUN\s+microdnf\s+upgrade\s+-y\s+[^\n]+\\\n\s*&&\s+microdnf\s+clean\s+all\s*$',
    'RUN microdnf update --nodocs -y \\\n    && microdnf clean all',
    text,
)
if n_upg != 1:
    raise SystemExit(f"ERROR: expected 1 runtime microdnf upgrade in {p}, got {n_upg}")

if "registry.access.redhat.com" in text:
    raise SystemExit(f"ERROR: remaining registry.access.redhat.com reference in {p}")

open(p, 'w').write(text)
PY
echo "==> Pinned: syntara-execution-plane $(cd "$SRC_DIR" && git log -1 --format='%h %ai - %s')"

[[ $PREP_ONLY -eq 1 ]] && { echo "==> --prep-only: skipping docker build"; exit 0; }

echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG}"
BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}"
    --build-arg "BUILDER_IMAGE=${BUILDER_IMAGE}"
    --build-arg "RUNTIME_IMAGE=${RUNTIME_IMAGE}"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Automation Orchestrator Execution Plane (Syntara)"
    --label "summary=Automation Orchestrator Execution Plane (Syntara)"
    --label "io.k8s.display-name=Automation Orchestrator Execution Plane"
    --label "io.k8s.description=Automation Orchestrator Execution Plane (Syntara)"
    --label "org.opencontainers.image.title=Automation Orchestrator Execution Plane"
    --label "org.opencontainers.image.description=Automation Orchestrator Execution Plane (Syntara)"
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
