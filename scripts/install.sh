#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
[[ $# -eq 0 || ( $# -eq 1 && "$1" == --no-open ) ]] ||
  { echo '用法 ./scripts/install.sh [--no-open]' >&2; exit 2; }
open_settings=true
if [[ ${1:-} == --no-open ]]; then open_settings=false; fi
artifact="$PWD/dist/ShimoVoice.app"
destination="$HOME/Library/Input Methods/ShimoVoice.app"
id=com.leozhou.inputmethod.ShimoVoice
[[ -d "$artifact" ]] || { echo '请先运行 ./scripts/build.sh。' >&2; exit 1; }
/usr/bin/codesign --verify --strict "$artifact"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$artifact/Contents/Info.plist")" = "$id"
candidate="$artifact/Contents/MacOS/ShimoVoice"
"$candidate" --assert-installable

if [[ -L "$destination" || -e "$destination" ]]; then
  [[ ! -L "$destination" && -d "$destination" ]] &&
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")" = "$id" ]] ||
    { echo '安装位置已由其他文件占用。' >&2; exit 1; }
  old="$destination/Contents/MacOS/ShimoVoice"
  "$old" --assert-closed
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
registration=0
"$destination/Contents/MacOS/ShimoVoice" --register || registration=$?
case "$registration" in
  0) printf '已安装并注册 %s。仅首次使用时需要在键盘设置中添加声墨。\n' "$destination" ;;
  3) printf '新版已复制到 %s。请退出登录并重新登录，再运行 ./scripts/doctor.sh --installed 检查登记。\n' "$destination" >&2 ;;
  *)
    if [[ -d "$stage/previous.app" ]]; then
      mv "$destination" "$stage/rejected.app"
      mv "$stage/previous.app" "$destination"
      echo '已恢复先前安装。' >&2
    else
      echo '应用已复制。重新登录后可运行 ./scripts/doctor.sh --installed 检查注册。' >&2
    fi
    exit "$registration"
    ;;
esac
if $open_settings && ! /usr/bin/open "$destination" --args --settings; then
  printf '自动打开设置失败。请从访达打开 %s，在菜单栏点击声墨波形。\n' "$destination" >&2
fi
exit "$registration"
