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
# Recording an analysis with voice: recording starts first, then the drawing, then playback.
scripts/promo/scene.sh $IPAD record 26 yes 1 cs -openFirst YES -seekTo 9 -demoDraw YES -autoRecord 9
```

`record.mov` is taken with the iPad upright (the promo shows it as an iPad in portrait). The
exported analysis the app saved is the video in the players' chat: copy the newest
`Library/Application Support/Media/videos/*.mp4` from `xcrun simctl get_app_container $IPAD cz.mikolas.coachframe data`
to `raw/analysis.mp4`.

`-landscape YES` only works when the simulator iPad is not in windowed mode (iPadOS 26:
Settings › Multitasking › Full Screen Apps); otherwise iPadOS refuses programmatic rotation.

The camera scene records both simulators at once: the iPhone with
`-cameraMode YES -autoAccept YES -landscape YES -seedVideo $FOOTAGE` into `raw/phone.mov`,
the iPad with `-livePeer YES -landscape YES` into `raw/peer.mov`
(`xcrun simctl io <sim> recordVideo --codec=h264`).

Footage (all CC BY-SA 4.0, Wikimedia Commons, credited in the end card):
`FOOTAGE` gameplay by Jiří Zelenka; `BENCH` (bench and a goal, the hook) and `HANDSHAKE` (closing line)
are “Florbal T.J.Sklo Bohemia Světlá n Sázavou 02” and “Zápas T.J. Sklo Bohemia Světlá n S - Florbal
Jindřichův Hradec 22” by Pohled 111, converted with `ffmpeg -i in.webm -c:v libx264 -crf 14 -an out.mp4`.
Highlights from YouTube (e.g. Český florbal) are free to watch, not to reuse: don't put them in the promo.

```sh
FOOTAGE=… BENCH=… HANDSHAKE=… python3 scripts/promo/compose.py cs   # and en
```

writes `out/coachframe-promo-<lang>.mp4` (1920×1080, 52 s) and `out/app-preview-ipad-13.mp4`
(1600×1200, 24 s, App Store app preview). `ONLY=share python3 compose.py cs` renders one scene to `tmp-cs/`.

- Story of one coach's day, each chapter with a time of day: hook over the bench footage
  (3 lines + logo), 18:40 the iPhone in the stands is the camera, 19:27 one tap shows the last
  30 s, drawing and spotlight on the bench, 21:10 the staff gets the clip through iCloud
  (motion graphic), 22:00 the analysis is recorded with voice, 22:15 it plays in the players'
  group chat (generic chat, no brand), Monday: quick cuts of stats, board and meeting,
  then the closing line over the handshake and the end card.
- Cuts sit on the beat: 120 BPM, a bar = 2 s. `STORY` sets per scene the length, recording,
  start, speed, zoom into the screen, its focus point and an optional tap marker.
- Music: `music.py` synthesizes an original track (no samples, no licence needed) timed to the
  cut: build-up, drop when the story starts, breakdown at the closing line. `MUSIC=own.wav` uses
  your own track instead (it should be 120 BPM with the drop at 8 s).

## Short reel (`reel.py`)

A punchier 39 s cut (`out/coachframe-reel-<lang>.mp4`): hook over the bench footage, live
picture with the real bench panel (taps on Goal and Chance, then the last 30 s), the clip
opening, drawing, spotlight, the clip folder, recording with voice, the share sheet, the team,
a quick stats/board/meeting montage and the end card. Full-bleed crops of upright iPad
recordings (2064×2752); crop boxes and tap points are at the top of the timeline section.

```sh
scripts/promo/scene.sh $IPAD live 42 yes 1 cs -startLive YES -autoMarkers 20 -autoClipAfter 10
scripts/promo/scene.sh $IPAD clips 6 no 1 cs -showClips YES -openClipFolder YES   # right after live
scripts/promo/scene.sh $IPAD draw 17 yes 1 cs -openFirst YES -seekTo 9 -demoDraw YES
scripts/promo/scene.sh $IPAD spotlight 20 yes 1 cs -openFirst YES -seekTo 9 -demoSpotlight 0.306,0.51
scripts/promo/scene.sh $IPAD record 30 yes 1 cs -openFirst YES -seekTo 9 -demoDraw YES -autoRecord 9
scripts/promo/scene.sh $IPAD stats 10 yes 1 cs -openFirst YES -demoMarkers YES -openStats YES
scripts/promo/scene.sh $IPAD board 11 no 1 cs -openBoard YES -playBoard YES
scripts/promo/scene.sh $IPAD present 16 yes 1 cs -demoPlaylist YES -present YES
scripts/promo/scene.sh $IPAD team 8 yes 1 cs -demoTeam YES
BENCH=… python3 scripts/promo/reel.py cs
```

The times in `reel.py` (marker taps at 22.9 / 24.9 s, the clip opening at 36.6 s in `live.mov`)
match these runs; check them after recording again.

## Instagram Reels (`reels.py`)

Three vertical reels (1080×1920, 9–14 s) from the same recordings: `a` the last 30 s on the
bench, `b` drawing and spotlight (POV, ends with a "send it to…" line), `c` after the game
(markers → clips → voice → players and staff). The hook is readable on the first frame, text stays
in Meta's safe zone, the end is short so they loop. Covers keep the title in the middle 3:4.

```sh
BENCH=… python3 scripts/promo/reels.py cs          # or: reels.py cs a c
```

Writes `out/reels/<name>-<lang>.mp4` and `<name>-<lang>-cover.png`.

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
