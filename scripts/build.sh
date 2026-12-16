#!/bin/bash
# Builds build/Hush.app and refuses to finish if it has any access beyond the sandbox and the microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/setup.sh

swift build -c release --product Hush
APP=build/Hush.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Hush" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
cp -c models/ggml-parakeet-tdt-0.6b-v3-q8_0.bin "$APP/Contents/Resources/"
cp Support/Licenses.txt "$APP/Contents/Resources/"
ICON=${ICON:-bubble}
if [ scripts/icon.swift -nt "build/$ICON.icns" ]; then
  swift scripts/icon.swift "build/$ICON.iconset" "$ICON" && iconutil -c icns "build/$ICON.iconset" -o "build/$ICON.icns"
fi
cp "build/$ICON.icns" "$APP/Contents/Resources/AppIcon.icns"

# A real certificate keeps your permissions across rebuilds. Without one, macOS asks again each time.
IDENTITY=${HUSH_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"/{print $2; exit}')}
codesign --force --options runtime --entitlements Support/Hush.entitlements --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"

"$APP/Contents/MacOS/Hush" --check </dev/null
echo "Built $APP"
