#!/usr/bin/env bash
set -euo pipefail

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
PACKAGE_WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${APP_NAME}Package.XXXXXX")"
APP_BUNDLE="$PACKAGE_WORK_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
DMG_ROOT="$PACKAGE_WORK_DIR/dmg-root"
DMG_PATH="$DIST_DIR/$APP_NAME.dmg"
XCASSETS_DIR="$ROOT_DIR/Assets.xcassets"
BUNDLED_BINARIES_DIR="$ROOT_DIR/Resources/Binaries"

cd "$ROOT_DIR"
mkdir -p "$DIST_DIR"

cleanup_package_work_dir() {
  rm -rf "$PACKAGE_WORK_DIR"
}
trap cleanup_package_work_dir EXIT

"$ROOT_DIR/script/generate_app_icon.py" >/dev/null
swift build -c release
BUILD_DIR="$(swift build --show-bin-path -c release)"
BUILD_BINARY="$BUILD_DIR/$APP_NAME"

rm -rf "$DIST_DIR/$APP_NAME.app" "$DMG_PATH"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"

cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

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
  <key>CFBundleDisplayName</key>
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
  <key>NSDownloadsFolderUsageDescription</key>
  <string>TubeCatch saves downloaded videos to your Downloads folder.</string>
</dict>
</plist>
PLIST

# dist 位于外接 exFAT 卷时，macOS 扩展属性会变成 ._* AppleDouble 文件。
# 这些文件若在签名后被 Finder 复制时移除，会使 App 显示为“已损坏”。
xattr -cr "$APP_BUNDLE"
if find "$APP_BUNDLE" -name '._*' -type f -print -quit | grep -q .; then
  find "$APP_BUNDLE" -name '._*' -type f -delete
fi

codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

mkdir -p "$DMG_ROOT"
ditto "$APP_BUNDLE" "$DMG_ROOT/$APP_NAME.app"
codesign --verify --deep --strict --verbose=2 "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"
cat >"$DMG_ROOT/README.txt" <<'README'
TubeCatch 开源版 • macOS 14+ Apple Silicon
首次使用请先通过 Homebrew 安装下载工具，在终端运行 brew install yt-dlp ffmpeg deno，然后重启应用。

首次打开如果提示“无法验证开发者”，请右键 TubeCatch.app → 打开。
下载文件默认保存到 Downloads/TubeCatchDownloads。
抖音下载需要本机已安装 Google Chrome。
首次使用请在 TubeCatch 的抖音页点击「打开抖音登录」，在官网登录自己的账号。
回到 TubeCatch，搜索关键词，勾选视频并点击「下载已选」。
此为测试版。
README

cp "$ROOT_DIR/LICENSE" "$DMG_ROOT/LICENSE.txt"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG_PATH"
printf '%s\n' "$DMG_PATH"
