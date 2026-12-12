#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
artifact="$PWD/dist/ShimoVoice.app"
destination="$HOME/Library/Input Methods/ShimoVoice.app"
id=com.leozhou.inputmethod.ShimoVoice
[[ -d "$artifact" ]] || { echo '请先运行 ./scripts/build.sh。' >&2; exit 1; }
/usr/bin/codesign --verify --strict "$artifact"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$artifact/Contents/Info.plist")" = "$id"

if [[ -L "$destination" || -e "$destination" ]]; then
  [[ ! -L "$destination" && -d "$destination" ]] &&
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")" = "$id" ]] ||
    { echo '安装位置已由其他文件占用。' >&2; exit 1; }
  old="$destination/Contents/MacOS/ShimoVoice"
  "$old" --assert-closed
  oldType="$(/usr/libexec/PlistBuddy -c 'Print :InputMethodType' "$destination/Contents/Info.plist" 2>/dev/null || true)"
  newType="$(/usr/libexec/PlistBuddy -c 'Print :InputMethodType' "$artifact/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$oldType" != "$newType" ]]; then
    echo '切换输入源类型前，请先运行 ./scripts/uninstall.sh。' >&2
    exit 1
  fi
fi

mkdir -p "$(dirname "$destination")"
stage="$(mktemp -d "$(dirname "$destination")/.ShimoVoice.install.XXXXXX")"
cleanup() {
  if [[ -d "$stage/previous.app" && ! -e "$destination" ]]; then
    mv "$stage/previous.app" "$destination"
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
/usr/bin/ditto "$artifact" "$stage/ShimoVoice.app"
/usr/bin/codesign --verify --strict "$stage/ShimoVoice.app"
if [[ -d "$destination" ]]; then mv "$destination" "$stage/previous.app"; fi
mv "$stage/ShimoVoice.app" "$destination"
if ! "$destination/Contents/MacOS/ShimoVoice" --register; then
  if [[ -d "$stage/previous.app" ]]; then
    mv "$destination" "$stage/rejected.app"
    mv "$stage/previous.app" "$destination"
    echo '已恢复先前安装。' >&2
  else
    echo '应用已复制。重新登录后可运行 ./scripts/doctor.sh --installed 检查注册。' >&2
  fi
  exit 1
fi
printf '已安装并注册 %s\n' "$destination"
if ! /usr/bin/open "$destination" --args --settings; then
  printf '自动打开设置失败。请从访达打开 %s，在菜单栏点击声墨波形。\n' "$destination" >&2
fi
