#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
flags=()
if [[ -d $plugins ]]; then flags=(-Xswiftc -Xfrontend -Xswiftc -plugin-path -Xswiftc -Xfrontend -Xswiftc "$plugins"); fi
swift test --package-path "$root" --disable-xctest ${flags[@]+"${flags[@]}"} "$@"
