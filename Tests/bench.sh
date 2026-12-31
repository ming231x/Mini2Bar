#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p "${1:-build}"
dir="$(cd "${1:-build}" && pwd -P)"
xcrun swiftc -module-cache-path "$dir/cache" Tests/Bench/main.swift -o "$dir/bench"
for name in Mini2BenchA Mini2BenchB; do
  bundle="$dir/$name.app"
  mkdir -p "$bundle/Contents/MacOS"
  cp "$dir/bench" "$bundle/Contents/MacOS/$name"
  cat > "$bundle/Contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.ming231x.$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
  codesign --force --sign - --timestamp=none "$bundle"
done
