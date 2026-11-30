#!/bin/zsh
# shoot.sh <sim> <ipad|iphone> <lang> <name> <wait> <fresh:yes|no> <seedCount> [rotate] args...
SIM=$1 KIND=$2 LANGC=$3 NAME=$4 WAIT=$5 FRESH=$6 COUNT=$7 ROT=$8; shift 8
B=cz.mikolas.coachframe
F=${FOOTAGE:?set FOOTAGE to the match video}
APP=${APP:-$(cd "$(dirname "$0")/../.." && pwd)/build/Build/Products/Debug-iphonesimulator/Coachframe.app}
OUT=${PROMO_DIR:?set PROMO_DIR}/shots/$KIND/$LANGC
mkdir -p $OUT
LOC=$([[ $LANGC == cs ]] && echo cs_CZ || echo en_US)
xcrun simctl terminate $SIM $B 2>/dev/null
if [[ $FRESH == yes ]]; then
  xcrun simctl uninstall $SIM $B; xcrun simctl install $SIM $APP
  xcrun simctl launch $SIM $B -seedVideo $F -seedCount $COUNT -AppleLanguages "($LANGC)" -AppleLocale $LOC >/dev/null
  sleep $(( 4 + COUNT * 2 )); xcrun simctl terminate $SIM $B
fi
xcrun simctl launch $SIM $B -seedVideo $F -seedCount $COUNT -AppleLanguages "($LANGC)" -AppleLocale $LOC "$@" >/dev/null
sleep $WAIT
xcrun simctl io $SIM screenshot $OUT/$NAME.png >/dev/null 2>&1
if [[ $ROT != none ]]; then sips -r $ROT $OUT/$NAME.png >/dev/null; fi
echo "$KIND/$LANGC/$NAME"
