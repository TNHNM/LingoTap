#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="LingoTap"
EXECUTABLE_TARGET="TranslatorTypeApp"
BUNDLE_ID="com.translatortype.app"
APP_VERSION="0.1.0"
BUILD_NUMBER="1"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

usage() {
    cat <<EOF
Usage: $0 [--debug|--release] [--install] [--dmg]

Options:
  --release    Build release configuration (default)
  --debug      Build debug configuration
  --install    Install signed app bundle to /Applications/${APP_NAME}.app
  --dmg        Create drag-to-Applications disk image at build/${APP_NAME}.dmg
  -h, --help   Show this help message
EOF
}

CONFIG="release"
DO_INSTALL="false"
DO_DMG="false"

for arg in "$@"; do
    case "$arg" in
        --debug)
            CONFIG="debug"
            ;;
        --release)
            CONFIG="release"
            ;;
        --install)
            DO_INSTALL="true"
            ;;
        --dmg)
            DO_DMG="true"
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

TMP_WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/translatortype-build.XXXXXX")"
cleanup() {
    if [[ -n "$TMP_WORK_DIR" && -d "$TMP_WORK_DIR" ]]; then
        rm -rf "$TMP_WORK_DIR"
    fi
}
trap cleanup EXIT

echo "==> Building ${EXECUTABLE_TARGET} (${CONFIG})..."
SWIFT_FLAGS=()
if [[ -n "${SWIFT_BUILD_EXTRA_FLAGS:-}" ]]; then
    read -r -a SWIFT_FLAGS <<< "$SWIFT_BUILD_EXTRA_FLAGS"
fi
swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c "$CONFIG" --product "$EXECUTABLE_TARGET"

BIN_DIR="$(swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c "$CONFIG" --show-bin-path)"
BUILT_BINARY="$BIN_DIR/$EXECUTABLE_TARGET"

if [[ ! -x "$BUILT_BINARY" ]]; then
    echo "Error: Built executable not found at $BUILT_BINARY" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BUILT_BINARY" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

echo "==> Generating AppIcon.icns..."
TMP_ICONSET="$TMP_WORK_DIR/AppIcon.iconset"
swift scripts/generate-icon.swift "$TMP_ICONSET"
iconutil -c icns "$TMP_ICONSET" -o "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

DEFAULT_SIGN_IDENTITY="TranslatorType Local Dev"
if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$CODESIGN_IDENTITY"
    echo "==> Signing ${APP_BUNDLE} with configured identity: ${SIGN_IDENTITY}..."
elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$DEFAULT_SIGN_IDENTITY"; then
    SIGN_IDENTITY="$DEFAULT_SIGN_IDENTITY"
    echo "==> Signing ${APP_BUNDLE} with ${SIGN_IDENTITY}..."
else
    SIGN_IDENTITY="-"
    echo "==> Ad-hoc signing ${APP_BUNDLE}..."
    echo "    Tip: Run ./scripts/setup-signing-cert.sh once so macOS TCC permissions persist across rebuilds."
fi

codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "==> Verifying code signature..."
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$DO_INSTALL" == "true" ]]; then
    INSTALL_APP="/Applications/${APP_NAME}.app"
    LEGACY_INSTALL_APP="/Applications/TranslatorType.app"
    if [[ "$LEGACY_INSTALL_APP" != "$INSTALL_APP" && -e "$LEGACY_INSTALL_APP" ]]; then
        echo "==> Removing legacy ${LEGACY_INSTALL_APP}..."
        rm -rf "$LEGACY_INSTALL_APP"
    fi
    echo "==> Installing to ${INSTALL_APP}..."
    rm -rf "$INSTALL_APP"
    ditto "$APP_BUNDLE" "$INSTALL_APP"
    echo "==> Verifying installed code signature..."
    codesign --verify --deep --strict "$INSTALL_APP"
fi

if [[ "$DO_DMG" == "true" ]]; then
    DMG_PATH="$BUILD_DIR/${APP_NAME}.dmg"
    TMP_DMG_DIR="$TMP_WORK_DIR/dmg"
    echo "==> Creating disk image ${DMG_PATH}..."
    rm -rf "$TMP_DMG_DIR" "$DMG_PATH"
    mkdir -p "$TMP_DMG_DIR"
    ditto "$APP_BUNDLE" "$TMP_DMG_DIR/${APP_NAME}.app"
    ln -s /Applications "$TMP_DMG_DIR/Applications"
    hdiutil create -volname "${APP_NAME}" -srcfolder "$TMP_DMG_DIR" -ov -format UDZO "$DMG_PATH"
fi

if [[ "$DO_INSTALL" == "true" ]]; then
    echo "==> Removing local ${APP_BUNDLE} to avoid duplicate app indexing..."
    rm -rf "$APP_BUNDLE"
fi

if [[ "$DO_INSTALL" == "true" ]]; then
    echo "==> Done: /Applications/${APP_NAME}.app"
else
    echo "==> Done: ${APP_BUNDLE}"
fi
if [[ "$DO_DMG" == "true" ]]; then
    echo "    DMG:       ${BUILD_DIR}/${APP_NAME}.dmg"
fi
