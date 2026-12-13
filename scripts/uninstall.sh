#!/bin/bash
set -euo pipefail

[[ $# -eq 0 ]] || { echo '用法 ./scripts/uninstall.sh' >&2; exit 2; }
cd "$(dirname "$0")/.."
source ./scripts/installed-app.sh
find_installed_app
if [[ ! -d "$installed" ]]; then
  echo '声墨未安装。'
  exit 0
fi
"$installed_binary" --assert-closed
"$installed_binary" --disable
trash="$(mktemp -d "$HOME/.Trash/Shengmo.XXXXXX")"
mv "$installed" "$trash/"
printf '已停用输入源并移至废纸篓 %s\n' "$trash/$(basename "$installed")"
