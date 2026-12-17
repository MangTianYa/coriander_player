#!/usr/bin/env bash
# 将 Android APK 仅安装到「当前正在使用的用户」。
#
# 背景：Android 多用户（机主 / 工作资料 / 访客 / 隐私空间等）下，不带 --user 的
# `adb install` 会把应用安装到所有用户；本脚本通过 `am get-current-user` 获取当前
# 用户，使用 `adb install --user <当前用户>` 安装，并清理其他用户中已有的同一应用，
# 确保应用只存在于当前使用的用户中。
#
# 用法：
#   scripts/install_android.sh [APK 路径] [--user <用户ID>] [--keep-others]
set -euo pipefail

PKG="com.mangtianya.coriander_player"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APK=""
USER_ID=""
KEEP_OTHERS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --user)
      USER_ID="${2:-}"
      shift 2
      ;;
    --keep-others)
      KEEP_OTHERS=1
      shift
      ;;
    -h|--help)
      sed -n '2,12p' "$0"
      exit 0
      ;;
    -*)
      echo "未知参数: $1" >&2
      exit 2
      ;;
    *)
      APK="$1"
      shift
      ;;
  esac
done

if [[ -z "$APK" ]]; then
  for candidate in \
    "$ROOT/build/app/outputs/flutter-apk/app-debug.apk" \
    "$ROOT/build/app/outputs/flutter-apk/app-profile.apk" \
    "$ROOT/build/app/outputs/flutter-apk/app-release.apk"; do
    if [[ -f "$candidate" ]]; then
      APK="$candidate"
      break
    fi
  done
fi
if [[ -z "$APK" || ! -f "$APK" ]]; then
  echo "找不到 APK，请先执行 flutter build apk --debug（或手动传入 APK 路径）" >&2
  exit 1
fi

# 定位 adb
if [[ -z "${ADB:-}" ]]; then
  if command -v adb >/dev/null 2>&1; then
    ADB="adb"
  elif [[ -n "${ANDROID_HOME:-}" && -x "$ANDROID_HOME/platform-tools/adb" ]]; then
    ADB="$ANDROID_HOME/platform-tools/adb"
  elif [[ -n "${ANDROID_SDK_ROOT:-}" && -x "$ANDROID_SDK_ROOT/platform-tools/adb" ]]; then
    ADB="$ANDROID_SDK_ROOT/platform-tools/adb"
  elif [[ -x "$HOME/AppData/Local/Android/Sdk/platform-tools/adb.exe" ]]; then
    ADB="$HOME/AppData/Local/Android/Sdk/platform-tools/adb.exe"
  else
    echo "找不到 adb，请设置 ADB 或 ANDROID_HOME" >&2
    exit 1
  fi
fi
ADB_CMD=("$ADB")
if [[ -n "${ANDROID_SERIAL:-}" ]]; then
  ADB_CMD+=(-s "$ANDROID_SERIAL")
fi

# 当前使用的用户
if [[ -z "$USER_ID" ]]; then
  USER_ID="$("${ADB_CMD[@]}" shell am get-current-user 2>/dev/null | tr -d '\r\n ' || true)"
fi
if ! [[ "$USER_ID" =~ ^[0-9]+$ ]]; then
  echo "无法获取当前用户，回退到用户 0（可用 --user 指定）" >&2
  USER_ID=0
fi
echo "当前用户: $USER_ID"

echo "安装 $APK 到用户 $USER_ID ..."
"${ADB_CMD[@]}" install -r --user "$USER_ID" "$APK"

if ! "${ADB_CMD[@]}" shell pm list packages --user "$USER_ID" "$PKG" | tr -d '\r' | grep -q "^package:$PKG$"; then
  echo "安装校验失败：用户 $USER_ID 中未找到 $PKG" >&2
  exit 1
fi
echo "已安装到用户 $USER_ID：$PKG"

# 清理其他用户中的同一应用（确保不出现在其他用户中）
OTHER_USERS="$("${ADB_CMD[@]}" shell pm list users 2>/dev/null | tr -d '\r' | sed -n 's/.*UserInfo{\([0-9][0-9]*\):.*/\1/p' || true)"
for uid in $OTHER_USERS; do
  [[ "$uid" == "$USER_ID" ]] && continue
  if "${ADB_CMD[@]}" shell pm list packages --user "$uid" "$PKG" | tr -d '\r' | grep -q "^package:$PKG$"; then
    if [[ "$KEEP_OTHERS" == "1" ]]; then
      echo "提示：用户 $uid 中仍存在 $PKG（--keep-others 已跳过清理）"
    else
      echo "清理其他用户 $uid 中的 $PKG ..."
      "${ADB_CMD[@]}" shell pm uninstall --user "$uid" "$PKG" >/dev/null 2>&1 || echo "警告：清理用户 $uid 失败（可能无权限）" >&2
    fi
  fi
done
echo "完成。"
