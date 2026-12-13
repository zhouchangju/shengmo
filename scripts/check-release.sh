#!/bin/bash
set -euo pipefail

if [[ $# -lt 1 || ! -d "$1" || -L "$1" ]]; then
  echo '用法 ./scripts/check-release.sh <解压目录或 Shengmo.app> [额外禁止的路径前缀…]' >&2
  exit 2
fi
root="$(cd -P "$1" && pwd)"
shift
repo="$(cd -P "$(dirname "$0")/.." && pwd)"

unexpected="$(/usr/bin/find "$root" ! -type d ! -type f -print)"
if [[ -n "$unexpected" ]]; then
  echo '发布产物含有符号链接或特殊文件。' >&2
  exit 1
fi

patterns=(-e '/Users/' -e '/home/' -e '/tmp/' -e '/var/folders/' -e "$repo")
for prefix in "${HOME:-}" "${TMPDIR:-}" "$@"; do
  prefix="${prefix%/}"
  if [[ -n "$prefix" ]]; then patterns+=(-e "$prefix"); fi
done

if matches="$(LC_ALL=C /usr/bin/grep -aFlr "${patterns[@]}" -- "$root")"; then
  printf '发布产物含有本机构建路径：\n%s\n' "$matches" >&2
  exit 1
else
  status=$?
  if [[ "$status" -ne 1 ]]; then exit "$status"; fi
fi
echo '通过 · 发布包路径检查'
