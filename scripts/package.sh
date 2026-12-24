#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/Kiriş.app"
[[ -d "$app" ]] || bash scripts/build.sh
mkdir -p dist
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --keepParent "$app" build/Kiris-notary.zip
  xcrun notarytool submit build/Kiris-notary.zip --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
fi
out="dist/Kiris-1.0.0-universal.dmg"
hdiutil create -ov -volname "Kiriş" -srcfolder "$app" -format UDZO "$out"
hdiutil verify "$out"
ditto -c -k --keepParent "$app" dist/Kiris-1.0.0-universal.zip
(cd dist && shasum -a 256 *.dmg *.zip > SHA256SUMS.txt)
