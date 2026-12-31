#!/bin/bash
# Compila ForgeVox e crea build/ForgeVox.app (firmata ad-hoc, solo per uso locale).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product CoachingVocale
BIN="$(swift build -c release --show-bin-path)/CoachingVocale"
APP="build/ForgeVox.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CoachingVocale"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/cmudict.dict Support/CMUDICT-LICENSE Support/pronuncia/pron_judge.py Support/pronuncia/align_song.py Support/karaoke/separate.py "$APP/Contents/Resources/"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$APP/Contents/Resources/" && \
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
codesign --force --sign - "$APP"
echo "Pronto: $APP"
