#!/usr/bin/env bash
set -euo pipefail

# Build-time dependency only. End users download model data, never executables.
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNTIME_VERSION="b12405"
RUNTIME_SHA256="12511acba0e0e77ee717c07d1643992e3dd2bed5ee79c40817280b33f90760fe"
RUNTIME_CACHE="$PROJECT_ROOT/.build/ni-local-runtime"
RUNTIME_ARCHIVE="$RUNTIME_CACHE/download/llama-$RUNTIME_VERSION-bin-macos-arm64.tar.gz"
RUNTIME_OUTPUT="$RUNTIME_CACHE/$RUNTIME_VERSION"
mkdir -p "$RUNTIME_CACHE/download"
if [[ ! -f "$RUNTIME_ARCHIVE" ]]; then
    curl -fL --retry 3 --connect-timeout 15 --max-time 240 \
        "https://github.com/ggml-org/llama.cpp/releases/download/$RUNTIME_VERSION/llama-$RUNTIME_VERSION-bin-macos-arm64.tar.gz" \
        -o "$RUNTIME_ARCHIVE.partial"
    [[ "$(shasum -a 256 "$RUNTIME_ARCHIVE.partial" | awk '{print $1}')" == "$RUNTIME_SHA256" ]]
    mv "$RUNTIME_ARCHIVE.partial" "$RUNTIME_ARCHIVE"
fi
[[ "$(shasum -a 256 "$RUNTIME_ARCHIVE" | awk '{print $1}')" == "$RUNTIME_SHA256" ]]
mkdir -p "$RUNTIME_OUTPUT"
tar -xzf "$RUNTIME_ARCHIVE" -C "$RUNTIME_OUTPUT" --strip-components 1
test -x "$RUNTIME_OUTPUT/llama-server"
test -f "$RUNTIME_OUTPUT/LICENSE"
printf '%s\n' "Local runtime ready: $RUNTIME_VERSION"
