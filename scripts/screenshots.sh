#!/bin/zsh
# App Store screenshots for iPad 13" and iPhone 6.9" in Czech and English.
#
# Usage: scripts/screenshots.sh <match-video.mp4>
# Use real match footage: the screenshots show it. Output: AppStore/screenshots/<ipad|iphone>/<lang>/*.png
set -euo pipefail
cd "$(dirname "$0")/.."

VIDEO="${1:?Usage: scripts/screenshots.sh <match-video.mp4>}"
VIDEO="$(cd "$(dirname "$VIDEO")" && pwd)/$(basename "$VIDEO")"
BUNDLE="cz.mikolas.coachframe"
# App Store sizes: iPad 13" (2064x2752) and iPhone 6.9" (1320x2868).
DEVICES=("iPad Pro 13-inch (M5)" ipad "iPhone 17 Pro Max" iphone)

xcodegen generate -q

for (( i = 1; i <= ${#DEVICES}; i += 2 )); do
  DEVICE=${DEVICES[i]}; KIND=${DEVICES[i+1]}
  SIM=$(xcrun simctl list devices available | grep "$DEVICE (" | head -1 | grep -oE '[0-9A-F-]{36}')
  xcrun simctl boot "$SIM" 2>/dev/null || true
  xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
  xcodebuild -scheme Coachframe -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath build build -quiet
  APP=build/Build/Products/Debug-iphonesimulator/Coachframe.app

  shoot() { # lang name args...
    local lang=$1 name=$2; shift 2
    xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$SIM" "$BUNDLE" -AppleLanguages "($lang)" -AppleLocale "${lang}_CZ" -seedVideo "$VIDEO" -seedCount 8 "$@" >/dev/null
    sleep 12
    mkdir -p "AppStore/screenshots/$KIND/$lang"
    xcrun simctl io "$SIM" screenshot "AppStore/screenshots/$KIND/$lang/$name.png" >/dev/null
    echo "AppStore/screenshots/$KIND/$lang/$name.png"
  }

  for lang in cs en; do
    xcrun simctl uninstall "$SIM" "$BUNDLE" 2>/dev/null || true
    xcrun simctl install "$SIM" "$APP"
    shoot $lang 1-library
    shoot $lang 2-analysis -openFirst YES -demoDrawings YES
    shoot $lang 3-live -startLive YES
    shoot $lang 4-board -openBoard YES
    [[ $KIND == iphone ]] && shoot $lang 5-camera -cameraMode YES
  done
done
