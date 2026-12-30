#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(uname -m)" = arm64
swift build -c release --product MacClean
BIN="$(swift build -c release --show-bin-path)/MacClean"
OUT="$PWD/dist"
mkdir -p "$OUT"
STAGE="$(mktemp -d "$OUT/stage.XXXXXXXX")"
mkdir -p "$STAGE/image"
APP="$STAGE/image/MacClean.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacClean"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MacClean</string>
<key>CFBundleIdentifier</key><string>com.michael09011.macclean</string>
<key>CFBundleName</key><string>MacClean</string>
<key>CFBundleDisplayName</key><string>MacClean Alpha</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleIconFile</key><string>AppIcon</string>
</dict></plist>
PLIST
# Generated vector icon, not third-party artwork.
swift scripts/icon.swift "$STAGE/icon.png"
mkdir -p "$STAGE/AppIcon.iconset"
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" "$STAGE/icon.png" --out "$STAGE/AppIcon.iconset/icon_${n}x${n}.png" >/dev/null
  d=$((n*2))
  sips -z "$d" "$d" "$STAGE/icon.png" --out "$STAGE/AppIcon.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$STAGE/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
file "$APP/Contents/MacOS/MacClean"
test "$(lipo -archs "$APP/Contents/MacOS/MacClean")" = arm64
# New filenames only; refuse overwrite.
DMG="$OUT/MacClean-0.1.0-alpha-arm64.dmg"
test ! -e "$DMG"
ln -s /Applications "$STAGE/image/Applications"
hdiutil create -srcfolder "$STAGE/image" -volname "MacClean Alpha" -format UDZO "$DMG"
hdiutil verify "$DMG"
(cd "$OUT"; shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
printf 'Application: %s\nDMG: %s\n' "$APP" "$DMG"
