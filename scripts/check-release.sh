#!/bin/bash
# Check a local package.sh build; never launch, install or publish it.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
fail() { echo "$1" >&2; exit 1; }
[[ $# -le 1 ]] || fail 'Usage: bash scripts/check-release.sh [vMAJOR.MINOR.PATCH]'
version=$(plutil -extract CFBundleShortVersionString raw "$root/Resources/Info.plist")
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || fail 'Invalid release version'
[[ $# == 0 || ${1-} == "v$version" ]] || fail "Expected tag v$version"

dist="$root/dist"
zip="FeiFind-$version-macOS-arm64.zip"
for path in "$dist/飞寻.app" "$dist/$zip" "$dist/$zip.sha256"; do
    [[ -e $path && $(realpath "$path") == "$path" ]] || fail "Missing or linked: $path"
done
# Match the complete checksum record, including the expected filename.
(cd "$dist" && shasum -a 256 "$zip" | cmp - "$zip.sha256") || fail 'SHA-256 record mismatch'

work=$(mktemp -d /private/tmp/FeiFind-Release.XXXXXXXX)
cleanup() {
    if [[ $work =~ ^/private/tmp/FeiFind-Release\.[A-Za-z0-9]{8}$ && $(realpath "$work") == "$work" ]]; then
        rm -rf -- "${work:?}"
    fi
}
trap cleanup EXIT
mkdir "$work/unpacked"
tar -xf "$dist/$zip" -C "$work/unpacked"
app="$work/unpacked/飞寻.app"
[[ -z $(find "$work/unpacked" ! -type d ! -type f -print -quit) ]] || fail 'Unexpected archive entry type'
[[ -z $(find "$work/unpacked" -mindepth 1 -maxdepth 1 ! -name '飞寻.app' -print -quit) ]] || fail 'Unexpected archive root'
diff -qr "$dist/飞寻.app" "$app"
cmp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
[[ $(lipo -archs "$app/Contents/MacOS/FeiFind") == arm64 ]] || fail 'Expected arm64'
bash "$root/scripts/check-app.sh" "$app"

# Rehearse manual moves only in this throwaway directory, never in a user home.
move_once() {
    [[ $1 == "$work/"* && $2 == "$work/"* && $(realpath "$1") == "$1" && ! -e $2 && ! -L $2 ]] || return 1
    [[ $(realpath "$(dirname "$2")") == "$(dirname "$2")" ]] || return 1
    mv -n "$1" "$2" && [[ ! -e $1 && -e $2 ]]
}
slot="$work/飞寻.app"
state="$work/Data"
retire_candidate() {
    [[ -e $slot || -L $slot ]] || return 0
    [[ ! -L $slot ]] && diff -qr "$dist/飞寻.app" "$slot" >/dev/null || return 1
    move_once "$slot" "$app"
}
# Absent app/data is a no-op. A second install must never merge bundles.
retire_candidate
move_once "$app" "$slot"
mkdir "$work/second"
if move_once "$work/second" "$slot"; then fail 'Repeated install succeeded'; fi
retire_candidate
retire_candidate
[[ ! -e $slot && ! -e $state && -d $work/second ]] || fail 'Unexpected state'

# Back up a previous installation and simulate edits after the upgrade.
mkdir -m 750 "$slot"
mkdir -m 700 "$state"
printf 'old\n' > "$slot/marker"
printf '{"favorites":[]}\n' > "$state/preferences.json"
chmod 600 "$state/preferences.json"
move_once "$slot" "$work/old-app"
move_once "$state" "$work/old-data"
move_once "$app" "$slot"
mkdir -m 700 "$state"
printf 'edited\n' > "$state/preferences.json"
printf 'edited\n' > "$slot/marker"
if retire_candidate; then fail 'Retired an edited bundle'; fi
if move_once "$work/old-data" "$state"; then fail 'Overwrote edited settings'; fi
printf 'edited\n' | cmp - "$slot/marker"
printf 'edited\n' | cmp - "$state/preferences.json"
# Explicitly keep both edited copies aside before restoring the originals.
move_once "$slot" "$work/edited-app"
move_once "$state" "$work/edited-data"
move_once "$work/old-app" "$slot"
move_once "$work/old-data" "$state"
printf 'old\n' | cmp - "$slot/marker"
printf '{"favorites":[]}\n' | cmp - "$state/preferences.json"
[[ $(stat -f %Lp "$slot") == 750 && $(stat -f %Lp "$state") == 700 && $(stat -f %Lp "$state/preferences.json") == 600 ]] || fail 'Mode changed'
echo "v$version: arm64 package, no-state removal, install conflicts and isolated rollback OK"
