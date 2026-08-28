#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_ROOT="$PROJECT_ROOT/Vendor/librime"
RIME_DATA_ROOT="$PROJECT_ROOT/resources/rime"
LIBRIME_URL="https://github.com/rime/librime/releases/download/1.17.0/rime-33e7814-macOS-universal.tar.bz2"
LIBRIME_SHA256="11d8dc663c6ec06d5ccb6111ba664a9e7b631b703ac6acd07cffbac664021850"
PINYIN_COMMIT="0c6861ef7420ee780270ca6d993d18d4101049d0"
PINYIN_SHA256="e341598343a0f0f2035bb1aafc34a7f3bb7887deeecb3f60796262aaa2983e6b"
ESSAY_COMMIT="dc06d4c96ae72ad46b29e3aa824a5d1e8f721fd0"
ESSAY_SHA256="93fc191743fc2b9b454a5cee0dde102afef1a566f4e7b32289f82580e4d8f3ac"
MODERN_COMMIT="10cba04177199845ce9c3fd4abc190947db39052"
MODERN_SOURCE_SHA256="843dc975ef554d19917ec8d8b3fa4eea46d4d2536c014b97d74934fa5fd61786"
BOOTSTRAP_VERSION="librime-1.17.0+pinyin-$PINYIN_COMMIT+essay-$ESSAY_COMMIT+modern-$MODERN_COMMIT"
MARKER_PATH="$VENDOR_ROOT/.aiime-bootstrap-version"

if [[ -f "$MARKER_PATH" ]] \
    && [[ "$(<"$MARKER_PATH")" == "$BOOTSTRAP_VERSION" ]] \
    && [[ -f "$VENDOR_ROOT/lib/librime.1.17.0.dylib" ]] \
    && [[ -f "$VENDOR_ROOT/include/rime_api.h" ]] \
    && [[ -f "$RIME_DATA_ROOT/pinyin_simp.dict.yaml" ]] \
    && [[ -f "$RIME_DATA_ROOT/ni_modern.dict.yaml" ]] \
    && [[ -f "$RIME_DATA_ROOT/essay-zh-hans.txt" ]]; then
    echo "librime and Ni language data are already bootstrapped"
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
actual_pinyin_sha256="$(shasum -a 256 "$RIME_DATA_ROOT/pinyin_simp.dict.yaml" \
    | awk '{ print $1 }')"
if [[ "$actual_pinyin_sha256" != "$PINYIN_SHA256" ]]; then
    echo "pinyin-simp checksum mismatch: $actual_pinyin_sha256" >&2
    exit 1
fi
python3 "$PROJECT_ROOT/script/normalize_pinyin_simp.py" \
    "$RIME_DATA_ROOT/pinyin_simp.dict.yaml"
curl -fsSL \
    "https://raw.githubusercontent.com/rime/rime-pinyin-simp/$PINYIN_COMMIT/LICENSE" \
    -o "$RIME_DATA_ROOT/LICENSE.pinyin-simp"
ESSAY_SOURCE_PATH="$BOOTSTRAP_ROOT/essay-zh-hans.txt"
curl -fsSL \
    "https://raw.githubusercontent.com/rime/rime-essay-simp/$ESSAY_COMMIT/essay-zh-hans.txt" \
    -o "$ESSAY_SOURCE_PATH"
actual_essay_sha256="$(shasum -a 256 "$ESSAY_SOURCE_PATH" \
    | awk '{ print $1 }')"
if [[ "$actual_essay_sha256" != "$ESSAY_SHA256" ]]; then
    echo "essay-zh-hans checksum mismatch: $actual_essay_sha256" >&2
    exit 1
fi
python3 "$PROJECT_ROOT/script/update_essay_vocabulary.py" \
    --source "$ESSAY_SOURCE_PATH" \
    --pinyin-dictionary "$RIME_DATA_ROOT/pinyin_simp.dict.yaml"
curl -fsSL \
    "https://raw.githubusercontent.com/rime/rime-essay-simp/$ESSAY_COMMIT/LICENSE" \
    -o "$RIME_DATA_ROOT/LICENSE.essay-simp-LGPL-3.0"

MODERN_SOURCE_PATH="$BOOTSTRAP_ROOT/jichu.dict.yaml"
curl -fsSL \
    "https://raw.githubusercontent.com/amzxyz/RIME-LMDG/$MODERN_COMMIT/dicts/jichu.dict.yaml" \
    -o "$MODERN_SOURCE_PATH"
actual_modern_sha256="$(shasum -a 256 "$MODERN_SOURCE_PATH" \
    | awk '{ print $1 }')"
if [[ "$actual_modern_sha256" != "$MODERN_SOURCE_SHA256" ]]; then
    echo "modern dictionary checksum mismatch: $actual_modern_sha256" >&2
    exit 1
fi
python3 "$PROJECT_ROOT/script/update_modern_dictionary.py" \
    --source "$MODERN_SOURCE_PATH"
curl -fsSL \
    "https://raw.githubusercontent.com/amzxyz/RIME-LMDG/$MODERN_COMMIT/LICENSE" \
    -o "$RIME_DATA_ROOT/LICENSE.ni-modern-CC-BY-4.0"
printf '%s\n' "$BOOTSTRAP_VERSION" > "$MARKER_PATH"

echo "Bootstrapped librime 1.17.0 and Ni language data"
