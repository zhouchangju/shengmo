#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
[[ $# -eq 0 || ( $# -eq 1 && "$1" == keyboard ) ]] || { echo '用法 ./scripts/build.sh [keyboard]' >&2; exit 2; }

swift build -c release
binary="$(swift build -c release --show-bin-path)/Shengmo"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Shengmo.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$stage/Shengmo.iconset"
cp Packaging/Info.plist "$contents/Info.plist"
install -m 0755 "$binary" "$contents/MacOS/Shengmo"
swift Packaging/make-icon.swift "$stage/Shengmo.iconset"
/usr/bin/iconutil -c icns "$stage/Shengmo.iconset" -o "$contents/Resources/Shengmo.icns"
/usr/bin/plutil -lint "$contents/Info.plist"
identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$contents/Info.plist")"
/usr/bin/codesign --force --sign - --identifier "$identifier" "$app"
/usr/bin/codesign --verify --strict --verbose=2 "$app"

destination="$PWD/dist/Shengmo.app"
if [[ -e "$destination" ]]; then
  mv "$destination" "$stage/previous.app"
fi
if ! mv "$app" "$destination"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$destination"; fi
  exit 1
fi
printf '已打包 %s（键盘输入源）\n' "$destination"
