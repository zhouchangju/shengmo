app_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Packaging/Info.plist)"
destination="$HOME/Library/Input Methods/Shengmo.app"

find_installed_app() {
  local legacy="$HOME/Library/Input Methods/ShimoVoice.app"
  installed="$destination"
  if [[ -e "$legacy" || -L "$legacy" ]]; then
    if [[ -e "$destination" || -L "$destination" ]]; then
      echo '同时发现新旧两个声墨安装位置。请先在访达确认要保留的版本。' >&2
      return 1
    fi
    installed="$legacy"
  fi
  local name
  name="$(basename "$installed" .app)"
  installed_binary="$installed/Contents/MacOS/$name"
  if [[ -e "$installed" || -L "$installed" ]]; then
    [[ ! -L "$installed" && -d "$installed" && ! -L "$installed_binary" && -x "$installed_binary" &&
       "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$installed/Contents/Info.plist")" == "$app_id" &&
       "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$installed/Contents/Info.plist")" == "$name" ]] ||
      { printf '安装位置不是有效的声墨应用 %s\n' "$installed" >&2; return 1; }
  fi
}
