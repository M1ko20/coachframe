# Coachframe

Nativní iPad appka pro florbalové trenéry: rozbor videa (kreslení, krokování po
snímcích, nahrání rozboru s hlasem), **živé klipy ze zápasu** („posledních 30 s“
jedním klepnutím na střídačce) a **sdílení videí mezi trenéry bez vlastního
serveru** (přes iCloud trenérů).

Funkční předloha rozboru videa je webová appka
https://github.com/M1ko20/video_coach_player. UX a pravidla přebíráme z ní, kód
píšeme nativně znovu.

## Rozhodnutí (neměnit bez domluvy)

- **Platforma:** jen Apple. Primárně iPad (iPadOS 17+). Appka je universal:
  iPhone slouží hlavně jako kamera pro iPad (a otevírá se na sidebaru s touto
  volbou). Layout nesmí iPad natvrdo předpokládat.
- **Stack:** Swift 6 (strict concurrency), SwiftUI, Observation (`@Observable`),
  AVFoundation, SwiftData pro metadata, CloudKit pro sdílení. Žádné závislosti
  třetích stran bez domluvy. Výjimkou bude později RTSP knihovna pro IP kameru.
- **Žádný vlastní backend ani úložiště.** Videa leží na zařízení a ve sdíleném
  iCloudu trenérů (CloudKit shared database). Nic nenahráváme na náš server.
- **Hráči appku nemají.** Videa dostávají exportem (share sheet: WhatsApp,
  Messenger, Soubory…) jako MP4 (H.264/HEVC + AAC).
- **Jazyk UI:** čeština a angličtina přes String Catalog (`Localizable.xcstrings`).
  Žádné natvrdo napsané texty v UI. Kód, identifikátory a commity anglicky.
- **Distribuce:** zatím Xcode/TestFlight, App Store později. Developer účet existuje.

## Projekt

- Xcode projekt se generuje přes **XcodeGen** z `project.yml`. `.xcodeproj` se
  needituje ručně a necommituje (`brew install xcodegen`, pak `xcodegen generate`).
- Build: `xcodebuild -scheme Coachframe -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build`
- Testy: `xcodebuild ... test` (Swift Testing, `import Testing`).
- **Simulátor nemá kameru.** Pro vývoj existuje `FileVideoSource`, který přehrává
  testovací video jako živý zdroj. Celý živý režim se musí dát vyzkoušet v simulátoru.

```
Coachframe/
  App/            vstup appky, navigace, prostředí (dependency container)
  Library/        knihovna zápasů a klipů, SwiftData modely
  Player/         přehrávač: AVPlayer controller, timeline, frame scrubber, transport
  Annotations/    model kreseb, nástroje, overlay, výběr, undo/redo
  Recording/      nahrání rozboru (video + kresby + hlas) → MP4
  Live/           živý režim: zdroje videa, segmentový zápis, buffer, klipy, značky
  Sharing/        CloudKit týmová knihovna, export přes share sheet
  Board/          taktická tabule (prázdné florbalové hřiště + kresby)
  UI/             sdílené komponenty a styly
  Resources/      Localizable.xcstrings, assets
CoachframeTests/
```

## Architektura

### Přehrávač (port z video_coach_player)
- `PlayerController` obaluje `AVPlayer`. Aktuální čas **nejde přes SwiftUI stav**:
  playhead a časový údaj se aktualizují přes periodic time observer nebo
  `CADisplayLink` přímo, aby přehrávání nevyvolávalo překreslování celého view.
- Seeky se slučují: když dekodér ještě pracuje, drží se jen poslední požadovaná
  pozice (`seek(to:toleranceBefore:.zero,toleranceAfter:.zero)` + coalescing).
- Krokování po snímcích přes `AVPlayerItem.step(byCount:)`. Frame scrubber
  (pravítko s ryskou na snímek) bez náhledů, kvůli výkonu.
- Rychlosti 0.25×–2×, smyčka úseku (A–B).

### Vstup na videu
- `StageInput` (UIKit) hlásí první dotyk a rozlišuje Pencil od prstu. Pinch
  a posun dvěma prsty dělají zoom (`StageZoom`, čistý typ s testy).
- Pravidla: Pencil vždy kreslí. Prst kreslí, pokud není zapnuté „Kreslit jen
  Apple Pencilem“; jinak prst posouvá přiblížený obraz, tahem do stran krokuje
  snímky a klepnutím pouští nebo zastavuje video.
- Logika kreslení je v `AnnotationInteraction` (bez UI), vykreslení
  v `AnnotationCanvas`.

### Kresby
- Vektorové tvary: volná čára, čára, šipka, kruh (vždy kulatý, kreslí se ze
  středu), obdélník, text, žeton hráče (tabule), reflektor (video).
- Reflektor (`.spotlight`): klepnutí na hráče spustí Vision `VNTrackObjectRequest`
  (`SpotlightTracker`) až 8 s dopředu. Klíče jsou v čase klipu. Renderer kreslí jen
  „zmrazené“ kresby (`frozen(at:)`), takže plátno, nahrávání i export ukazují totéž.
  Export kreslí reflektor po snímcích jen tehdy, když nějaký je. 8 barev, 4 tloušťky, styl plná / čárkovaná / tečkovaná.
  Každý nástroj si pamatuje vlastní styl.
- **Souřadnice normalizované 0–1 vůči snímku videa**, tloušťky v tisícinách
  výšky videa. Overlay leží přesně nad `videoRect` (aspect-fit), takže kresby
  při změně layoutu nebo rotaci neujedou.
- Kresby se mění **jen přes `AnnotationStore`** (add, replace, remove, clear,
  undo, redo). Rozdělané gesto žije mimo store a do historie jde jako jedna změna.
- Ovládání prstem i Apple Pencilem (pencil kreslí, prst může posouvat, pokud
  je to zapnuté). Ovládací prvky dimenzované na prst, tedy aspoň 44 pt.

### Nahrání rozboru a export (`Recording/`)
- `AnalysisRecorder` běží na `CADisplayLink` (30 fps). Bere aktuální snímek
  z `AVPlayerItemVideoOutput` (`PlayerController.beginFrameCapture`) a kresby
  včetně rozdělané (`AnnotationInteraction.visibleAnnotations`). `RecordingEngine`
  je skládá do `CVPixelBuffer` (Core Image a `AnnotationRenderer`) a zapisuje
  H.264 MP4 s hlasem z mikrofonu. Během nahrávání jde pauzovat, krokovat i kreslit.
- Hlas: `AVAudioEngine` tap s časy podle host clocku. `AVCaptureSession` pro audio
  v simulátoru nefunguje (-12782). Zvuk videa se do rozboru nebere, přehrávač
  je během nahrávání ztlumený (jinak by se v mikrofonu ozýval).
- Výsledek je `Clip` s `kind == .analysis` a vlastním souborem.
- Export pro hráče (`VideoExporter`, `ExportCenter`): okno klipu a kresby
  vypálené přes `AVVideoComposition` s Core Image. Bez kreseb se kopíruje bez
  překódování. Sdílení přes `UIActivityViewController` z nejvyššího presentovaného
  controlleru, takže funguje i nad full-screen rozborem.
- ReplayKit nepoužíváme, protože by nahrál i UI.

### Živý režim (klip „posledních N s“)
- `VideoSource` je protokol, který dodává `CMSampleBuffer` (video + audio)
  s časovými značkami. Implementace:
  1. `CaptureVideoSource`: `AVCaptureSession`, vestavěná kamera **nebo USB-C
     kamera** (`AVCaptureDevice.DeviceType.external`). **Začínáme tímhle.**
  2. `FileVideoSource`: testovací soubor jako živý zdroj (simulátor, testy).
  3. ✅ `RTSPVideoSource`: IP kamera (`Live/RTSP/`), vlastní implementace bez knihovny.
     RTSP přes TCP s RTP prokládaným ve spojení, H.264 i H.265, přihlášení Basic
     i Digest. Snímky se skládají z RTP (`VideoDepacketizer`, čistý typ s testy) a
     zapisují **bez překódování**. Čas kamery převádí `RTPClock` (pomalu dorovnává
     drift). Po výpadku se sama znovu připojí. Zvuk z kamery zatím ne. Heslo je
     v Keychainu.
  4. ✅ `PeerVideoSource`: iPhone (nebo iPad) na tribuně přes Multipeer
     (`Live/Remote/`). Telefon (`CameraBroadcaster`, „Použít jako kameru“) kóduje
     H.264 (klíčový snímek každou 1 s, bez B-snímků) a posílá `CameraPacket`y.
     iPad (`H264Depacketizer`) je převede na svůj host clock a `SegmentWriter`
     je zapisuje **bez překódování** (passthrough). Připojení se potvrzuje na
     telefonu. Po výpadku se iPad sám znovu připojí, jakmile telefon uvidí.
- `SegmentWriter`: `AVAssetWriter` s `outputFileTypeProfile = .mpeg4AppleHLS`
  a `preferredOutputSegmentInterval` ≈ 1 s. Delegate dostává fMP4 segmenty a ty
  se ukládají na disk (`init.mp4` + `seg_00001.m4s`…) spolu s indexem časů.
  - **Celý zápas = všechny segmenty.** Záznam zápasu se neztratí, ani když appka
    spadne: zapsané segmenty zůstávají platné.
  - **Klip = init + segmenty pokrývající posledních N s**, spojené bytově do
    jednoho fMP4. Je to okamžité, bez transkódování. Přesný ořez se dělá
    `timeRange` při přehrávání nebo exportu.
- Tlačítko klipu: přednastavené délky (10 / 20 / 30 / 60 s, výchozí 30 s).
  Klip se hned otevře v přehrávači s kreslením a **nahrávání pořád běží na pozadí**.
- Rychlé značky během zápasu (gól, šance, chyba v obraně, přesilovka…, dají se
  upravit): klepnutí uloží čas, později se z něj dá vyrobit klip.
- Během živého režimu: `isIdleTimerDisabled = true`, sledovat teplotu
  (`ProcessInfo.thermalState`), volné místo a baterii, při problému varovat.
  Přerušení (hovor, zamknutí) nesmí zničit už zapsané segmenty.
- Když kamera 3 s nepošle snímek (`FrameClock`), střídačka vidí varování.
  Po přerušení nahrávání samo pokračuje a v záznamu je mezera (zamrzlý snímek).
- `CaptureVideoSource` zapíná `isMultitaskingCameraAccessEnabled`, takže
  nahrává i ve Split View a ve Stage Manageru.
- `Match.isLiveRecording` je true během zápisu. Když appka spadne nebo ji
  někdo zavře, `LiveRecovery` při dalším spuštění dopočítá délku a náhled.
  Bere jen zápasy založené před spuštěním appky. Databáze se během zápasu
  ukládá každých 10 s.

### Klipy, sestřihy, tabule
- `Clip.kind`: `clip` (okno do zápasu, jde oříznout `TrimBar`em, ±15 s kolem
  původního okna), `analysis` (nahraný rozbor, vlastní soubor), `reel`
  (sestřih ze značek, vlastní soubor).
- Sestřih: `ReelPlanner.parts` dělá okna kolem značek (sloučí překryvy),
  `VideoExporter.exportReel` je spojí přes `AVMutableComposition` bez překódování.
- Značky jde přidávat i při rozboru (vlaječka v horní liště), nejen živě. U každého typu se
  vybírá délka klipu (10–60 s, `MarkerClipWindow`, končí 4 s po značce) a klip se hned uloží
  do Klipů s potvrzením, nebo „Jen značka“.
- Typy značek (`MarkerCatalog`, UserDefaults): vestavěné (`MarkerKind`) jde přejmenovat
  a skrýt, vlastní i smazat. `Marker.kindRaw` je id typu, `Marker.name` si drží název
  pro případ smazaného typu.
- Statistiky zápasu (`MarkerStats` čistý typ, `MatchStatsSheet`): skóre z gólových značek,
  počet a časová osa pro každý typ, sdílení jako PNG, klepnutím na řádek sestřih toho typu.
- Playlist (`Playlist`, `PresentationView`): klipy v pořadí pro poradu, promítání přes
  celou obrazovku s kresbami a automatickým přechodem na další klip. Na TV jde přes
  zrcadlení (AirPlay nebo kabel).
- Taktická tabule (`Board`): hřiště kreslí `RinkRenderer` (40 × 20 m podle IFF)
  pro obrazovku, export PNG i nahraný rozbor. Kresby používají stejné nástroje
  a souřadnice jako video, poměr stran je `RinkLayout.size` (celé hřiště 42 × 22 m,
  polovina 22 × 22 m, obojí včetně okraje).
- Žetony hráčů (`.player`, nástroj jen na tabuli): klepnutí přidá další volné číslo
  dané barvy, tah posune, dvojité klepnutí změní číslo.
- Míček (`.ball`, nástroj jen na tabuli): klepnutí ho přidá, mezi kroky se posouvá jako hráč.
- Hráče a míček posune dotyk prstem i Pencilem, který na nich začne, při jakémkoli nástroji
  kromě gumy (prstem i při „Kreslit jen Apple Pencilem“). Čára začatá na hráči ho proto posune.
- Kroky tabule (`Board.steps`, `BoardAnimation` čistý typ): krok je kopie předchozího,
  hráči se stejným id se mezi kroky plynule posunou, ostatní kresby se přepnou v půlce.
  `annotationsData` je vždy první krok (náhledy).
  Na vysoké ploše (telefon nebo iPad na výšku) se hřiště otočí o 90° doprava, aby bylo co
  největší (`BoardLayout`, převod dotyků je v testech). Kresby se ukládají pořád v neotočených souřadnicích.
- Úzká šířka (`horizontalSizeClass == .compact`, iPhone na výšku): rozbor má méně tlačítek
  a zbytek v menu „…“, živý režim má obraz nahoře a ovládání pod ním.

### Knihovna a sdílení
- SwiftData modely: `Match` (zápas, soupeř, datum, zdroj), `Clip` (odkaz na
  zápas, časový rozsah, značky), `Analysis` (nahraný rozbor), `Marker`,
  `AnnotationSet`. Videa jsou soubory v `Application Support/Media/…`,
  v databázi se ukládají jen cesty.
- Sdílení mezi trenéry: **CloudKit, týmová zóna ve sdílené databázi**
  (`CKShare` + `UICloudSharingController` pro pozvání trenérů). Klipy a rozbory
  jako `CKAsset`. Celé zápasy se sdílí jen na vyžádání. Před implementací ověřit
  aktuální limity velikosti `CKAsset` a kvóty a velká videa případně dělit.
- Data zabírají místo v iCloudu trenérů, ne naše. Appka to uživateli ukazuje.
- Export pro hráče: share sheet (`ShareLink` / `UIActivityViewController`)
  s MP4. AirDrop funguje automaticky.

## Vzhled UI: profi nástroj, ne „AI slop“

Vzorem jsou profesionální video nástroje (Final Cut, LumaFusion, Hudl) a
nativní iPadOS, ne generický SaaS dashboard.

- **Video je hlavní.** Chrome (lišty, panely) je tenký, tmavý a neutrální. Video
  zabírá co nejvíc plochy. Panely nástrojů jdou schovat.
- **Tmavé téma jako výchozí** (téměř černá #0B0B0C a odstíny šedé). Barva odvádí
  pozornost od videa.
- **Jedna akcentní barva** na aktivní stav a hlavní akci: neutrální „volt“ (#D4FF3A, text na ní černý). Appka je pro všechny týmy, žádné klubové barvy ani logo. Červená je vyhrazená
  pro nahrávání a živý režim, nikde jinde se nepoužívá. Barvy kreseb jsou
  oddělené od barev UI.
- **Typografie:** SF Pro, časy a timecode `.monospacedDigit()`, jasná hierarchie
  přes velikost a váhu, ne přes barvy.
- **Ikony:** jen SF Symbols, jedna váha. Žádné emoji v UI.
- **Zakázáno:** fialovo-modré gradienty, glassmorphism všude, karty v kartách,
  zbytečné stíny a glow, přehnaně zaoblené „bubliny“, uvítací obrazovky
  „Welcome back 👋“, prázdné dashboardy s metrikami, dekorativní ilustrace,
  animace pro efekt.
- **Hustota:** spíš kompaktní a pracovní, ale dotykové cíle aspoň 44 pt. Na
  střídačce aspoň 60 pt pro hlavní akce (klip, značky), aby se trefilo i v
  rukavici nebo ve spěchu.
- **Čitelnost v hale:** vysoký kontrast, bez šedého textu na šedém.
- **Nativní vzory:** `NavigationSplitView`, systémové sheety, popovery a
  kontextová menu, nic vlastního, kde systém umí totéž. Klávesové zkratky
  pro iPad s klávesnicí.
- Prázdné stavy: jedna věta a jedna akce, bez ilustrace.
- Nové obrazovky se nejdřív navrhují (rozvržení a stavy) a teprve pak se kódují.
  Jednotné styly jsou v `UI/` (barvy, rozestupy, typografie jako tokeny),
  žádné magické hodnoty ve view.

### Týmy (implementace)
- Tým je record zóna `team-<uuid>` v privátní databázi zakladatele, sdílená
  přes zónový `CKShare` (`CKRecordNameZoneWideShare`). Pozvaní ji vidí ve
  sdílené databázi a s oprávněním „může upravovat“ do ní přidávají videa.
- Záznamy: `Team` (`name`) a `Video` (`title`, `kind`, `duration`,
  `recordedAt`, `annotations` jako JSON, `video` a `thumbnail` jako `CKAsset`).
  Klip se před nahráním vyexportuje bez překódování (passthrough).
- `SharedVideo` (SwiftData) je lokální zrcadlo seznamu. Soubor videa se stáhne
  až při prvním otevření. Kresby se při zavření rozboru nahrají zpět, a když
  dva trenéři upraví totéž, vyhrává poslední zápis.
- Pozvánky přes `UICloudSharingController`. Přijetí řeší `SceneDelegate`
  (`CKSharingSupported` v Info.plist).
- Tým: `UV56DGQ2BR`, kontejner `iCloud.cz.mikolas.coachframe`. Kontejner
  se zaregistruje při prvním podepsaném buildu na zařízení a **nedá se
  smazat ani přejmenovat**.
- Před vydáním do App Store je potřeba v CloudKit Console nasadit schéma
  z Development do Production.

## Pořadí práce

1. ✅ Kostra projektu (XcodeGen, navigace, lokalizace cs/en, SwiftData).
2. ✅ Přehrávač: otevření videa z Fotek nebo Souborů, transport, timeline, frame
   scrubber, krokování.
3. ✅ Kresby: nástroje, styly, výběr, undo/redo, ukládání.
4. ✅ Nahrání rozboru a export MP4.
5. ✅ Živý režim: `VideoSource`, `SegmentWriter`, tlačítko klipu, značky
   (`FileVideoSource` + `CaptureVideoSource`).
6. ✅ Sdílení přes CloudKit (týmy). Ověřit na dvou zařízeních se dvěma Apple ID.
7. ✅ IP kamera (RTSP). Zvuk z IP kamery (AAC přes RTP) zatím chybí.

## Zjištěno při stavbě (neměnit bez důvodu)

- Živý záznam je **jeden rostoucí fMP4 soubor** (init + fragmenty se připisují
  na konec). AVFoundation ho umí otevřít i během zápisu, takže klip je jen
  `Clip(start, end)` okno do souboru zápasu. Ověřuje to `LiveRecordingTests`.
- `SegmentWriter` **nesmí mít zvukovou stopu, když zdroj nedává zvuk**. Writer
  drží fragmenty, dokud nemají data všechny stopy, a nahrávka by se
  nedostala na disk. Proto `VideoSource.hasAudio` a `prepare(expectsAudio:)`.
- Živý náhled (`AVSampleBufferDisplayLayer`) potřebuje u každého snímku
  `buffer.sampleAttachments[0][.displayImmediately] = true` a žádný
  `controlTimebase`. Jinak zůstane černý.
- Snímky z `AVAssetReader` musí být IOSurface (`kCVPixelBufferIOSurfacePropertiesKey`).
- **SwiftData musí mít `cloudKitDatabase: .none`.** S iCloud oprávněním by
  SwiftData sama začala lokální knihovnu zrcadlit do CloudKitu, a protože
  schéma to nesplňuje, databáze se vůbec nenačte. Sdílení řeší `TeamStore`.
- `Binding(set: metoda)` s odkazem na metodu shodí Swift 6.2 kompilátor
  (IRGen crash). Je potřeba použít closure `{ metoda($0) }`.

## Ladění v simulátoru (jen DEBUG build)

Launch argumenty (`xcrun simctl launch <sim> cz.mikolas.coachframe …`):
- `-seedVideo <cesta>`: jednou naimportuje video, je to i zdroj pro živý režim
- `-seedCount <n>`: naimportuje seed video n× (test velké knihovny)
- `-openFirst YES`: otevře nejnovější zápas v rozboru
- `-startLive YES`: spustí živý režim se seed videem jako kamerou
- `-autoClipAfter <s>`: po N s udělá značku a klip a otevře ho
- `-autoMarkers <s>`: po N s přidá dvě značky (gól, šance), klipy se z nich udělají samy; běží před `-autoClipAfter`
- `-demoDrawings YES` (s `-openFirst`): ukázkové kresby
- `-autoRecord <s>` (s `-openFirst`): nahraje rozbor dlouhý N s a otevře sdílení
- `-cameraMode YES` (+ `-seedVideo`, `-autoAccept YES`): zařízení jako kamera; `-livePeer YES`: iPad nahrává z první nalezené
- `-openBoard YES`: otevře taktickou tabuli s ukázkovou kresbou; `-boardStep <n>` ji otevře na kroku n
- `-demoMarkers YES` (s `-openFirst`): ukázkové značky; `-openStats YES` otevře statistiky
- `-playBoard YES` (s `-openBoard`): přehraje kroky tabule; `-boardLayout half`: polovina hřiště
- `-demoPlaylist YES`: playlist ze dvou klipů; `-present YES` ho rovnou promítá
- `-demoTeam YES`: lokální ukázkový tým (složky, video, tabule, playlist) bez iCloudu
- `-showClips YES`: otevře sekci Klipy (složky podle zápasů), `-openClipFolder YES` rovnou nejnovější složku
- `-openClip YES`: otevře klip nejnovějšího zápasu (případně ho vytvoří), `-startTrim YES` rovnou spustí ořez
- Promo a screenshoty: `-landscape YES` (otočí appku na šířku), `-seekTo <s>`, `-demoDraw YES`
  (kreslí tah po tahu), `-demoSpotlight x,y` (s `-holdSpotlight YES` zůstane stát na snímku), `-autoPlay YES`. Postup je v `scripts/promo/README.md`.
- `-rtspURL <url>`: živý režim z IP kamery (RTSP)
- `-AppleLanguages "(cs)"`: české UI

IP kamera bez kamery: `scripts/fake_camera.py` je testovací RTSP server (H.264/H.265,
volitelně Digest). Video připravit bez B-snímků, např.
`ffmpeg -i TestMedia/sample-match.mp4 -an -pix_fmt yuv420p -c:v libx264 -bf 0 -g 30 -f h264 cam.h264`,
pak `python3 scripts/fake_camera.py cam.h264 8554 admin:heslo` a appku spustit
s `-rtspURL rtsp://admin:heslo@127.0.0.1:8554/cam`.

Testovací video: `ffmpeg -f lavfi -i testsrc=size=1920x1080:rate=30:duration=40 -f lavfi -i sine=duration=40 -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest TestMedia/sample-match.mp4`

## Překlady

- `python3 scripts/l10n_missing.py` vypíše texty z UI bez českého překladu.
- `echo '{"English": "Česky"}' | python3 scripts/l10n_add.py` je doplní. Pozor
  na existující klíče, skript je přepíše.

## App Store

Postup vydání a texty jsou v `AppStore/README.md`. Weby (podpora, zásady
ochrany soukromí) jsou v `docs/`. Ikona se generuje přes `scripts/make_icon.py`
a screenshoty přes `scripts/screenshots.sh <video>`.

- Při přidání API z kategorie „required reason“ (UserDefaults, místo na disku,
  časy souborů, …) doplnit `Coachframe/Resources/PrivacyInfo.xcprivacy`.
- Nové oprávnění: klíč v `project.yml` a český text v `InfoPlist.xcstrings`.
- Nové pole v CloudKit záznamu: po vyzkoušení nasadit schéma do Production.
- Nic nesbíráme. Kdyby přibyla analytika nebo server, je potřeba změnit
  údaje o ochraně soukromí v App Store Connect, manifest i `docs/privacy.html`.

## Pravidla pro práci

- Malé, ucelené kroky. Po každém kroku build a testy na iPad simulátoru.
- Logika (čas a snímky, geometrie kreseb, index segmentů, výběr segmentů pro
  klip) je v čistých typech bez UI a má unit testy.
- Nic se nesmí ztratit: kresby, značky a segmenty se ukládají průběžně, ne
  až při zavření.
- Výkon na střídačce je priorita: klip musí jít přehrát do ~1 s po klepnutí.
