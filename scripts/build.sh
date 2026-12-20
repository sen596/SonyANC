#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

UNIVERSAL=false
if [[ "${1:-}" == "--universal" ]]; then
    UNIVERSAL=true
fi

APP_NAME="SonyANC.app"
ASSET_PNG="Resources/Assets/wh1000xm4.png"
INFO_PLIST="Resources/Info.plist"
ICON_TMP_DIR=".build/icon_tmp"
ICONSET_DIR="$ICON_TMP_DIR/AppIcon.iconset"
ICNS_PATH="$ICON_TMP_DIR/AppIcon.icns"

echo "=== Building SonyANC Binary ==="
if [[ "${FORCE_CLT_BUILD:-0}" != "1" ]] && xcrun --sdk macosx --show-sdk-platform-path >/dev/null 2>&1; then
    if [[ "$UNIVERSAL" == true ]]; then
        echo "Target: Universal (arm64 + x86_64) via SwiftPM"
        swift build -c release --arch arm64 --arch x86_64
        BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
    else
        HOST_ARCH="$(uname -m)"
        echo "Target: Native ($HOST_ARCH) via SwiftPM"
        swift build -c release
        BIN_DIR="$(swift build -c release --show-bin-path)"
    fi
    BUILT_BINARY="$BIN_DIR/SonyANC"
else
    if [[ "$UNIVERSAL" == true ]]; then
        echo "Target: Universal (arm64 + x86_64) via modular swiftc (CLT)"
        "$REPO_ROOT/scripts/clt_build.sh" app-universal
        BUILT_BINARY=".build/clt/release/SonyANC-universal"
    else
        HOST_ARCH="$(uname -m)"
        echo "Target: Native ($HOST_ARCH) via modular swiftc (CLT)"
        "$REPO_ROOT/scripts/clt_build.sh" app-native
        BUILT_BINARY=".build/clt/release/${HOST_ARCH}/SonyANC"
    fi
fi

if [[ ! -f "$BUILT_BINARY" ]]; then
    echo "Error: Built executable not found at $BUILT_BINARY" >&2
    exit 1
fi

echo "=== Generating macOS AppIcon.icns ==="
rm -rf "$ICON_TMP_DIR"
mkdir -p "$ICONSET_DIR"

if [[ -f "$ASSET_PNG" ]]; then
    sips -z 16 16     "$ASSET_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null 2>&1
    sips -z 32 32     "$ASSET_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null 2>&1
    sips -z 32 32     "$ASSET_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null 2>&1
    sips -z 64 64     "$ASSET_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null 2>&1
    sips -z 128 128   "$ASSET_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null 2>&1
    sips -z 256 256   "$ASSET_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null 2>&1
    sips -z 256 256   "$ASSET_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null 2>&1
    sips -z 512 512   "$ASSET_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null 2>&1
    sips -z 512 512   "$ASSET_PNG" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null 2>&1
    sips -z 1024 1024 "$ASSET_PNG" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null 2>&1
    iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
fi

echo "=== Assembling $APP_NAME Bundle ==="
rm -rf "$APP_NAME"
mkdir -p "$APP_NAME/Contents/MacOS"
mkdir -p "$APP_NAME/Contents/Resources"

cp "$BUILT_BINARY" "$APP_NAME/Contents/MacOS/SonyANC"
chmod +x "$APP_NAME/Contents/MacOS/SonyANC"
cp "$INFO_PLIST" "$APP_NAME/Contents/Info.plist"

for png in Resources/Assets/*.png; do
    if [[ -f "$png" ]]; then
        cp "$png" "$APP_NAME/Contents/Resources/"
    fi
done

if [[ -f "$ICNS_PATH" ]]; then
    cp "$ICNS_PATH" "$APP_NAME/Contents/Resources/AppIcon.icns"
fi

rm -rf "$ICON_TMP_DIR"

echo "=== Signing $APP_NAME ==="
xattr -cr "$APP_NAME"
codesign -s - --force --deep "$APP_NAME"
touch "$APP_NAME"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_NAME" 2>/dev/null || true

echo "=== Build Complete: $APP_NAME ==="
