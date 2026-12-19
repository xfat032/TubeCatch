#!/usr/bin/env bash
set -u

APP_NAME="TubeCatch"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DMG_PATH="$ROOT_DIR/dist/$APP_NAME.dmg"
VERIFY_ROOT="/tmp/TubeCatchVerify"
VERIFY_APPS="$VERIFY_ROOT/Applications"
COPIED_APP="$VERIFY_APPS/$APP_NAME.app"
MOUNT_POINT=""
OVERALL_STATUS=0

log() {
  printf '%s\n' "$*"
}

pass() {
  log "PASS  $*"
}

fail() {
  log "FAIL  $*"
  OVERALL_STATUS=1
}

run_check() {
  local label="$1"
  shift
  log ""
  log "== $label =="
  if "$@"; then
    pass "$label"
  else
    fail "$label"
  fi
}

detach_dmg() {
  if [[ -n "$MOUNT_POINT" ]] && mount | grep -q " on $MOUNT_POINT "; then
    hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || true
  fi
}

cleanup() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
  detach_dmg
}

trap cleanup EXIT

require_file() {
  [[ -f "$1" ]]
}

require_dir() {
  [[ -d "$1" ]]
}

require_executable() {
  [[ -x "$1" ]]
}

has_appledouble_files() {
  find "$1" -name '._*' -type f -print -quit | grep -q .
}

verify_ytdlp_version() {
  "$YTDLP_PATH" --version
}

verify_ffmpeg_version() {
  "$FFMPEG_PATH" -version 2>&1 | head -n 1
}

find_mounted_app() {
  find "$MOUNT_POINT" -maxdepth 3 -name "$APP_NAME.app" -type d | head -n 1
}

verify_launch_from_copy() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
  open -n "$COPIED_APP"
  sleep 3

  local matched_process
  matched_process="$(ps -axo pid=,command= | grep "$COPIED_APP/Contents/MacOS/$APP_NAME" | grep -v grep || true)"
  [[ -n "$matched_process" ]] || return 1
  log "$matched_process"
}

log "TubeCatch DMG Verify"
log "DMG: $DMG_PATH"

if [[ ! -f "$DMG_PATH" ]]; then
  fail "dist/$APP_NAME.dmg 不存在"
  log ""
  log "RESULT: FAIL"
  exit 1
fi
pass "dist/$APP_NAME.dmg 存在"

log ""
log "== 挂载 DMG =="
ATTACH_OUTPUT="$(hdiutil attach "$DMG_PATH" -nobrowse -readonly 2>&1)"
ATTACH_STATUS=$?
log "$ATTACH_OUTPUT"
if [[ $ATTACH_STATUS -ne 0 ]]; then
  fail "挂载 dist/$APP_NAME.dmg"
  log ""
  log "RESULT: FAIL"
  exit 1
fi

MOUNT_POINT="$(printf '%s\n' "$ATTACH_OUTPUT" | awk -F'\t' '/\/Volumes\// {print $NF}' | tail -n 1)"
if [[ -z "$MOUNT_POINT" ]] || [[ ! -d "$MOUNT_POINT" ]]; then
  fail "找到 DMG 挂载点"
  log ""
  log "RESULT: FAIL"
  exit 1
fi
pass "挂载点：$MOUNT_POINT"

APP_PATH="$(find_mounted_app)"
if [[ -z "$APP_PATH" ]]; then
  fail "找到 $APP_NAME.app"
  log ""
  log "RESULT: FAIL"
  exit 1
fi
pass "找到 App：$APP_PATH"

run_check "检查 App 是否存在" require_dir "$APP_PATH"
if has_appledouble_files "$APP_PATH"; then
  fail "App 不包含 ._* AppleDouble 文件"
  find "$APP_PATH" -name '._*' -type f -print
else
  pass "App 不包含 ._* AppleDouble 文件"
fi

log ""
log "== 检查 App 架构 =="
if file "$APP_PATH/Contents/MacOS/$APP_NAME"; then
  pass "App 架构检查"
else
  fail "App 架构检查"
fi

log ""
log "== 检查签名 =="
if codesign --verify --deep --strict --verbose=2 "$APP_PATH"; then
  pass "签名验证"
else
  fail "签名验证"
fi

log ""
log "== 检查资源列表 =="
if find "$APP_PATH/Contents/Resources" -maxdepth 4 -type f | sort; then
  pass "资源列表读取"
else
  fail "资源列表读取"
fi

run_check "检查开源许可证" require_file "$MOUNT_POINT/LICENSE.txt"
test ! -e "$APP_PATH/Contents/Resources/Binaries" || fail "检测到额外工具"

log ""
log "== 拷贝到 /tmp/TubeCatchVerify/Applications =="
mkdir -p "$VERIFY_APPS"
rm -rf "$COPIED_APP"
if ditto "$APP_PATH" "$COPIED_APP"; then
  pass "拷贝 App 到 $COPIED_APP"
else
  fail "拷贝 App 到 $COPIED_APP"
fi

run_check "从拷贝后的 App 路径运行一次命令行启动测试" verify_launch_from_copy
run_check "拷贝后的 App 签名验证" codesign --verify --deep --strict --verbose=2 "$COPIED_APP"

log ""
if [[ $OVERALL_STATUS -eq 0 ]]; then
  log "RESULT: PASS"
else
  log "RESULT: FAIL"
fi

exit "$OVERALL_STATUS"
