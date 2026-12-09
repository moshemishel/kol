#!/bin/zsh
# Build Kol.app, sign it, install it to /Applications and (re)launch it.
#   ./build.sh               build + install + launch
#   ./build.sh --no-launch   build + install only
#
# Signing uses the local certificate "Kol Local Signing" (login keychain). The signature stays the
# same across builds, so macOS keeps the microphone and Accessibility permissions. Without that certificate
# (someone else's Mac) it signs ad hoc: it works, but macOS asks for the permissions again after each build.
set -euo pipefail

ROOT="${0:A:h}"
BUILD="$ROOT/build"
APP="$BUILD/Kol.app"
DEST="/Applications/Kol.app"   # where the dmg installs it too
IDENTITY="Kol Local Signing"

/bin/rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ compiling"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 \
  -o "$APP/Contents/MacOS/Kol" "$ROOT"/Sources/*.swift "$ROOT"/Vendor/HelloShalom/*.swift

echo "→ checking"
"$APP/Contents/MacOS/Kol" --selftest unit   # a failed check stops here, before anything is installed

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT"/Resources/*.lproj "$APP/Contents/Resources/"   # permission texts and the Services item, per Mac language

if [[ ! -f "$BUILD/AppIcon.icns" ]]; then
  echo "→ drawing the icon"
  swiftc -O -o "$BUILD/make-icon" "$ROOT/tools/make-icon.swift"
  "$BUILD/make-icon" "$BUILD/icon-1024.png"
  SET="$BUILD/AppIcon.iconset"
  /bin/rm -rf "$SET"; mkdir -p "$SET"
  for px in 16 32 128 256 512; do
    sips -z $px $px "$BUILD/icon-1024.png" --out "$SET/icon_${px}x${px}.png" >/dev/null
    sips -z $((px * 2)) $((px * 2)) "$BUILD/icon-1024.png" --out "$SET/icon_${px}x${px}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o "$BUILD/AppIcon.icns"
fi
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "→ signing"
security find-identity -p codesigning | grep -q "\"$IDENTITY\"" || { IDENTITY="-"; echo "  (no \"Kol Local Signing\" certificate: ad hoc)"; }
codesign --force --sign "$IDENTITY" "$APP"

echo "→ installing to $DEST"
pkill -x Kol 2>/dev/null || true
# wait until it is gone: a new Kol that still sees the old one quits by itself (one Kol at a time)
for _ in {1..30}; do pgrep -x Kol >/dev/null || break; sleep 0.1; done
for _ in {1..25}; do pgrep -x Kol >/dev/null || break; sleep 0.2; done
/bin/rm -rf "$DEST"
ditto "$APP" "$DEST"
# only the installed copy may appear in Finder's "Open With" (the build copy would show a second Kol)
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true

if [[ "${1:-}" != "--no-launch" ]]; then
  open "$DEST"
  echo "→ launched"
fi
