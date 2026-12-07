#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESTINATION="${1:?Expected staging destination}"
SIGNING_IDENTITY="${2:?Expected Developer ID Application identity}"
cd "$PROJECT_ROOT"
swift build -c release --product NiInputSourceDiagnostics --triple arm64-apple-macosx14.0
ARM_BIN="$(swift build -c release --show-bin-path --triple arm64-apple-macosx14.0)"
ARCH_STAGING="$(mktemp -d "${TMPDIR:-/tmp}/ni-diagnostic-arch.XXXXXX")"
trap 'rm -rf "$ARCH_STAGING"' EXIT
cp "$ARM_BIN/NiInputSourceDiagnostics" "$ARCH_STAGING/NiInputSourceDiagnostics-arm64"
lipo "$ARCH_STAGING/NiInputSourceDiagnostics-arm64" -verify_arch arm64
swift build -c release --product NiInputSourceDiagnostics --triple x86_64-apple-macosx14.0
INTEL_BIN="$(swift build -c release --show-bin-path --triple x86_64-apple-macosx14.0)"
cp "$INTEL_BIN/NiInputSourceDiagnostics" "$ARCH_STAGING/NiInputSourceDiagnostics-x86_64"
lipo "$ARCH_STAGING/NiInputSourceDiagnostics-x86_64" -verify_arch x86_64
mkdir -p "$DESTINATION/诊断工具"
DIAGNOSTIC_TOOL="$DESTINATION/诊断工具/NiInputSourceDiagnostics"
lipo -create "$ARCH_STAGING/NiInputSourceDiagnostics-arm64" "$ARCH_STAGING/NiInputSourceDiagnostics-x86_64" -output "$DIAGNOSTIC_TOOL"
chmod 755 "$DIAGNOSTIC_TOOL"
codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp --identifier com.bluuemp.ni.input-source-diagnostics "$DIAGNOSTIC_TOOL"
codesign --verify --strict --verbose=2 "$DIAGNOSTIC_TOOL"
lipo "$DIAGNOSTIC_TOOL" -verify_arch arm64
lipo "$DIAGNOSTIC_TOOL" -verify_arch x86_64
install -m 755 "$PROJECT_ROOT/resources/CaptureDiagnostics.command" "$DESTINATION/采集诊断日志.command"
install -m 755 "$PROJECT_ROOT/resources/ObserveInstallation.command" "$DESTINATION/记录安装过程.command"
