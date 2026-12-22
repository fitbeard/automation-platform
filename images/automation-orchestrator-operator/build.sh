#!/usr/bin/env bash
#
# Build the Automation Orchestrator OPERATOR image from the vendor "-source" OCI.
#
# This is a Go/Kubebuilder operator (ONE CRD: AutomationOrchestrator,
# aap.ansible.com/v1alpha1) that deploys the whole AO stack (postgres, redis,
# temporal, backend, ui, worker, backgroundWorker). There is NO public upstream
# repo for it (searched), so — like ap-gateway-operator — we extract the source
# from the "-source" OCI. UNLIKE ap-gateway-operator, its tree ships an Apache-2.0
# LICENSE, so the image is redistributable. The extracted source (which carries
# the vendor's own image LABELs) stays in the gitignored src/; only this build.sh,
# the extractor, and the CRD snapshot are committed.
#
# Build flow:
#   1. extract the Go source from the -source OCI (nested-OCI; see extractor)
#   2. assert the source carries an OSS LICENSE (publish-only-opensource gate)
#   3. snapshot the CRD to ./crds/
#   4. docker build the clone's own Containerfile (go-toolset -> ubi9-minimal)
#
# Usage:
#   ./build.sh [--push|--platform <p>|--prep-only|--no-cache]
# Env:
#   IMAGE_NAME=...                 # default: quay.io/fitbeard/automation-platform/automation-orchestrator-operator
#   OPERATOR_SOURCE_IMAGE=...      # default: the pinned 2026.8 -source
#   VERSION=... / IMAGE_TAG=...    # default: 2026.8-1793802659.0

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SCRIPT_DIR}/src"
# shellcheck source=extract-operator-source.sh
. "${SCRIPT_DIR}/extract-operator-source.sh"

OPERATOR_SOURCE_IMAGE="${OPERATOR_SOURCE_IMAGE:-registry.redhat.io/ansible-automation-platform/automation-orchestrator-rhel9-operator:2026.8-1793802659-source}"
VERSION="${VERSION:-2026.8-1793802659.0}"

PUSH=0; PREP_ONLY=0; LOCAL_PLATFORM=""; NOC_ARG=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)       PUSH=1; shift ;;
        --no-cache)   NOC_ARG="--no-cache"; shift ;;
        --prep-only)  PREP_ONLY=1; shift ;;
        --platform)   [[ $# -ge 2 ]] || { echo "ERROR: --platform requires an argument" >&2; exit 2; }; LOCAL_PLATFORM="$2"; shift 2 ;;
        --platform=*) LOCAL_PLATFORM="${1#*=}"; shift ;;
        -h|--help)    sed -n '2,32p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

IMAGE_NAME="${IMAGE_NAME:-quay.io/fitbeard/automation-platform/automation-orchestrator-operator}"
IMAGE_TAG="${IMAGE_TAG:-$VERSION}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDER_NAME="ao-multiarch"

# Community fallback component images compiled into internal/controller/constants.go
# (used if the operator runs without RELATED_IMAGE_* env vars; keep aligned with
# charts/automation-orchestrator/values.yaml).
DEFAULT_BACKEND_IMAGE="${DEFAULT_BACKEND_IMAGE:-quay.io/fitbeard/automation-platform/automation-orchestrator-backend:5d9ba6e1}"
DEFAULT_UI_IMAGE="${DEFAULT_UI_IMAGE:-quay.io/fitbeard/automation-platform/automation-orchestrator-ui:5d9ba6e1}"
DEFAULT_TEMPORAL_IMAGE="${DEFAULT_TEMPORAL_IMAGE:-quay.io/fitbeard/automation-platform/automation-orchestrator-temporal:1.25.2}"
DEFAULT_REDIS_IMAGE="${DEFAULT_REDIS_IMAGE:-quay.io/fitbeard/automation-platform/valkey:8}"
DEFAULT_EXECUTION_PLANE_IMAGE="${DEFAULT_EXECUTION_PLANE_IMAGE:-quay.io/fitbeard/automation-platform/automation-orchestrator-execution-plane:b4e41241}"

for cmd in git docker; do command -v "$cmd" &>/dev/null || { echo "ERROR: '$cmd' not in PATH" >&2; exit 1; }; done

# --- 1. extract -------------------------------------------------------------
echo "==> Extracting operator source from ${OPERATOR_SOURCE_IMAGE##*/}"
OP_SRC="$(extract_operator_source "${OPERATOR_SOURCE_IMAGE}" "${SRC_DIR}")"
echo "==> src: $(basename "$OP_SRC") ($(find "$OP_SRC" -type f | wc -l | tr -d ' ') files)"
test -f "${OP_SRC}/Containerfile" || { echo "ERROR: Containerfile missing in operator source" >&2; exit 1; }

# --- 2. LICENSE gate --------------------------------------------------------
LIC="$(find "$OP_SRC" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'COPYING*' \) 2>/dev/null | head -1)"
if [ -z "$LIC" ] || ! grep -qiE 'Apache License|Mozilla Public License|BSD |MIT License|GNU (GENERAL|LESSER) PUBLIC LICENSE' "$LIC" 2>/dev/null; then
    echo "LICENSE GATE FAIL: operator source has no recognized OSS LICENSE — refusing to build a distributable image" >&2
    exit 1
fi
echo "==> license OK: $(grep -m1 -iE 'Apache License|Mozilla Public License|BSD|MIT License|GNU' "$LIC" | sed -E 's/^ *//')"

# --- 3. snapshot CRD --------------------------------------------------------
CRDS_OUT="${SCRIPT_DIR}/crds"
echo "==> Snapshotting CRD(s) to crds/"
rm -rf "$CRDS_OUT"; mkdir -p "$CRDS_OUT"
cp "${OP_SRC}"/config/crd/bases/aap.ansible.com_*.yaml "$CRDS_OUT"/
echo "==> CRDs ($(ls "$CRDS_OUT" | wc -l | tr -d ' ')): $(ls "$CRDS_OUT" | tr '\n' ' ')"

# --- 3b. strip vendor LABEL block from extracted Containerfile --------------
echo "==> Stripping vendor LABEL block from extracted Containerfile"
python3 - "${OP_SRC}/Containerfile" <<'PY'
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

# --- 3c. replace hardcoded fallback Default*Image constants -----------------
echo "==> Setting community fallback Default*Image constants in internal/controller/constants.go"
python3 - "${OP_SRC}/internal/controller/constants.go" \
    "${DEFAULT_BACKEND_IMAGE}" \
    "${DEFAULT_UI_IMAGE}" \
    "${DEFAULT_TEMPORAL_IMAGE}" \
    "${DEFAULT_REDIS_IMAGE}" \
    "${DEFAULT_EXECUTION_PLANE_IMAGE}" <<'PY'
import re, sys
path, backend, ui, temporal, redis, ep = sys.argv[1:7]
text = open(path, encoding="utf-8").read()
targets = [
    ("DefaultBackendImage", backend),
    ("DefaultUIImage", ui),
    ("DefaultTemporalImage", temporal),
    ("DefaultRedisImage", redis),
    ("DefaultExecutionPlaneImage", ep),
]
for const, val in targets:
    text, n = re.subn(
        rf'(?m)^(\s*{const}\s*=\s*)"[^"]+"',
        rf'\1"{val}"',
        text,
    )
    if n != 1:
        raise SystemExit(f"ERROR: expected 1 match for {const} in {path}, got {n}")
open(path, "w", encoding="utf-8").write(text)
PY

if [[ $PREP_ONLY -eq 1 ]]; then echo "==> --prep-only: skipping docker build"; exit 0; fi

# --- 4. build ---------------------------------------------------------------
echo "==> Building ${IMAGE_NAME}:${IMAGE_TAG}"
BUILD_ARGS=(
    -t "${IMAGE_NAME}:${IMAGE_TAG}"
    -t "${IMAGE_NAME}:latest"
    -f "${OP_SRC}/Containerfile"
    --build-arg "CGO_ENABLED=0"
    --label "name=${IMAGE_NAME}"
    --label "version=${IMAGE_TAG}"
    --label "vendor=Community"
    --label "maintainer=Community"
    --label "url=https://github.com/fitbeard/automation-platform"
    --label "description=Automation Orchestrator Operator"
    --label "summary=Automation Orchestrator Operator"
    --label "io.k8s.display-name=Automation Orchestrator Operator"
    --label "io.k8s.description=Automation Orchestrator Operator"
    --label "org.opencontainers.image.title=Automation Orchestrator Operator"
    --label "org.opencontainers.image.description=Automation Orchestrator Operator"
    --label "org.opencontainers.image.authors=Community"
    --label "org.opencontainers.image.vendor=Community"
    --label "org.opencontainers.image.licenses=Apache-2.0"
    --label "org.opencontainers.image.source=https://github.com/fitbeard/automation-platform"
    --label "org.opencontainers.image.version=${IMAGE_TAG}"
)

if [[ $PUSH -eq 1 ]]; then
    docker buildx inspect "${BUILDER_NAME}" >/dev/null 2>&1 || docker buildx create --name "${BUILDER_NAME}" --driver docker-container --use
    docker buildx use "${BUILDER_NAME}"; docker buildx inspect --bootstrap >/dev/null
    echo "==> Multi-arch push: ${PLATFORMS}"
    docker buildx build --platform "${PLATFORMS}" --push ${NOC_ARG} "${BUILD_ARGS[@]}" "${OP_SRC}"
elif [[ -n "$LOCAL_PLATFORM" ]]; then
    echo "==> Local build (platform=${LOCAL_PLATFORM})"
    docker buildx build --platform "${LOCAL_PLATFORM}" --load ${NOC_ARG} "${BUILD_ARGS[@]}" "${OP_SRC}"
else
    echo "==> Local build (host platform)"
    docker build ${NOC_ARG} "${BUILD_ARGS[@]}" "${OP_SRC}"
    echo "==> Image: ${IMAGE_NAME}:${IMAGE_TAG}"
fi
