#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

MODE="${1:-}"
if [[ -z "$MODE" ]]; then
    echo "Usage: $0 <test|app-native|app-universal>" >&2
    exit 1
fi

SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
MACOS_TARGET="12.0"

build_modules_for_arch() {
    local arch="$1"
    local config="$2" # debug or release
    local opt_flag="-Onone"
    if [[ "$config" == "release" ]]; then
        opt_flag="-O"
    fi

    local out_dir=".build/clt/${config}/${arch}"
    mkdir -p "$out_dir"

    echo "  -> Compiling SonyMDRProtocol ($arch, $config)..."
    swiftc -sdk "$SDK_PATH" -target "${arch}-apple-macos${MACOS_TARGET}" \
        "$opt_flag" -parse-as-library -whole-module-optimization \
        -module-name SonyMDRProtocol \
        -emit-module -emit-module-path "$out_dir/SonyMDRProtocol.swiftmodule" \
        -emit-object -o "$out_dir/SonyMDRProtocol.o" \
        Sources/SonyMDRProtocol/*.swift

    echo "  -> Compiling SonyANCCore ($arch, $config)..."
    swiftc -sdk "$SDK_PATH" -target "${arch}-apple-macos${MACOS_TARGET}" \
        "$opt_flag" -parse-as-library -whole-module-optimization \
        -module-name SonyANCCore \
        -I "$out_dir" \
        -emit-module -emit-module-path "$out_dir/SonyANCCore.swiftmodule" \
        -emit-object -o "$out_dir/SonyANCCore.o" \
        Sources/SonyANCCore/*/*.swift
}

build_app_for_arch() {
    local arch="$1"
    local out_dir=".build/clt/release/${arch}"

    build_modules_for_arch "$arch" "release"

    echo "  -> Compiling SonyANC ($arch, release)..."
    swiftc -sdk "$SDK_PATH" -target "${arch}-apple-macos${MACOS_TARGET}" \
        -O -whole-module-optimization \
        -module-name SonyANC \
        -I "$out_dir" \
        -emit-object -o "$out_dir/SonyANC.o" \
        Sources/SonyANC/*.swift \
        Sources/SonyANC/App/*.swift \
        Sources/SonyANC/UI/*.swift \
        Sources/SonyANC/UI/*/*.swift

    echo "  -> Linking SonyANC ($arch, release)..."
    swiftc -sdk "$SDK_PATH" -target "${arch}-apple-macos${MACOS_TARGET}" \
        "$out_dir/SonyANC.o" \
        "$out_dir/SonyANCCore.o" \
        "$out_dir/SonyMDRProtocol.o" \
        -framework Cocoa \
        -framework SwiftUI \
        -framework Carbon \
        -framework IOBluetooth \
        -framework IOKit \
        -framework ServiceManagement \
        -o "$out_dir/SonyANC"
}

HOST_ARCH="$(uname -m)"

case "$MODE" in
    test)
        OUT_DIR=".build/clt/debug/${HOST_ARCH}"
        build_modules_for_arch "$HOST_ARCH" "debug"
        echo "  -> Compiling & Linking SonyANCTestRunner ($HOST_ARCH, debug)..."
        swiftc -sdk "$SDK_PATH" -target "${HOST_ARCH}-apple-macos${MACOS_TARGET}" \
            -Onone \
            -I "$OUT_DIR" \
            Tests/SonyANCTestRunner/main.swift \
            "$OUT_DIR/SonyANCCore.o" \
            "$OUT_DIR/SonyMDRProtocol.o" \
            -framework Foundation \
            -framework AppKit \
            -framework IOBluetooth \
            -framework IOKit \
            -framework ServiceManagement \
            -o "$OUT_DIR/SonyANCTestRunner"
        "$OUT_DIR/SonyANCTestRunner"
        ;;
    app-native)
        build_app_for_arch "$HOST_ARCH"
        ;;
    app-universal)
        build_app_for_arch "arm64"
        build_app_for_arch "x86_64"
        mkdir -p ".build/clt/release"
        lipo -create \
            ".build/clt/release/arm64/SonyANC" \
            ".build/clt/release/x86_64/SonyANC" \
            -output ".build/clt/release/SonyANC-universal"
        ;;
    *)
        echo "Unknown mode: $MODE" >&2
        exit 1
        ;;
esac
