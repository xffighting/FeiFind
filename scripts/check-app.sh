#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=${1:-"$root/dist/飞寻.app"}
info="$app/Contents/Info.plist"
plutil -lint "$info"
[[ $(plutil -extract CFBundleIdentifier raw "$info") == local.feifind.mac ]]
[[ $(plutil -extract CFBundleExecutable raw "$info") == FeiFind ]]
[[ $(plutil -extract LSUIElement raw "$info") == true ]]
[[ -x "$app/Contents/MacOS/FeiFind" && -s "$app/Contents/Resources/FeiFind.icns" ]]
cmp "$root/ThirdParty/OilFind/LICENSE" "$app/Contents/Resources/OilFind-LICENSE.txt"
codesign --verify --deep --strict --verbose=2 "$app"
otool -L "$app/Contents/MacOS/FeiFind" | awk 'NR==1 {next} {print $1; if ($1 !~ /^\/(System\/Library|usr\/lib)\// && $1 !~ /^@rpath\/libswift/) bad=1} END {exit bad}'
