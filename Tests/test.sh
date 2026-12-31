#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p "${1:-build}"
dir="$(cd "${1:-build}" && pwd -P)"
xcrun swiftc -module-cache-path "$dir/cache" Sources/Rules.swift Tests/Rules/main.swift -o "$dir/rules"
"$dir/rules"
xcrun swiftc -module-cache-path "$dir/cache" Sources/Rules.swift Sources/Control.swift Tests/Replay/main.swift -o "$dir/replay"
"$dir/replay"
