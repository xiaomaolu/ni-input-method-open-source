#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_ROOT="$PROJECT_ROOT/Vendor/librime"
RIME_DATA_ROOT="$PROJECT_ROOT/resources/rime"
LIBRIME_URL="https://github.com/rime/librime/releases/download/1.17.0/rime-33e7814-macOS-universal.tar.bz2"
LIBRIME_SHA256="11d8dc663c6ec06d5ccb6111ba664a9e7b631b703ac6acd07cffbac664021850"
PINYIN_COMMIT="0c6861ef7420ee780270ca6d993d18d4101049d0"
BOOTSTRAP_VERSION="librime-1.17.0+pinyin-simp-$PINYIN_COMMIT"
MARKER_PATH="$VENDOR_ROOT/.aiime-bootstrap-version"

if [[ -f "$MARKER_PATH" ]] \
    && [[ "$(<"$MARKER_PATH")" == "$BOOTSTRAP_VERSION" ]] \
    && [[ -f "$VENDOR_ROOT/lib/librime.1.17.0.dylib" ]] \
    && [[ -f "$VENDOR_ROOT/include/rime_api.h" ]] \
    && [[ -f "$RIME_DATA_ROOT/pinyin_simp.dict.yaml" ]]; then
    echo "librime and pinyin data are already bootstrapped"
    exit 0
fi

BOOTSTRAP_ROOT="$(mktemp -d /tmp/aiime-bootstrap.XXXXXX)"
ARCHIVE_PATH="$BOOTSTRAP_ROOT/librime.tar.bz2"
EXTRACT_ROOT="$BOOTSTRAP_ROOT/extracted"

mkdir -p "$EXTRACT_ROOT" "$VENDOR_ROOT" "$RIME_DATA_ROOT"

curl -fL "$LIBRIME_URL" -o "$ARCHIVE_PATH"
actual_sha256="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{ print $1 }')"
if [[ "$actual_sha256" != "$LIBRIME_SHA256" ]]; then
    echo "librime checksum mismatch: $actual_sha256" >&2
    exit 1
fi

tar -xjf "$ARCHIVE_PATH" -C "$EXTRACT_ROOT"
/usr/bin/rsync -a --delete "$EXTRACT_ROOT/dist/" "$VENDOR_ROOT/"

curl -fsSL \
    "https://raw.githubusercontent.com/rime/librime/1.17.0/LICENSE" \
    -o "$VENDOR_ROOT/LICENSE"
curl -fsSL \
    "https://raw.githubusercontent.com/rime/rime-pinyin-simp/$PINYIN_COMMIT/pinyin_simp.dict.yaml" \
    -o "$RIME_DATA_ROOT/pinyin_simp.dict.yaml"
curl -fsSL \
    "https://raw.githubusercontent.com/rime/rime-pinyin-simp/$PINYIN_COMMIT/LICENSE" \
    -o "$RIME_DATA_ROOT/LICENSE.pinyin-simp"
printf '%s\n' "$BOOTSTRAP_VERSION" > "$MARKER_PATH"

echo "Bootstrapped librime 1.17.0 and pinyin-simp $PINYIN_COMMIT"
