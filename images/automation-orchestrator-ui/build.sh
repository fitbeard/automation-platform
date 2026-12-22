#!/usr/bin/env bash
#
# Build the Automation Orchestrator UI image from public upstream source.
#
# Upstream = the public "Syntara" monorepo (Apache-2.0), github.com/syntara-
# orchestration/syntara — the UI is frontend/packages/syntara-ui (React 19 / TS,
# npm workspaces), served by nginx. Built from PUBLIC git pinned to the exact
# commit the vendor's ui "-source" OCI was built from (same monorepo as the
# backend). The clone's Containerfile is adapted at build time to use public
# base images (node:24 builder -> rockylinux:9-minimal + nginx:1.26 runtime,
# both overridable via BASE_REGISTRY / BUILDER_IMAGE / RUNTIME_IMAGE); BRANDING
# defaults to false (upstream Syntara). The npm-workspace build needs the whole
# frontend/ tree as context. The cloned source stays in the gitignored src/.
#
# Usage:
#   ./build.sh [--push|--platform <p>|--prep-only|--no-cache]
# Env:
#   IMAGE_NAME=...    SYNTARA_SHA=...   IMAGE_TAG=...
#   AP_NAME=...       AP_SHORT_NAME=...
#   BASE_REGISTRY=... (default: docker.io)
#   BUILDER_IMAGE=... (default: ${BASE_REGISTRY}/library/node:24)
#   RUNTIME_IMAGE=... (default: ${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SCRIPT_DIR}/src"

SYNTARA_URL="https://github.com/syntara-orchestration/syntara"
SYNTARA_SHA="${SYNTARA_SHA:-5d9ba6e112ae971a3552728f9801046d339a7ade}"
DEBRAND_DIR="${SCRIPT_DIR}/debrand"
AP_NAME="${AP_NAME:-Automation Platform}"
AP_SHORT_NAME="${AP_SHORT_NAME:-AP}"

PUSH=0; PREP_ONLY=0; LOCAL_PLATFORM=""; NOC_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)       PUSH=1; shift ;;
        --no-cache)   NOC_ARG="--no-cache"; shift ;;
        --prep-only)  PREP_ONLY=1; shift ;;
        --platform)   [[ $# -ge 2 ]] || { echo "ERROR: --platform requires an argument" >&2; exit 2; }; LOCAL_PLATFORM="$2"; shift 2 ;;
        --platform=*) LOCAL_PLATFORM="${1#*=}"; shift ;;
        -h|--help)    sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/automation-orchestrator-ui}"
BASE_REGISTRY="${BASE_REGISTRY:-docker.io}"
BUILDER_IMAGE="${BUILDER_IMAGE:-${BASE_REGISTRY}/library/node:24}"
RUNTIME_IMAGE="${RUNTIME_IMAGE:-${BASE_REGISTRY}/rockylinux/rockylinux:9-minimal}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"
CONTAINERFILE_SUBPATH="frontend/packages/syntara-ui/Containerfile"
BUILD_CONTEXT_SUBPATH="frontend"

for cmd in git docker; do command -v "$cmd" &>/dev/null || { echo "ERROR: '$cmd' not in PATH" >&2; exit 1; }; done

echo "==> Wiping ${SRC_DIR} and starting fresh"; rm -rf "$SRC_DIR"
echo "==> Cloning ${SYNTARA_URL}"
git clone --quiet "$SYNTARA_URL" "$SRC_DIR"
( cd "$SRC_DIR" && git checkout --quiet "$SYNTARA_SHA" )
SHORT_SHA="$(cd "$SRC_DIR" && git rev-parse --short=8 HEAD)"
IMAGE_TAG="${IMAGE_TAG:-$SHORT_SHA}"
test -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}" || { echo "ERROR: ${CONTAINERFILE_SUBPATH} missing — upstream layout changed" >&2; exit 1; }
echo "==> Rewriting cloned Containerfile to use Rocky/public bases and stripping vendor LABELs"
cp "${SCRIPT_DIR}/nginx.conf" "${SRC_DIR}/frontend/packages/syntara-ui/nginx/nginx-base.conf"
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
text = "ARG BUILDER_IMAGE=docker.io/library/node:24\nARG RUNTIME_IMAGE=docker.io/rockylinux/rockylinux:9-minimal\n" + text

text, n_build = re.subn(
    r'(?m)^FROM\s+registry\.access\.redhat\.com/ubi9/nodejs-\S+\s+AS\s+builder\s*$',
    'FROM ${BUILDER_IMAGE} AS builder',
    text,
)
if n_build != 1:
    raise SystemExit(f"ERROR: expected 1 nodejs builder FROM in {p}, got {n_build}")

runtime_block = """FROM ${RUNTIME_IMAGE}

USER 0

RUN microdnf module reset -y nginx \\
    && microdnf module enable -y nginx:1.26 \\
    && microdnf install --setopt=install_weak_deps=0 --nodocs -y \\
        nginx \\
        gettext \\
    && microdnf update --nodocs -y \\
    && microdnf clean all \\
    && mkdir -p /opt/app-root/src /opt/app-root/etc/nginx /opt/app-root/etc/nginx.default.d /var/log/nginx /var/lib/nginx \\
    && chown -R 1001:0 /opt/app-root /var/log/nginx /var/lib/nginx \\
    && chmod -R g=u /opt/app-root /var/log/nginx /var/lib/nginx

COPY --chown=1001:0 packages/syntara-ui/nginx/nginx-base.conf /etc/nginx/nginx.conf"""

text, n_rt = re.subn(
    r'(?m)^FROM\s+registry\.access\.redhat\.com/ubi9/nginx-\S+\s*$',
    runtime_block,
    text,
)
if n_rt != 1:
    raise SystemExit(f"ERROR: expected 1 nginx runtime FROM in {p}, got {n_rt}")

if "registry.access.redhat.com" in text:
    raise SystemExit(f"ERROR: remaining registry.access.redhat.com reference in {p}")

open(p, 'w').write(text)
PY
echo "==> Applying AP logo and name debrand (${AP_SHORT_NAME} / ${AP_NAME})"
python3 "${DEBRAND_DIR}/debrand.py" "${SRC_DIR}/frontend" "${DEBRAND_DIR}/ap-icon.svg" \
    --name "${AP_NAME}" --short-name "${AP_SHORT_NAME}"
echo "==> Pinned: syntara $(cd "$SRC_DIR" && git log -1 --format='%h %ai - %s')"

[[ $PREP_ONLY -eq 1 ]] && { echo "==> --prep-only: skipping docker build"; exit 0; }

echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG}"
BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}"
    --build-arg "BRANDING=false"
    --build-arg "BUILDER_IMAGE=${BUILDER_IMAGE}"
    --build-arg "RUNTIME_IMAGE=${RUNTIME_IMAGE}"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Automation Orchestrator UI (Syntara)"
    --label "summary=Automation Orchestrator UI (Syntara)"
    --label "io.k8s.display-name=Automation Orchestrator UI"
    --label "io.k8s.description=Automation Orchestrator UI (Syntara)"
    --label "org.opencontainers.image.title=Automation Orchestrator UI"
    --label "org.opencontainers.image.description=Automation Orchestrator UI (Syntara)"
    --label "org.opencontainers.image.authors=Community"
    --label "org.opencontainers.image.vendor=Community"
    --label "org.opencontainers.image.licenses=Apache-2.0"
    --label "org.opencontainers.image.source=https://github.com/fitbeard/automation-platform"
    --label "org.opencontainers.image.version=${IMAGE_TAG}"
)
CONTEXT="${SRC_DIR}/${BUILD_CONTEXT_SUBPATH}"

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
