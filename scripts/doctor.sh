#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
mode=${1:---offline}
case "$mode" in
  --offline)
    [[ $# -le 2 ]] || { echo '用法 ./scripts/doctor.sh --offline [Shengmo.app]' >&2; exit 2; }
    app="${2:-$PWD/dist/Shengmo.app}"
    binary="$app/Contents/MacOS/Shengmo"
    ;;
  --installed)
    [[ $# -eq 1 ]] || { echo '用法 ./scripts/doctor.sh --installed' >&2; exit 2; }
    source ./scripts/installed-app.sh
    find_installed_app
    app="$installed"
    binary="$installed_binary"
    ;;
  *) echo '用法 ./scripts/doctor.sh [--offline [Shengmo.app] | --installed]' >&2; exit 2 ;;
esac
if [[ ! -d "$app" ]]; then
  echo "找不到 $app" >&2
  exit 1
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --verify --strict --verbose=2 "$app"
"$binary" --self-test
if [[ "$mode" == --installed ]]; then
  "$binary" --source-status
fi
