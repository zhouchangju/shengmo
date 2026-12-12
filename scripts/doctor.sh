#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
mode=${1:---offline}
case "$mode" in
  --offline) app="$PWD/dist/ShimoVoice.app" ;;
  --installed) app="$HOME/Library/Input Methods/ShimoVoice.app" ;;
  *) echo '用法 ./scripts/doctor.sh [--offline|--installed]' >&2; exit 2 ;;
esac
if [[ ! -d "$app" ]]; then
  echo "找不到 $app" >&2
  exit 1
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --verify --strict --verbose=2 "$app"
"$app/Contents/MacOS/ShimoVoice" --self-test
if [[ "$mode" == --installed ]]; then
  "$app/Contents/MacOS/ShimoVoice" --source-status
fi
