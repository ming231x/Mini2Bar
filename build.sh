#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ "$(uname -m)" != arm64 ]]; then
  echo 'Run the build in a native Apple Silicon shell.' >&2
  exit 1
fi
mkdir -p "${1:-build}"
target="$(cd "${1:-build}" && pwd -P)"
app="$target/Mini2Bar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$target/obj"
cp Info.plist "$app/Contents/"
objs=()
for f in Vendor/liblc3/src/*.c MicAudio/MicAudio.c Sources/Wire.c; do
  obj="$target/obj/${f:t:r}.o"
  xcrun clang -O2 -std=c11 -mmacosx-version-min=27.0 -fvisibility=hidden -IMicAudio/include -IVendor/liblc3/include -IVendor/liblc3/src -c "$f" -o "$obj"
  objs+=("$obj")
done
xcrun swiftc -module-cache-path "$target/cache" Icon.swift -o "$target/icon"
mkdir -p "$target/Mini2Bar.iconset"
"$target/icon" "$target/Mini2Bar.iconset"
iconutil -c icns "$target/Mini2Bar.iconset" -o "$app/Contents/Resources/Mini2Bar.icns"
xcrun swiftc -O -target arm64-apple-macosx27.0 -module-cache-path "$target/cache" -import-objc-header Sources/Wire.h Sources/*.swift "${objs[@]}" -framework CoreAudio -framework CoreFoundation -framework ApplicationServices -framework Carbon -o "$app/Contents/MacOS/Mini2Bar"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"

# Build the matching virtual input. Installation is a separate opt-in step.
driver="$target/Mini2Lab.driver"
mkdir -p "$driver/Contents/MacOS"
cp Driver/Info.plist "$driver/Contents/Info.plist"
xcrun clang -O2 -std=c11 -mmacosx-version-min=26.0 -IMicAudio/include \
  -bundle Driver/DictationInput.c -framework CoreAudio -framework CoreFoundation \
  -o "$driver/Contents/MacOS/DictationInput"
codesign --force --sign - --timestamp=none "$driver"
codesign --verify --strict "$driver"
printf 'Built %s and %s\n' "$app" "$driver"
