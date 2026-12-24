#!/usr/bin/env bash
#
# extract-operator-source.sh — pull the Go operator source tree out of the
# Automation Orchestrator operator "-source" OCI.
#
# Unlike the app "-source" images (Cachi2 extra_src_dir with a <repo>-<sha>.tar.gz),
# the operator "-source" is a NESTED-OCI "source container": each layer is a
# gzipped tar that contains ./blobs/sha256/<hash> entries, which are themselves
# either base-OS SRPMs or a Cachi2 tarball of the operator's OWN code,
# automation-orchestrator-operator-<sha>.tar.gz. There is NO public upstream repo
# for this operator, so the "-source" is the only source channel — but the tree
# ships an Apache-2.0 LICENSE, so the resulting image is redistributable.
#
# extract_operator_source <image> <workdir>  ->  echoes the extracted source root
extract_operator_source() {
    local image="$1" work="$2"
    rm -rf "$work"; mkdir -p "$work/layers" "$work/out"

    if ! docker image inspect "$image" >/dev/null 2>&1; then
        echo "==> fetching operator -source (login to registry.redhat.io required first): $image" >&2
        docker pull "$image" >&2 || { echo "ERROR: could not fetch $image (needs registry.redhat.io auth)" >&2; return 1; }
    fi

    docker save "$image" -o "$work/img.tar"
    tar -xf "$work/img.tar" -C "$work/layers"

    local B tmp ib inner root
    for B in "$work"/layers/blobs/sha256/*; do
        [ -f "$B" ] || continue
        tmp=$(mktemp -d)
        tar -xzf "$B" -C "$tmp" 2>/dev/null || tar -xf "$B" -C "$tmp" 2>/dev/null || { rm -rf "$tmp"; continue; }
        for ib in "$tmp"/extra_src_dir/extra-src-*.tar "$tmp"/blobs/sha256/*; do
            [ -f "$ib" ] || continue
            if tar -tf "$ib" 2>/dev/null | grep -q 'automation-orchestrator-operator-.*\.tar\.gz'; then
                inner=$(tar -tf "$ib" | grep 'automation-orchestrator-operator-.*\.tar\.gz' | head -1)
                tar -xf "$ib" -C "$tmp" "$inner" 2>/dev/null
                tar -xzf "$tmp/$inner" -C "$work/out" 2>/dev/null
                rm -rf "$tmp"
                root=$(find "$work/out" -maxdepth 1 -mindepth 1 -type d | head -1)
                [ -n "$root" ] || { echo "ERROR: empty operator source after extraction" >&2; return 1; }
                echo "$root"; return 0
            fi
        done
        rm -rf "$tmp"
    done
    echo "ERROR: automation-orchestrator-operator-<sha>.tar.gz not found in $image" >&2
    return 1
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    extract_operator_source "$@"
fi
