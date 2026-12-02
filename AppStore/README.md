# Vydání do App Store

Co je v appce hotové:

- ikona 1024×1024 (`scripts/make_icon.py`);
- privacy manifest (`PrivacyInfo.xcprivacy`): místo na disku, uptime systému, UserDefaults;
- deklarace šifrování (`ITSAppUsesNonExemptEncryption = NO`);
- texty oprávnění cs/en;
- iPad a iPhone (iPhone hlavně jako kamera pro iPad), kategorie Sport. Na iPhonu je rozbor,
  živý režim i tabule přizpůsobené úzké obrazovce (tabule se na výšku otočí);
- verze `1.0` (build `1`);
- release build bez ladicího kódu.

Zbývá udělat ručně tohle, v tomto pořadí.

## 1. Před prvním spuštěním na iPadu (nevratné)

- [x] Bundle ID `cz.mikolas.coachframe`, iCloud kontejner `iCloud.cz.mikolas.coachframe`.
      Kontejner se při prvním podepsaném buildu zaregistruje a **nejde smazat ani přejmenovat**.

## 2. Weby (URL pro App Store Connect)

- [x] Kontaktní e-mail v `docs/` (larpcorp@seznam.cz).
- [x] Weby běží na GitHub Pages z repa `M1ko20/coachframe` (větev `main`, složka `/docs`).
  - Support URL: `https://m1ko20.github.io/coachframe/`
  - Privacy Policy URL: `https://m1ko20.github.io/coachframe/privacy.html`

## 3. iCloud (bez tohohle nebudou v App Store verzi fungovat Týmy)

- [ ] Spustit appku z Xcode na iPadu, vytvořit tým a v něm složku, nasdílet do něj zápas se značkami,
      klip, taktickou tabuli a playlist, otevřít je a jednu věc přesunout do složky.
      Tím se v CloudKitu (prostředí Development) vytvoří schéma se všemi typy a poli.
- [ ] V [CloudKit Console](https://icloud.developer.apple.com) › kontejner › Schema zkontrolovat typy a pole:
  - `Team`: `name`
  - `Video`: `title`, `kind`, `duration`, `recordedAt`, `annotations`, `video`, `thumbnail`, `folder`, `markers`
  - `Folder`: `name`, `parent`
  - `Board`: `title`, `steps`, `layout`, `speed`, `folder`
  - `Playlist`: `title`, `items`, `folder`
- [ ] **Deploy Schema Changes to Production.** Musí to proběhnout před odesláním buildu ke schválení.
- [ ] Vyzkoušet Týmy na dvou zařízeních se dvěma různými Apple ID (pozvánka, sdílení, úprava kresby).

## 4. App Store Connect › nová aplikace

| Pole | Hodnota |
|---|---|
| Platforma | iOS (iPad i iPhone) |
| Název | cs `Coachframe`, en `Coachframe: Video Coach` (anglické „Coachframe“ už je obsazené). Appka je založená 30. 11. 2026, Apple ID 6841176680 |
| Primární jazyk | čeština |
| Bundle ID | viz bod 1 |
| SKU | `coachframe-ipad` |
| Kategorie | Sport (sekundární: Produktivita) |
| Cena | podle tebe |
| Dostupnost na Macu | doporučuji vypnout („iPad app on Mac“), na Macu to není vyzkoušené |

### Další povinná pole v App Store Connect
- **Copyright:** `2026 <tvoje jméno>`.
- **Content Rights:** appka neobsahuje obsah třetích stran („No“).
- **Digital Services Act (EU):** App Store Connect › Business › nastavit, jestli jsi „trader“ (obchodník).
  Pro placenou appku nebo podnikání to je „trader“ a tvoje kontaktní údaje se v EU zobrazí v App Storu.
  Pro zdarma a bez podnikání můžeš zvolit „non-trader“. Bez vyplnění se appka v EU nezveřejní.
- **App Review Information:** jméno, telefon a e-mail pro recenzenta (vidí je jen Apple),
  „Sign-in required“ vypnuté.
- **Dostupnost na Apple Vision Pro a Macu:** vypnout, není to tam vyzkoušené.
- **Poznámky pro recenzenta:** stránka `https://m1ko20.github.io/coachframe/review.html` (`docs/review.html`)
  s videem (`docs/media/coachframe-demo.mp4`, zatím promo video, předělá se) a postupem, jak zkusit živý
  režim bez kamery a bez druhého zařízení. Do App Review Information › Notes dát odkaz a krátce:
  „No sign-in. Live mode can be tried with ‘Video file as camera’. Steps and a video: <odkaz>“.

### Ochrana soukromí aplikace
- **Data Not Collected.** Vývojář nic nesbírá. Videa zůstávají v zařízení a v iCloudu uživatelů (CloudKit),
  ke kterému vývojář nemá přístup. Odpovídá tomu i `PrivacyInfo.xcprivacy`.

### Věkové hodnocení
- Všechny kategorie obsahu: **žádné**.
- Uživatelský obsah / komunikace: **ne veřejně**. Sdílení je jen v soukromých týmech mezi pozvanými trenéry,
  žádný chat, žádný veřejný profil ani vyhledávání lidí.
- Webový prohlížeč, hazard, reklamy, nákupy v aplikaci: ne.
- Výsledek by měl být 4+.

### Texty: čeština

**Podtitul** (max. 30 znaků): `Rozbor videa pro trenéry`

**Propagační text:**
> Klip posledních 30 sekund jedním klepnutím přímo na střídačce. Kreslete do videa a sdílejte rozbory s celým trenérským týmem.

**Popis:**
> Coachframe je nástroj na rozbor videa pro trenéry. Je postavený pro iPad a Apple Pencil.
>
> ŽIVĚ NA STŘÍDAČCE
> • Nahrávejte zápas kamerou iPadu, USB-C kamerou nebo iPhonem na tribuně (bezdrátově, bez internetu)
> • Jedním klepnutím přehrajete posledních 10, 20, 30 nebo 60 sekund a nahrávání přitom běží dál
> • Rychlé značky: gól, šance, chyba, přesilovka, oslabení, nebo vlastní
> • Statistiky zápasu ze značek: skóre, počty a kdy se co stalo
> • Celý zápas i všechny klipy se ukládají průběžně
>
> ROZBOR
> • Krokování po jednotlivých snímcích, zpomalení až na 0,25×, opakování úseku, přiblížení
> • Kreslení přímo do videa: čáry, šipky, kruhy, obdélníky, text, volná čára
> • Nahrajte rozbor se svým hlasem a pošlete ho hráčům jako video
> • Sestřih ze značek jedním klepnutím (všechny góly, oslabení…)
> • Reflektor, který se sám drží na vybraném hráči
> • Taktická tabule s florbalovým hřištěm, žetony hráčů a animací rozestavení
> • Playlist na poradu: klipy jeden po druhém přes celou obrazovku
> • Ovládání prstem i Apple Pencilem, klávesové zkratky
>
> TRENÉRSKÝ TÝM
> • Založte tým a pozvěte další trenéry
> • Sdílejte zápasy a klipy i s kresbami, všichni vidí totéž
> • Bez registrace a bez našeho serveru: vše běží přes váš iCloud
>
> Vaše videa patří vám. Zůstávají ve vašem iPadu a v iCloudu vašeho týmu.
>
> Ukázkové záběry: Jiří Zelenka, CC BY-SA 4.0

**Klíčová slova** (max. 100 znaků):
`trenér,video,rozbor,florbal,hokej,fotbal,klip,taktika,kreslení,zápas,analýza,sport,tým,střídačka`

### Texty: English

**Subtitle:** `Video analysis for coaches`

**Promotional text:**
> Replay the last 30 seconds right on the bench with one tap. Draw on video and share analyses with your whole coaching staff.

**Description:**
> Coachframe is a video analysis tool for coaches, built for iPad and Apple Pencil.
>
> LIVE ON THE BENCH
> • Record the match with the iPad camera, a USB-C camera or an iPhone in the stands (wireless, no internet needed)
> • One tap replays the last 10, 20, 30 or 60 seconds while recording continues
> • Quick markers: goal, chance, mistake, power play, penalty kill, or your own
> • Match statistics from your markers: score, counts and when it happened
> • The whole match and every clip are saved as you go
>
> ANALYSIS
> • Frame-by-frame stepping, slow motion down to 0.25×, loops, zoom
> • Draw on the video: lines, arrows, circles, rectangles, text, freehand
> • Record an analysis with your voice and send it to players as a video
> • Highlight reels from your markers in one tap (all goals, penalty kills…)
> • A spotlight that follows the player you pick
> • Tactics board with a floorball rink, player tokens and animated plays
> • Playlists for team meetings: clips one after another, full screen
> • Finger, Apple Pencil and keyboard shortcuts
>
> COACHING STAFF
> • Create a team and invite other coaches
> • Share matches and clips with their drawings, so everyone sees the same thing
> • No sign-up and no server of ours: it all runs on your iCloud
>
> Your videos are yours. They stay on your iPad and in your team's iCloud.
>
> Sample footage: Jiří Zelenka, CC BY-SA 4.0

**Keywords:**
`coach,video,analysis,floorball,hockey,soccer,clip,tactics,telestrator,match,sports,team,bench,replay`

### Poznámky pro recenzenta (App Review Information › Notes)
> No account or sign-in is needed.
> Library: import any video (Matches › +) to try the analysis tools: frame stepping, speeds, drawing.
> Live mode: tap “Record a match” at the bottom of the sidebar and choose the built-in camera. If you cannot point
> the camera at anything useful, choose “Video file as camera” and pick any video: it plays as a live camera feed.
> Tap “Replay” to open the last seconds while recording continues.
> iPhone as camera: open the app on an iPhone, tap “Use as camera”, then on the iPad choose “Record a match” and pick
> the iPhone; confirm on the iPhone. This needs two devices; the connection is direct (Multipeer Connectivity).
> Teams use the reviewer's own iCloud account (CloudKit sharing). Create a team in the sidebar, then touch and hold
> a video and choose “Share to team”. Inviting needs a second Apple ID; all data stays in iCloud and the developer
> has no server.

## 5. Screenshoty, náhled a promo video

Hotové soubory jsou v `AppStore/media/` (negitují se):

- `app-icon-1024.png`: ikona 1024×1024, PNG bez průhlednosti a se čtvercovými rohy (rohy zaobluje Apple).
  Stejná jako v appce; App Store Connect si ji bere z buildu, soubor je pro web, prezentace a ruční nahrání.
  Znovu: `python3 scripts/make_icon.py AppStore/media/app-icon-1024.png`.
- `screenshots/ipad/{cs,en}/01…06.png`: iPad 13" (2752×2064, na šířku), nadpis a obrazovka appky.
  Pořadí: rozbor, živě, reflektor, tým, tabule, statistiky. Fotí se `scripts/promo/shoot.sh … 90` (s otočením)
  a rámují `scripts/frame_screenshots.py`. Simulátor musí být ručně otočený na šířku (⌘→), appka se sama
  otočit nedá. Scény: `-openFirst YES -seekTo 9 -demoDrawings YES`; `-startLive YES -autoMarkers 20` (čekat 32 s);
  `-openFirst YES -seekTo 5 -demoSpotlight 0.67,0.72 -holdSpotlight YES`; `-demoTeam YES` (bez čisté instalace);
  `-openBoard YES -boardStep 2`; `-openFirst YES -demoMarkers YES -openStats YES`.
- `screenshots/iphone/{cs,en}/01…05.png`: iPhone 6,9" (1320×2868).
- `screenshots/iphone-6.3/{cs,en}/`: totéž zmenšené na 1206×2622. App Store Connect teď u iPhonu chce
  „medium display“ (6,1"/6,3") a 6,9" rozměry odmítá.
- `app-preview-ipad-13.mp4`: náhled do App Storu pro iPad (1600×1200, 24 s, záznam appky s hudbou).
  `app-preview-ipad-13-upload.mp4` je totéž pod 10 MB pro nahrání přes prohlížeč.
  App Store Connect › verze › App Previews and Screenshots › iPad 13" (u cs i en).
- `coachframe-promo-cs.mp4`, `coachframe-promo-en.mp4`: promo na sdílení (1920×1080, 52 s, s hudbou): příběh jednoho trenérského dne od kamery na tribuně po rozbor v mobilech hráčů.
- `creative/header.png` (21:9, 3840×1646) a `creative/search.png` (3:2, 3240×2160): creative assets pro header
  produktové stránky a výsledky hledání. Ostrý záběr přes celou plochu a kresby jako v appce (reflektor, přihrávka,
  šipka) v bezpečné zóně, kterou Apple ukáže i na iPhonu. Bez textu, takže platí pro všechny jazyky. Nahrávají se
  v Asset Library › + › Upload Creative Assets, pak „Add for Review“ a ve verzi › Header and Search Results přiřadit
  (u verze, která zrovna nečeká na schválení). Znovu:
  `python3 scripts/make_creative.py <záběry ze zápasu.mp4> AppStore/media/creative` (body kreseb jsou pro záběr v 9. s).
- `coachframe-music.wav`: hudba z prom (vlastní syntéza, `scripts/promo/music.py`, bez licence).

Jak je vyrobit znovu (třeba s vlastním záznamem zápasu): `scripts/promo/README.md`.

**Záběry:** video „Florbal T.J.Sklo Bohemia Světlá n Sázavou 01“, autor Jiří Zelenka,
Wikimedia Commons, licence **CC BY-SA 4.0**. Licence dovoluje i komerční použití, ale:
- je potřeba uvést autora a licenci (promo to má v závěru; u App Storu dej do popisu
  řádek „Ukázkové záběry: Jiří Zelenka, CC BY-SA 4.0“);
- upravené dílo (promo, screenshoty s kresbami) se šíří pod stejnou licencí CC BY-SA;
- na záběrech jsou skuteční hráči a kluby. Licence autora nepokrývá jejich souhlas s propagací.
  Pro jistotu je lepší nahradit je vlastním záznamem se souhlasem týmu.

## 6. Build a odeslání

- [ ] Xcode › Product › Archive (schéma Coachframe, zařízení „Any iOS Device“).
- [ ] Organizer › Distribute App › App Store Connect › Upload.
- [ ] Nejdřív TestFlight: vyzkoušet na iPadu včetně Týmů s produkčním iCloudem.
- [ ] Na skutečném iPhonu projít všechno, co recenzent zkusí: knihovnu, import videa, rozbor, tabuli
      na výšku i na šířku, nahrání zápasu kamerou iPhonu a „Použít jako kameru“.
      Pád nebo nefunkční tlačítko = zamítnutí (Guideline 2.1).
- [ ] V App Store Connect přiřadit build, vyplnit všechno výše a odeslat ke schválení.

Před každou další verzí zvýšit `MARKETING_VERSION` nebo `CURRENT_PROJECT_VERSION` v `project.yml`.
