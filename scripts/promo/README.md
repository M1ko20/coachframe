# Promo video, App Store preview and screenshots

Everything is recorded from the simulator (DEBUG build) with a real match video.

```sh
export FOOTAGE=~/Movies/match.mp4      # landscape match footage you may publish
export PROMO_DIR=/tmp/coachframe-promo
IPAD=$(xcrun simctl list devices available | grep "iPad Pro 13-inch (M5) (" | head -1 | grep -oE '[0-9A-F-]{36}')
IPHONE=$(xcrun simctl list devices available | grep "iPhone 17 Pro Max (" | head -1 | grep -oE '[0-9A-F-]{36}')
xcodebuild -scheme Coachframe -destination "platform=iOS Simulator,id=$IPAD" -derivedDataPath build build
```

The demo drawings (`DebugSeed.demoAnnotations`) and the spotlight point are placed
for the bundled footage 9 s in; with other footage pick new points (`-seekTo`,
`-demoSpotlight x,y`, normalized) and move the drawings.

## Scenes for the promo (`raw/*.mov`)

```sh
scripts/promo/scene.sh $IPAD draw 17 yes 1 cs -landscape YES -openFirst YES -seekTo 9 -demoDraw YES
scripts/promo/scene.sh $IPAD spotlight 20 yes 1 cs -landscape YES -openFirst YES -seekTo 9 -demoSpotlight 0.306,0.51
scripts/promo/scene.sh $IPAD live 16 yes 1 cs -landscape YES -startLive YES -autoClipAfter 8
scripts/promo/scene.sh $IPAD stats 10 yes 1 cs -landscape YES -openFirst YES -demoMarkers YES -openStats YES
scripts/promo/scene.sh $IPAD board 11 no 1 cs -landscape YES -openBoard YES -playBoard YES
scripts/promo/scene.sh $IPAD present 16 yes 1 cs -landscape YES -demoPlaylist YES -present YES
```

The camera scene records both simulators at once: the iPhone with
`-cameraMode YES -autoAccept YES -landscape YES -seedVideo $FOOTAGE` into `raw/phone.mov`,
the iPad with `-livePeer YES -landscape YES` into `raw/peer.mov`
(`xcrun simctl io <sim> recordVideo --codec=h264`).

Then `python3 scripts/promo/compose.py cs` (and `en`) writes `out/coachframe-promo-<lang>.mp4`
(1920×1080) and `out/app-preview-ipad-13.mp4` (1600×1200, App Store app preview).
Cut points per scene are in `SCENES` and `PREVIEW`; check them against the recordings.

## Screenshots

```sh
for L in cs en; do
  scripts/promo/shoot.sh $IPAD ipad $L 6-library 4 yes 8 90 -landscape YES
  scripts/promo/shoot.sh $IPAD ipad $L 4-board 5 no 8 90 -landscape YES -openBoard YES
  scripts/promo/shoot.sh $IPAD ipad $L 2-live 10 yes 1 90 -landscape YES -startLive YES
  scripts/promo/shoot.sh $IPAD ipad $L 5-stats 7 no 1 90 -landscape YES -openFirst YES -demoMarkers YES -openStats YES
  scripts/promo/shoot.sh $IPAD ipad $L 3-spotlight 14.5 yes 1 90 -landscape YES -openFirst YES -seekTo 9 -demoSpotlight 0.306,0.51
  scripts/promo/shoot.sh $IPAD ipad $L 1-analysis 7 yes 1 90 -landscape YES -openFirst YES -seekTo 9 -demoDrawings YES
  scripts/promo/shoot.sh $IPHONE iphone $L 1-home 4 yes 1 none
  scripts/promo/shoot.sh $IPHONE iphone $L 3-board 5 no 1 none -openBoard YES
  scripts/promo/shoot.sh $IPHONE iphone $L 4-live 10 no 1 none -startLive YES
  scripts/promo/shoot.sh $IPHONE iphone $L 2-analysis 7 yes 1 none -openFirst YES -seekTo 9 -demoDrawings YES
  scripts/promo/shoot.sh $IPHONE iphone $L 5-camera 6 no 1 none -cameraMode YES
done
python3 scripts/frame_screenshots.py $PROMO_DIR/shots AppStore/media/screenshots
```

The live view shows the footage file name as the camera name: name the file `iPad.mp4`
(iPhone shots: `iPhone.mp4`).
