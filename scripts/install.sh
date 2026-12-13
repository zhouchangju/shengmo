#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
[[ $# -eq 0 || ( $# -eq 1 && "$1" == --no-open ) ]] ||
  { echo '用法 ./scripts/install.sh [--no-open]' >&2; exit 2; }
open_settings=true
if [[ ${1:-} == --no-open ]]; then open_settings=false; fi
artifact="$PWD/dist/Shengmo.app"
source ./scripts/installed-app.sh
[[ -d "$artifact" ]] || { echo '请先运行 ./scripts/build.sh。' >&2; exit 1; }
/usr/bin/codesign --verify --strict "$artifact"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$artifact/Contents/Info.plist")" = "$app_id"
candidate="$artifact/Contents/MacOS/Shengmo"
"$candidate" --assert-installable

find_installed_app
previous_id=""
if [[ -d "$installed" ]]; then
  previous_id="$(stat -f '%d:%i' "$installed")"
  "$installed_binary" --assert-closed
fi

move_exclusive() {
  /usr/bin/swift - "$1" "$2" <<'SWIFT'
import Darwin
let paths = CommandLine.arguments
if renamex_np(paths[1], paths[2], UInt32(RENAME_EXCL)) != 0 {
    perror(paths[2])
    exit(1)
}
SWIFT
}

mkdir -p "$(dirname "$destination")"
stage="$(mktemp -d "$(dirname "$destination")/.Shengmo.install.XXXXXX")"
accepted=false
cleanup() {
  if ! $accepted && [[ -d "$stage/previous.app" ]]; then
    if [[ -d "$destination" && "$(stat -f '%d:%i' "$destination")" == "$new_id" ]]; then
      move_exclusive "$destination" "$stage/rejected.app" || return 1
    fi
    if ! move_exclusive "$stage/previous.app" "$installed"; then
      printf '无法恢复原位置，已保留旧版 %s\n' "$stage/previous.app" >&2
      return 1
    fi
    echo '已恢复先前安装。' >&2
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
/usr/bin/ditto "$artifact" "$stage/Shengmo.app"
/usr/bin/codesign --verify --strict "$stage/Shengmo.app"
new_id="$(stat -f '%d:%i' "$stage/Shengmo.app")"
if [[ -n "$previous_id" ]]; then
  [[ "$(stat -f '%d:%i' "$installed")" == "$previous_id" ]] || exit 1
  move_exclusive "$installed" "$stage/previous.app"
  [[ "$(stat -f '%d:%i' "$stage/previous.app")" == "$previous_id" ]] || exit 1
fi
move_exclusive "$stage/Shengmo.app" "$destination"
registration=0
"$destination/Contents/MacOS/Shengmo" --register || registration=$?
case "$registration" in
  0) printf '已安装并注册 %s。仅首次使用时需要在键盘设置中添加声墨。\n' "$destination" ;;
  3) printf '新版已复制到 %s。请退出登录并重新登录，再运行 ./scripts/doctor.sh --installed 检查登记。\n' "$destination" >&2 ;;
  *)
    if [[ ! -d "$stage/previous.app" ]]; then
      echo '应用已复制。重新登录后可运行 ./scripts/doctor.sh --installed 检查注册。' >&2
    fi
    exit "$registration"
    ;;
esac
accepted=true
if $open_settings && ! /usr/bin/open "$destination" --args --settings; then
  printf '自动打开设置失败。请从访达打开 %s，在菜单栏点击声墨波形。\n' "$destination" >&2
fi
exit "$registration"
