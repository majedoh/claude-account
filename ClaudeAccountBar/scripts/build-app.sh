#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ClaudeAccountBar"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INSTALL_APP=false

for arg in "$@"; do
    case "$arg" in
        --install)
            INSTALL_APP=true
            ;;
        -h|--help)
            echo "Usage: $0 [--install]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--install]" >&2
            exit 1
            ;;
    esac
done

cd "$ROOT_DIR"

echo "Building $APP_NAME (release, arm64)..."
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
RELEASE_BINARY="$BIN_DIR/$APP_NAME"

if [[ ! -x "$RELEASE_BINARY" ]]; then
    echo "Release binary not found at $RELEASE_BINARY" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$RELEASE_BINARY" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "Signing $APP_BUNDLE..."
codesign --force --deep --entitlements "$ROOT_DIR/ClaudeAccountBar.entitlements" -s - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Built and signed: $APP_BUNDLE"

if [[ "$INSTALL_APP" == true ]]; then
    DEST_APP="/Applications/$APP_NAME.app"
    echo "Installing to $DEST_APP..."
    rm -rf "$DEST_APP"
    ditto "$APP_BUNDLE" "$DEST_APP"
    codesign --verify --deep --strict "$DEST_APP"
    echo "Installed: $DEST_APP"
fi
