#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ClaudeAccountBar"
APP_LABEL="com.claudeaccountbar.app"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

INSTALL_APP=false
BUILD_DMG=false
INSTALL_LAUNCH_AGENT=true
OPEN_AFTER_INSTALL=true

usage() {
    cat <<EOF
Usage: $0 [--install] [--dmg] [--no-launch-agent] [--no-open] [-h|--help]

Options:
  --install          Install $APP_NAME.app into /Applications and configure LaunchAgent
  --dmg              Create dist/$APP_NAME.dmg with Applications drag-install link
  --no-launch-agent  Skip writing ~/Library/LaunchAgents/$APP_LABEL.plist when installing
  --no-open          Skip launching /Applications/$APP_NAME.app after installing
  -h, --help         Show this help message
EOF
}

for arg in "$@"; do
    case "$arg" in
        --install)
            INSTALL_APP=true
            ;;
        --dmg)
            BUILD_DMG=true
            ;;
        --no-launch-agent)
            INSTALL_LAUNCH_AGENT=false
            ;;
        --no-open)
            OPEN_AFTER_INSTALL=false
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            usage >&2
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

echo "Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "Signing $APP_BUNDLE..."
codesign --force --deep -s - --entitlements "$ROOT_DIR/ClaudeAccountBar.entitlements" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Built and signed: $APP_BUNDLE"

if [[ "$BUILD_DMG" == true ]]; then
    mkdir -p "$DIST_DIR"
    DMG_PATH="$DIST_DIR/$APP_NAME.dmg"
    DMG_STAGE="$(mktemp -d "/tmp/${APP_NAME}-dmg.XXXXXX")"
    trap 'rm -rf "$DMG_STAGE"' EXIT

    echo "Staging DMG contents..."
    ditto "$APP_BUNDLE" "$DMG_STAGE/$APP_NAME.app"
    ln -s /Applications "$DMG_STAGE/Applications"

    rm -f "$DMG_PATH"
    echo "Creating $DMG_PATH..."
    hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
    rm -rf "$DMG_STAGE"
    trap - EXIT
    echo "Created DMG: $DMG_PATH"
fi

if [[ "$INSTALL_APP" == true ]]; then
    DEST_APP="/Applications/$APP_NAME.app"
    DEST_BINARY="$DEST_APP/Contents/MacOS/$APP_NAME"

    echo "Stopping any running $APP_NAME instances..."
    launchctl bootout "gui/$(id -u)/$APP_LABEL" 2>/dev/null || true
    pkill -x "$APP_NAME" 2>/dev/null || true

    for _ in $(seq 1 20); do
        if ! pgrep -x "$APP_NAME" >/dev/null 2>&1; then
            break
        fi
        sleep 0.1
    done

    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        pkill -9 -x "$APP_NAME" 2>/dev/null || true
        sleep 0.2
    fi

    echo "Installing to $DEST_APP..."
    rm -rf "$DEST_APP"
    ditto "$APP_BUNDLE" "$DEST_APP"
    codesign --verify --deep --strict "$DEST_APP"
    echo "Installed: $DEST_APP"

    LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$LSREGISTER" ]]; then
        "$LSREGISTER" -f "$DEST_APP" || true
    fi

    if [[ "$INSTALL_LAUNCH_AGENT" == true ]]; then
        LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
        LAUNCH_AGENT_PLIST="$LAUNCH_AGENTS_DIR/$APP_LABEL.plist"
        mkdir -p "$LAUNCH_AGENTS_DIR"

        cat > "$LAUNCH_AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>Label</key>
	<string>$APP_LABEL</string>
	<key>LimitLoadToSessionType</key>
	<string>Aqua</string>
	<key>ProcessType</key>
	<string>Interactive</string>
	<key>ProgramArguments</key>
	<array>
		<string>$DEST_BINARY</string>
		<string>--launched-at-login</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
EOF
        plutil -lint "$LAUNCH_AGENT_PLIST"
        echo "Configured LaunchAgent: $LAUNCH_AGENT_PLIST"
    fi

    if [[ "$OPEN_AFTER_INSTALL" == true ]]; then
        echo "Launching $DEST_APP..."
        open -a "$DEST_APP" --args --launched-at-login
    fi
fi
