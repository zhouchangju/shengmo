#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
payload="$tmp/fixture with spaces"
mkdir "$payload"
file="$payload/sample"

reject() {
  local status=0
  ./scripts/check-release.sh "$payload" "$@" > "$tmp/log" 2>&1 || status=$?
  if [[ "$status" != 1 ]]; then
    cat "$tmp/log" >&2
    echo "期望路径检查拒绝样例，实际退出码 $status" >&2
    exit 1
  fi
}

printf 'header\0Shengmo.app/Contents/MacOS/Shengmo\0' > "$file"
./scripts/check-release.sh "$payload"
for path in /Users/example /home/example /private/tmp/example /private/var/folders/example "$PWD"; do
  printf 'header\0%s/Sources/demo.swift\0' "$path" > "$file"
  reject
done
printf 'header\0/Volumes/example workspace/test\0' > "$file"
reject '/Volumes/example workspace'
ln -s sample "$payload/link"
reject
echo '通过 · 二进制路径、额外路径和符号链接拒绝用例'
