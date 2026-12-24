#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/Kiriş.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/Kiris.iconset
cp Resources/Info.plist "$app/Contents/Info.plist"
xcrun swift scripts/icon.swift build/Kiris.iconset
iconutil -c icns build/Kiris.iconset -o "$app/Contents/Resources/Kiris.icns"
for arch in arm64 x86_64; do
  xcrun swiftc -O -parse-as-library -swift-version 5 -target "$arch-apple-macos14.0" Sources/*.swift -o "build/Kiris-$arch"
done
xcrun lipo -create build/Kiris-arm64 build/Kiris-x86_64 -output "$app/Contents/MacOS/Kiris"
chmod 755 "$app/Contents/MacOS/Kiris"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
"$app/Contents/MacOS/Kiris" --self-test
