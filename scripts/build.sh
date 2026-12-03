#!/bin/bash
# Builds "Friday Drop.app" (Apple Silicon + Intel) and the drag-to-Applications installer "Friday Drop.dmg".
# Needs a Mac with Xcode or the Command Line Tools (xcode-select --install).
# Output: build/Friday Drop.app and build/Friday Drop.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD="build"
APP="$BUILD/Friday Drop.app"
DMG="$BUILD/Friday Drop.dmg"
mkdir -p "$BUILD"
rm -rf "$APP" "$DMG"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
echo "==> Compiling"
for ARCH in arm64 x86_64; do
  echo "    $ARCH"
  xcrun swiftc -O -swift-version 5 -sdk "$SDK" -target "$ARCH-apple-macos13.0" \
    -module-name FridayDrop \
    Sources/Core/*.swift Sources/App/*.swift \
    -o "$BUILD/FridayDrop-$ARCH"
done

echo "==> Making the app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/FridayDrop" "$BUILD/FridayDrop-arm64" "$BUILD/FridayDrop-x86_64"
cp packaging/Info.plist "$APP/Contents/Info.plist"
cp packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"
# Ad-hoc signature (free, no Apple developer account). First open: right-click → Open,
# or System Settings → Privacy & Security → Open Anyway.
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> Making the installer"
tiffutil -cathidpicheck packaging/dmg-background.png packaging/dmg-background@2x.png -out "$BUILD/dmg-background.tiff"
if [ ! -x "$BUILD/venv/bin/dmgbuild" ]; then
  python3 -m venv "$BUILD/venv"
  "$BUILD/venv/bin/pip" install --quiet --upgrade pip dmgbuild
fi
"$BUILD/venv/bin/dmgbuild" -s packaging/dmg-settings.py \
  -D app="$APP" -D background="$BUILD/dmg-background.tiff" \
  "Friday Drop" "$DMG"

echo "==> Done"
ls -lh "$DMG"
