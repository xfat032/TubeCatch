#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="TubeCatch"
BUNDLE_ID="com.local.TubeCatch"
MIN_SYSTEM_VERSION="14.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_VERSION="$(awk -F'：' '/^- macOS：/ { print $2; exit }' "$ROOT_DIR/VERSION.md")"
if [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  printf '无法从 VERSION.md 读取 macOS 版本号：%s\n' "$APP_VERSION" >&2
  exit 1
fi
APP_BUILD="$(date +%Y%m%d%H%M)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
APP_ICON_SCRIPT="$ROOT_DIR/script/generate_app_icon.py"
XCASSETS_DIR="$ROOT_DIR/Assets.xcassets"
BUNDLED_BINARIES_DIR="$ROOT_DIR/Resources/Binaries"

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

cd "$ROOT_DIR"
"$APP_ICON_SCRIPT"
swift build
BUILD_DIR="$(swift build --show-bin-path)"
BUILD_BINARY="$BUILD_DIR/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

if [[ -f "$BUNDLED_BINARIES_DIR/ffmpeg" ]]; then
  mkdir -p "$APP_RESOURCES/Binaries"
  cp "$BUNDLED_BINARIES_DIR/ffmpeg" "$APP_RESOURCES/Binaries/ffmpeg"
  chmod +x "$APP_RESOURCES/Binaries/ffmpeg"
fi

if [[ -f "$BUNDLED_BINARIES_DIR/yt-dlp" ]]; then
  mkdir -p "$APP_RESOURCES/Binaries"
  cp "$BUNDLED_BINARIES_DIR/yt-dlp" "$APP_RESOURCES/Binaries/yt-dlp"
  chmod +x "$APP_RESOURCES/Binaries/yt-dlp"
fi

if [[ -f "$BUNDLED_BINARIES_DIR/FFMPEG_LICENSE.txt" ]]; then
  mkdir -p "$APP_RESOURCES/Binaries"
  cp "$BUNDLED_BINARIES_DIR/FFMPEG_LICENSE.txt" "$APP_RESOURCES/Binaries/FFMPEG_LICENSE.txt"
fi

while IFS= read -r resource_item; do
  cp -R "$resource_item" "$APP_RESOURCES/"
done < <(find "$BUILD_DIR" -maxdepth 1 \( -name '*.bundle' -o -name '*.resources' \) -print)

xcrun actool \
  --compile "$APP_RESOURCES" \
  --platform macosx \
  --minimum-deployment-target "$MIN_SYSTEM_VERSION" \
  --app-icon AppIcon \
  --output-partial-info-plist "$APP_CONTENTS/AppIconInfo.plist" \
  "$XCASSETS_DIR" >/dev/null

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
