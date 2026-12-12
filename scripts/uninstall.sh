#!/bin/bash
set -euo pipefail

[[ $# -eq 0 ]] || { echo '用法 ./scripts/uninstall.sh' >&2; exit 2; }
app="$HOME/Library/Input Methods/ShimoVoice.app"
if [[ ! -e "$app" && ! -L "$app" ]]; then
  echo '声墨未安装。'
  exit 0
fi
[[ ! -L "$app" && "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == com.leozhou.inputmethod.ShimoVoice ]] ||
  { echo '安装位置已由其他文件占用。' >&2; exit 1; }
binary="$app/Contents/MacOS/ShimoVoice"
"$binary" --assert-closed
"$binary" --disable
trash="$(mktemp -d "$HOME/.Trash/ShimoVoice.XXXXXX")"
mv "$app" "$trash/"
printf '已停用输入源并移至废纸篓 %s\n' "$trash/ShimoVoice.app"
