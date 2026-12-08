#!/bin/zsh
# Make build/Kol.dmg from build/Kol.app: a window with Kol, the Applications folder and an arrow between them.
#   tools/make-dmg.sh            (runs ./build.sh --no-launch first if there is no build/Kol.app)
#
# The window's layout (icon places, background) lives in a .DS_Store that Finder writes. The first run asks
# Finder to lay the window out (macOS asks once to let the terminal control Finder) and keeps that file as
# tools/dmg/DS_Store; later runs copy it and don't need Finder.
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD="$ROOT/build"
APP="$BUILD/Kol.app"
OUT="$BUILD/Kol.dmg"
TEMPLATE="$ROOT/tools/dmg/DS_Store"
VOL="Kol"

[[ -d "$APP" ]] || "$ROOT/build.sh" --no-launch

WORK="$(mktemp -d)"
trap '/bin/rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir -p "$STAGE/.background"

echo "→ drawing the background"
swiftc -O -o "$BUILD/make-dmg-bg" "$ROOT/tools/make-dmg-background.swift"
"$BUILD/make-dmg-bg" "$WORK/bg.png" 1
"$BUILD/make-dmg-bg" "$WORK/bg@2x.png" 2
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$STAGE/.background/bg.tiff" 2>/dev/null

ditto "$APP" "$STAGE/Kol.app"
ln -s /Applications "$STAGE/Applications"
[[ -f "$TEMPLATE" ]] && /bin/cp -f "$TEMPLATE" "$STAGE/.DS_Store"

# an open Kol disk would take /Volumes/Kol, and Finder would lay out that one instead
for v in /Volumes/$VOL(N) /Volumes/"$VOL "*(N); do hdiutil detach "$v" -force -quiet || true; done
[[ -d "/Volumes/$VOL" ]] && { echo "close the Kol disk in Finder first"; exit 1; }

echo "→ making the disk image"
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg" -quiet

if [[ ! -f "$TEMPLATE" ]]; then
  echo "→ laying out the window (Finder)"
  hdiutil attach "$WORK/rw.dmg" -readwrite -noverify -noautoopen -quiet
  osascript <<'APPLESCRIPT'
with timeout of 600 seconds
  tell application "Finder"
    tell disk "Kol"
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set the bounds of container window to {200, 120, 1120, 600}
      set opts to the icon view options of container window
      set arrangement of opts to not arranged
      set icon size of opts to 128
      set text size of opts to 13
      set background picture of opts to file ".background:bg.tiff"
      set position of item "Kol.app" of container window to {620, 200}
      set position of item "Applications" of container window to {300, 200}
      close
      open
      update without registering applications
      delay 2
      close
    end tell
  end tell
end timeout
APPLESCRIPT
  sync
  sleep 1
  mkdir -p "${TEMPLATE:h}"
  /bin/cp -f "/Volumes/$VOL/.DS_Store" "$TEMPLATE"
  hdiutil detach "/Volumes/$VOL" -quiet
fi

echo "→ compressing"
/bin/rm -f "$OUT"
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT" -quiet
echo "→ $OUT ($(du -h "$OUT" | cut -f1))"
