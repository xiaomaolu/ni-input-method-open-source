#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE="$PROJECT_ROOT/.build/opus-runtime"
mkdir -p "$CACHE/download" "$CACHE/bin"
fetch() {
    local name="$1" url="$2" digest="$3"
    local target="$CACHE/download/$name"
    if [[ ! -f "$target" ]]; then
        curl -fL --retry 3 --connect-timeout 15 --max-time 300 "$url" -o "$target.partial"
        [[ "$(shasum -a 256 "$target.partial" | awk '{print $1}')" == "$digest" ]]
        mv "$target.partial" "$target"
    fi
    [[ "$(shasum -a 256 "$target" | awk '{print $1}')" == "$digest" ]]
}
fetch onnxruntime.tgz 'https://github.com/microsoft/onnxruntime/releases/download/v1.32.0/onnxruntime-osx-arm64-1.32.0.tgz' 8ddca23f532b9d4fbb279ba9b08dab6c0ac94fdc9aec2eb44a1db7049216c043
fetch sentencepiece-0.2.0.tar.gz 'https://github.com/google/sentencepiece/archive/refs/tags/v0.2.0.tar.gz' 9970f0a0afee1648890293321665e5b2efa04eaec9f1671fcf8048f456f5bb86
fetch httplib.h 'https://raw.githubusercontent.com/yhirose/cpp-httplib/v0.18.7/httplib.h' 4770f8ea3d3fcd27b0b713c783d9b53bce3baddbd5adad13714011df96142526
fetch json.hpp 'https://raw.githubusercontent.com/nlohmann/json/v3.12.0/single_include/nlohmann/json.hpp' aaf127c04cb31c406e5b04a63f1ae89369fccde6d8fa7cdda1ed4f32dfc5de63
if [[ ! -f "$CACHE/ort/include/onnxruntime_cxx_api.h" ]]; then
    mkdir -p "$CACHE/ort"
    tar -xzf "$CACHE/download/onnxruntime.tgz" -C "$CACHE/ort" --strip-components 1
fi
if [[ ! -f "$CACHE/spm020/src/sentencepiece_processor.h" ]]; then
    mkdir -p "$CACHE/spm020"
    tar -xzf "$CACHE/download/sentencepiece-0.2.0.tar.gz" -C "$CACHE/spm020" --strip-components 1
fi
if [[ ! -f "$CACHE/spm020-build/src/libsentencepiece.a" ]]; then
    if command -v cmake >/dev/null 2>&1; then
        NI_CMAKE="$(command -v cmake)"
    else
        if [[ ! -x "$PROJECT_ROOT/.build/opus-tools/bin/cmake" ]]; then
            python3 -m venv "$PROJECT_ROOT/.build/opus-tools"
            "$PROJECT_ROOT/.build/opus-tools/bin/pip" install 'cmake==4.4.5'
        fi
        NI_CMAKE="$PROJECT_ROOT/.build/opus-tools/bin/cmake"
    fi
    "$NI_CMAKE" -S "$CACHE/spm020" -B "$CACHE/spm020-build" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DSPM_ENABLE_SHARED=OFF -DSPM_ENABLE_TCMALLOC=OFF -DSPM_BUILD_TEST=OFF \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
    "$NI_CMAKE" --build "$CACHE/spm020-build" --target sentencepiece-static -j 6
fi
xcrun clang++ -std=c++17 -O2 -arch arm64 -mmacosx-version-min=14.0 \
    -I "$CACHE/ort/include" -I "$CACHE/spm020/src" -I "$CACHE/download" \
    "$PROJECT_ROOT/Sources/NiOpusRuntime/main.cpp" "$CACHE/spm020-build/src/libsentencepiece.a" \
    -L "$CACHE/ort/lib" -lonnxruntime -Wl,-rpath,@loader_path -o "$CACHE/bin/NiOpusRuntime"
cp "$CACHE/ort/lib/libonnxruntime.1.32.0.dylib" "$CACHE/bin/"
ln -sf libonnxruntime.1.32.0.dylib "$CACHE/bin/libonnxruntime.1.dylib"
ln -sf libonnxruntime.1.32.0.dylib "$CACHE/bin/libonnxruntime.dylib"
printf '%s\n' 'OPUS native runtime ready'
