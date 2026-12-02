#!/bin/zsh
# scene.sh <sim> <name> <seconds> <fresh:yes|no> <seedCount> <lang> args...
SIM=$1 NAME=$2 SECS=$3 FRESH=$4 COUNT=$5 LANGC=$6; shift 6
B=cz.mikolas.coachframe
F=${FOOTAGE:?set FOOTAGE to the match video}
APP=${APP:-$(cd "$(dirname "$0")/../.." && pwd)/build/Build/Products/Debug-iphonesimulator/Coachframe.app}
OUT=${PROMO_DIR:?set PROMO_DIR}/raw
xcrun simctl terminate $SIM $B 2>/dev/null
if [[ $FRESH == yes ]]; then
  xcrun simctl uninstall $SIM $B; xcrun simctl install $SIM $APP
  xcrun simctl privacy $SIM grant microphone $B 2>/dev/null
  # Seed once without recording.
  xcrun simctl launch $SIM $B -seedVideo $F -seedCount $COUNT -AppleLanguages "($LANGC)" -AppleLocale ${LANGC}_CZ >/dev/null
  sleep $(( 4 + COUNT * 2 )); xcrun simctl terminate $SIM $B
fi
xcrun simctl io $SIM recordVideo --codec=h264 --force $OUT/$NAME.mov 2>/dev/null &
REC=$!
sleep 1.5
xcrun simctl launch $SIM $B -seedVideo $F -seedCount $COUNT -AppleLanguages "($LANGC)" -AppleLocale ${LANGC}_CZ "$@" >/dev/null
sleep $SECS
kill -INT $REC; wait $REC 2>/dev/null
echo "$NAME done"
