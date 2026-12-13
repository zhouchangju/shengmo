#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
[[ $# -eq 0 ]] || { echo '用法 ./scripts/package-release.sh' >&2; exit 2; }
for notice in LICENSE THIRD_PARTY_NOTICES.md; do
  if [[ ! -f "$notice" || -L "$notice" || ! -s "$notice" ]]; then
    printf '发布所需的 %s 必须是非空的普通文件。\n' "$notice" >&2
    exit 1
  fi
done

output="$PWD/dist/release"
mkdir -p "$output"
work="$(mktemp -d "$output/.package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
SHENGMO_BUILD_ROOT="$work" ./scripts/build.sh
app="$work/dist/Shengmo.app"
./scripts/doctor.sh --offline "$app"

plist="$app/Contents/Info.plist"
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$plist")"
arch="$(/usr/bin/lipo -archs "$app/Contents/MacOS/Shengmo")"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$arch" =~ ^(arm64|x86_64)$ ]]; then
  echo '发布包的版本或架构无效。' >&2
  exit 1
fi
name="Shengmo-$version-beta.1-$arch.zip"

payload="$work/payload"
mkdir "$payload"
mv "$app" "$payload/"
install -m 0644 LICENSE THIRD_PARTY_NOTICES.md "$payload/"
./scripts/check-release.sh "$payload" "$work"

/usr/bin/ditto -c -k --norsrc "$payload" "$work/$name"
/usr/bin/ditto -x -k "$work/$name" "$work/extracted"
/usr/bin/diff -qr "$payload" "$work/extracted"
./scripts/check-release.sh "$work/extracted" "$work"
/usr/bin/codesign --verify --strict --verbose=2 "$work/extracted/Shengmo.app"
(
  cd "$work"
  /usr/bin/shasum -a 256 "$name" > "$name.sha256"
  /usr/bin/shasum -a 256 -c "$name.sha256"
)
mv -f "$work/$name" "$work/$name.sha256" "$output/"
printf '已生成 %s 和校验文件。\n' "$output/$name"
