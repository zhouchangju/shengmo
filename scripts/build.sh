#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
mode=${1:-palette}
case "$mode" in
  palette|keyboard) ;;
  *) echo '用法 ./scripts/build.sh [palette|keyboard]' >&2; exit 2 ;;
esac

swift build -c release
binary="$(swift build -c release --show-bin-path)/ShimoVoice"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/ShimoVoice.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$stage/ShimoVoice.iconset"
cp Packaging/Info.plist "$contents/Info.plist"
if [[ "$mode" == keyboard ]]; then
  /usr/libexec/PlistBuddy -c 'Delete :InputMethodType' "$contents/Info.plist"
fi
install -m 0755 "$binary" "$contents/MacOS/ShimoVoice"
swift Packaging/make-icon.swift "$stage/ShimoVoice.iconset"
/usr/bin/iconutil -c icns "$stage/ShimoVoice.iconset" -o "$contents/Resources/ShimoVoice.icns"
/usr/bin/plutil -lint "$contents/Info.plist"
/usr/bin/codesign --force --sign - --identifier com.leozhou.inputmethod.ShimoVoice "$app"
/usr/bin/codesign --verify --strict --verbose=2 "$app"

destination="$PWD/dist/ShimoVoice.app"
if [[ -e "$destination" ]]; then
  mv "$destination" "$stage/previous.app"
fi
if ! mv "$app" "$destination"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination"; fi
  exit 1
fi
printf '已打包 %s (%s)\n' "$destination" "$mode"
