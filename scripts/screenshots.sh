#!/bin/zsh
# App Store screenshots (iPad 13", 2064x2752) in Czech and English.
#
# Usage: scripts/screenshots.sh <match-video.mp4>
# Use real match footage: the screenshots show it. Output: AppStore/screenshots/<lang>/*.png
set -euo pipefail
cd "$(dirname "$0")/.."

VIDEO="${1:?Usage: scripts/screenshots.sh <match-video.mp4>}"
VIDEO="$(cd "$(dirname "$VIDEO")" && pwd)/$(basename "$VIDEO")"
DEVICE="iPad Pro 13-inch (M5)"
BUNDLE="app.playmaker.Playmaker"

SIM=$(xcrun simctl list devices available | grep "$DEVICE (" | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3

xcodegen generate -q
xcodebuild -scheme Playmaker -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath build build -quiet
APP=build/Build/Products/Debug-iphonesimulator/Playmaker.app

shoot() { # lang name args...
  local lang=$1 name=$2; shift 2
  xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$SIM" "$BUNDLE" -AppleLanguages "($lang)" -AppleLocale "${lang}_CZ" -seedVideo "$VIDEO" -seedCount 8 "$@" >/dev/null
  sleep 12
  mkdir -p "AppStore/screenshots/$lang"
  xcrun simctl io "$SIM" screenshot "AppStore/screenshots/$lang/$name.png" >/dev/null
  echo "AppStore/screenshots/$lang/$name.png"
}

for lang in cs en; do
  xcrun simctl uninstall "$SIM" "$BUNDLE" 2>/dev/null || true
  xcrun simctl install "$SIM" "$APP"
  shoot $lang 1-library
  shoot $lang 2-analysis -openFirst YES -demoDrawings YES
  shoot $lang 3-live -startLive YES
done
