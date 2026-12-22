#!/usr/bin/env bash
#
# Build the Automation Orchestrator BACKEND image from public upstream source.
#
# Upstream = the public "Syntara" monorepo (Apache-2.0), github.com/syntara-
# orchestration/syntara. The backend (Python 3.12 / FastAPI + Temporal workflows
# + the agentic LLM orchestrator + a Rego/OPA authz engine) lives in backend/.
# The SAME image serves the api, worker, background-worker and seed roles (the
# operator picks the role via CMD: start-api / start-worker / start-background-
# worker / run-seed).
#
# We build from PUBLIC git pinned to the exact commit the vendor's "-source" OCI
# was built from (recovered from its Cachi2 source tarball name and verified to
# exist in the public repo) — so no vendor registry/login is needed. The clone's
# own build recipe (backend/containers/syntara/Containerfile) is used as-is: it
# already supports local non-hermetic builds (falls through to `uv sync` when no
# cachi2 prefetch is present) and builds from the anonymous access registry
# (ubi9/python-312 builder -> ubi9/ubi-minimal runtime). BRANDING defaults to
# false, i.e. upstream "Syntara" branding (no vendor overlay). The cloned source
# (which carries the vendor's own image LABELs) stays in the gitignored src/ and
# is never committed here.
#
# Usage:
#   ./build.sh                          # local build for host arch
#   ./build.sh --push                   # multi-arch buildx push
#   ./build.sh --platform linux/arm64   # single-arch local build
#   ./build.sh --prep-only              # clone src/, skip docker
#   ./build.sh --no-cache               # force fresh docker build
#
# Env overrides:
#   IMAGE_NAME=...        # default: quay.io/fitbeard/automation-platform/automation-orchestrator-backend
#   SYNTARA_SHA=...       # default: the pinned public commit
#   IMAGE_TAG=...         # default: <short-sha>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SCRIPT_DIR}/src"

# --- Upstream pin -----------------------------------------------------------
# Public commit the 2026.8 backend -source was built from (Cachi2 tarball
# syntara-<sha>.tar.gz; verified present in the public repo). Bump as upstream
# advances.
SYNTARA_URL="https://github.com/syntara-orchestration/syntara"
SYNTARA_SHA="${SYNTARA_SHA:-5d9ba6e112ae971a3552728f9801046d339a7ade}"

# --- Flags ------------------------------------------------------------------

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
        -h|--help)    sed -n '2,33p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/automation-orchestrator-backend}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"
CONTAINERFILE_SUBPATH="backend/containers/syntara/Containerfile"
BUILD_CONTEXT_SUBPATH="backend"

# --- Preflight --------------------------------------------------------------

for cmd in git docker; do
    if ! command -v "$cmd" &>/dev/null; then
        echo "ERROR: '$cmd' not in PATH" >&2; exit 1
    fi
done

# --- Wipe and re-clone ------------------------------------------------------

echo "==> Wiping ${SRC_DIR} and starting fresh"
rm -rf "$SRC_DIR"

echo "==> Cloning ${SYNTARA_URL}"
git clone --quiet "$SYNTARA_URL" "$SRC_DIR"
( cd "$SRC_DIR" && git checkout --quiet "$SYNTARA_SHA" )

SHORT_SHA="$(cd "$SRC_DIR" && git rev-parse --short=8 HEAD)"
IMAGE_TAG="${IMAGE_TAG:-$SHORT_SHA}"

test -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}" || {
    echo "ERROR: ${CONTAINERFILE_SUBPATH} missing — upstream layout changed" >&2
    exit 1
}

echo "==> Stripping vendor LABEL block from cloned Containerfile"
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
open(p, 'w').writelines(out)
PY

echo "==> Pinned: syntara $(cd "$SRC_DIR" && git log -1 --format='%h %ai - %s')"

if [[ $PREP_ONLY -eq 1 ]]; then
    echo "==> --prep-only: skipping docker build"
    exit 0
fi

# --- Build ------------------------------------------------------------------

echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG}"

BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${SRC_DIR}/${CONTAINERFILE_SUBPATH}"
    --build-arg "BRANDING=false"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Automation Orchestrator Backend (Syntara)"
    --label "summary=Automation Orchestrator Backend (Syntara)"
    --label "io.k8s.display-name=Automation Orchestrator Backend"
    --label "io.k8s.description=Automation Orchestrator Backend (Syntara)"
    --label "org.opencontainers.image.title=Automation Orchestrator Backend"
    --label "org.opencontainers.image.description=Automation Orchestrator Backend (Syntara)"
    --label "org.opencontainers.image.authors=Community"
    --label "org.opencontainers.image.vendor=Community"
    --label "org.opencontainers.image.licenses=Apache-2.0"
    --label "org.opencontainers.image.source=https://github.com/fitbeard/automation-platform"
    --label "org.opencontainers.image.version=${IMAGE_TAG}"
)

CONTEXT="${SRC_DIR}/${BUILD_CONTEXT_SUBPATH}"

if [[ $PUSH -eq 1 ]]; then
    if ! docker buildx inspect "${BUILDER_NAME}" >/dev/null 2>&1; then
        docker buildx create --name "${BUILDER_NAME}" --driver docker-container --use
    else
        docker buildx use "${BUILDER_NAME}"
    fi
    docker buildx inspect --bootstrap >/dev/null
    echo "==> Multi-arch push: ${PLATFORMS}"
    docker buildx build --platform "${PLATFORMS}" --push ${NOC_ARG} "${BUILD_ARGS[@]}" "${CONTEXT}"
else
    if [[ -n "$LOCAL_PLATFORM" ]]; then
        echo "==> Local build (platform=${LOCAL_PLATFORM})"
        docker buildx build --platform "${LOCAL_PLATFORM}" --load ${NOC_ARG} "${BUILD_ARGS[@]}" "${CONTEXT}"
    else
        echo "==> Local build (host platform)"
        docker build ${NOC_ARG} "${BUILD_ARGS[@]}" "${CONTEXT}"
    fi
    echo "==> Image: ${IMAGE_NAME}:${IMAGE_TAG}"
fi
