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
if [[ -d "$installed" ]]; then "$installed_binary" --assert-closed; fi

mkdir -p "$(dirname "$destination")"
stage="$(mktemp -d "$(dirname "$destination")/.Shengmo.install.XXXXXX")"
cleanup() {
  if [[ -d "$stage/previous.app" && ! -e "$destination" && ! -e "$installed" ]]; then
    mv "$stage/previous.app" "$installed"
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
/usr/bin/ditto "$artifact" "$stage/Shengmo.app"
/usr/bin/codesign --verify --strict "$stage/Shengmo.app"
if [[ -d "$installed" ]]; then mv "$installed" "$stage/previous.app"; fi
mv "$stage/Shengmo.app" "$destination"
registration=0
"$destination/Contents/MacOS/Shengmo" --register || registration=$?
case "$registration" in
  0) printf '已安装并注册 %s。仅首次使用时需要在键盘设置中添加声墨。\n' "$destination" ;;
  3) printf '新版已复制到 %s。请退出登录并重新登录，再运行 ./scripts/doctor.sh --installed 检查登记。\n' "$destination" >&2 ;;
  *)
    if [[ -d "$stage/previous.app" ]]; then
      mv "$destination" "$stage/rejected.app"
      mv "$stage/previous.app" "$installed"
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
