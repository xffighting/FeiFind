#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# -eq 0 || ( $# -eq 1 && $1 == --check-only ) ]] || { echo '用法: bash scripts/package.sh [--check-only]' >&2; exit 2; }
version=$(plutil -extract CFBundleShortVersionString raw "$root/Resources/Info.plist")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
work=$(mktemp -d /private/tmp/FeiFind-Package.XXXXXXXX)
cleanup() {
    if [[ $work =~ ^/private/tmp/FeiFind-Package\.[A-Za-z0-9]{8}$ && $(realpath "$work") == "$work" ]]; then
        rm -rf -- "${work:?}"
    fi
}
trap cleanup EXIT
swift build --package-path "$root" -c release --product FeiFind
bin=$(swift build --package-path "$root" -c release --show-bin-path)/FeiFind
arch=$(lipo -archs "$bin")
[[ $arch == arm64 || $arch == x86_64 ]]
zip="FeiFind-$version-macOS-$arch.zip"
app="$work/飞寻.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/FeiFind.iconset"
install -m 755 "$bin" "$app/Contents/MacOS/FeiFind"
strip -S -x "$app/Contents/MacOS/FeiFind"
install -m 644 "$root/Resources/Info.plist" "$app/Contents/Info.plist"
install -m 644 "$root/ThirdParty/OilFind/LICENSE" "$app/Contents/Resources/OilFind-LICENSE.txt"
swift "$root/scripts/icon.swift" "$work/FeiFind.iconset"
iconutil -c icns "$work/FeiFind.iconset" -o "$app/Contents/Resources/FeiFind.icns"
codesign --force --sign - --timestamp=none "$app"
bash "$root/scripts/check-app.sh" "$app"
ditto -c -k --norsrc --keepParent "$app" "$work/$zip"
(cd "$work" && shasum -a 256 "$zip" > "$zip.sha256" && shasum -a 256 -c "$zip.sha256")
ditto -x -k "$work/$zip" "$work/unpacked"
bash "$root/scripts/check-app.sh" "$work/unpacked/飞寻.app" >/dev/null
cmp "$app/Contents/MacOS/FeiFind" "$work/unpacked/飞寻.app/Contents/MacOS/FeiFind"
if [[ ${1:-} == --check-only ]]; then
    "$work/unpacked/飞寻.app/Contents/MacOS/FeiFind" --smoke-test
    exit 0
fi
# An existing release may be in use. Never overwrite or merge an app bundle.
out="$root/dist"
mkdir -p "$out"
[[ $(realpath "$out") == "$out" ]]
for name in 飞寻.app "$zip" "$zip.sha256"; do
    if [[ -e "$out/$name" || -L "$out/$name" ]]; then
        echo "拒绝覆盖已有产物：$out/${name}。请先另存旧版，或使用 --check-only。" >&2
        exit 1
    fi
done
ditto --norsrc "$app" "$out/飞寻.app"
cp -n "$work/$zip" "$work/$zip.sha256" "$out/"
bash "$root/scripts/check-app.sh" "$out/飞寻.app" >/dev/null
(cd "$out" && shasum -a 256 -c "$zip.sha256")
printf '应用：%s/飞寻.app\n归档：%s/%s\n' "$out" "$out" "$zip"
