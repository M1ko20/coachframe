# Vydání do App Store

Co je v appce hotové:

- ikona 1024×1024 (`scripts/make_icon.py`);
- privacy manifest (`PrivacyInfo.xcprivacy`);
- deklarace šifrování (`ITSAppUsesNonExemptEncryption = NO`);
- texty oprávnění cs/en;
- jen iPad, kategorie Sport;
- release build bez ladicího kódu.

Zbývá udělat ručně tohle, v tomto pořadí.

## 1. Před prvním spuštěním na iPadu (nevratné)

- [ ] Rozhodnout finální **bundle ID** (teď `app.playmaker.Playmaker`, podle Bedrivalu spíš `cz.mikolas.<název>`) a **iCloud kontejner**
      (teď `iCloud.app.playmaker.Playmaker`). Kontejner se při prvním podepsaném buildu zaregistruje
      a **nejde smazat ani přejmenovat**. Případnou změnu udělej v `project.yml` a v `CloudConfig.containerID`.

## 2. Weby (URL pro App Store Connect)

- [x] Kontaktní e-mail v `docs/` (larpcorp@seznam.cz).
- [ ] Zveřejnit složku `docs/`, například přes GitHub Pages (Settings › Pages › branch `main`, složka `/docs`).
  - Support URL: `https://<uzivatel>.github.io/<repo>/`
  - Privacy Policy URL: `https://<uzivatel>.github.io/<repo>/privacy.html`

## 3. iCloud (bez tohohle nebudou v App Store verzi fungovat Týmy)

- [ ] Spustit appku z Xcode na iPadu, vytvořit tým, nasdílet do něj klip a otevřít ho.
      Tím se v CloudKitu (prostředí Development) vytvoří schéma: typy `Team` a `Video` a všechna jejich pole.
- [ ] V [CloudKit Console](https://icloud.developer.apple.com) › kontejner › Schema zkontrolovat,
      že `Video` má pole `title`, `kind`, `duration`, `recordedAt`, `annotations`, `video`, `thumbnail`.
- [ ] **Deploy Schema Changes to Production.** Musí to proběhnout před odesláním buildu ke schválení.
- [ ] Vyzkoušet Týmy na dvou zařízeních se dvěma různými Apple ID (pozvánka, sdílení, úprava kresby).

## 4. App Store Connect › nová aplikace

| Pole | Hodnota |
|---|---|
| Platforma | iOS (jen iPad) |
| Název | **Playmaker** je obsazený (Football Playmaker X…). Volné podle vyhledávání v App Store (30. 11. 2026): `Benchcam`, `Coachframe`, `Mantinel`. Podtitul dává kontext, např. `Mantinel: Video Coach` |
| Primární jazyk | čeština |
| Bundle ID | viz bod 1 |
| SKU | `playmaker-ipad` |
| Kategorie | Sport (sekundární: Produktivita) |
| Cena | podle tebe |
| Dostupnost na Macu | doporučuji vypnout („iPad app on Mac“), na Macu to není vyzkoušené |

### Ochrana soukromí aplikace
- **Data Not Collected.** Vývojář nic nesbírá. Videa zůstávají v zařízení a v iCloudu uživatelů (CloudKit),
  ke kterému vývojář nemá přístup. Odpovídá tomu i `PrivacyInfo.xcprivacy`.

### Věkové hodnocení
- Všechny kategorie obsahu: **žádné**.
- Uživatelský obsah: **ano, ale jen v soukromých týmech s pozvanými lidmi**, není nic veřejného.
- Výsledek by měl být 4+.

### Texty: čeština

**Podtitul** (max. 30 znaků): `Rozbor videa pro trenéry`

**Propagační text:**
> Klip posledních 30 sekund jedním klepnutím přímo na střídačce. Kreslete do videa a sdílejte rozbory s celým trenérským týmem.

**Popis:**
> Playmaker je nástroj na rozbor videa pro trenéry. Je postavený pro iPad a Apple Pencil.
>
> ŽIVĚ NA STŘÍDAČCE
> • Nahrávejte zápas kamerou iPadu nebo USB-C kamerou
> • Jedním klepnutím přehrajete posledních 10, 20, 30 nebo 60 sekund a nahrávání přitom běží dál
> • Rychlé značky: gól, šance, chyba, přesilovka, oslabení
> • Celý zápas i všechny klipy se ukládají průběžně
>
> ROZBOR
> • Krokování po jednotlivých snímcích, zpomalení až na 0,25×, opakování úseku
> • Kreslení přímo do videa: čáry, šipky, kruhy, obdélníky, text, volná čára
> • Ovládání prstem i Apple Pencilem, klávesové zkratky
>
> TRENÉRSKÝ TÝM
> • Založte tým a pozvěte další trenéry
> • Sdílejte zápasy a klipy i s kresbami, všichni vidí totéž
> • Bez registrace a bez našeho serveru: vše běží přes váš iCloud
>
> Vaše videa patří vám. Zůstávají ve vašem iPadu a v iCloudu vašeho týmu.

**Klíčová slova** (max. 100 znaků):
`trenér,video,rozbor,florbal,hokej,fotbal,klip,taktika,kreslení,zápas,analýza,sport,tým,střídačka`

### Texty: English

**Subtitle:** `Video analysis for coaches`

**Promotional text:**
> Replay the last 30 seconds right on the bench with one tap. Draw on video and share analyses with your whole coaching staff.

**Description:**
> Playmaker is a video analysis tool for coaches, built for iPad and Apple Pencil.
>
> LIVE ON THE BENCH
> • Record the match with the iPad camera or a USB-C camera
> • One tap replays the last 10, 20, 30 or 60 seconds while recording continues
> • Quick markers: goal, chance, mistake, power play, penalty kill
> • The whole match and every clip are saved as you go
>
> ANALYSIS
> • Frame-by-frame stepping, slow motion down to 0.25×, loops
> • Draw on the video: lines, arrows, circles, rectangles, text, freehand
> • Finger, Apple Pencil and keyboard shortcuts
>
> COACHING STAFF
> • Create a team and invite other coaches
> • Share matches and clips with their drawings, so everyone sees the same thing
> • No sign-up and no server of ours: it all runs on your iCloud
>
> Your videos are yours. They stay on your iPad and in your team's iCloud.

**Keywords:**
`coach,video,analysis,floorball,hockey,soccer,clip,tactics,telestrator,match,sports,team,bench,replay`

### Poznámky pro recenzenta (App Review Information › Notes)
> No account or sign-in is needed.
> Library: import any video (Matches › +) to try the analysis tools: frame stepping, speeds, drawing.
> Live mode: tap “Record a match” at the bottom of the sidebar and choose the built-in camera. If you cannot point
> the camera at anything useful, choose “Video file as camera” and pick any video: it plays as a live camera feed.
> Tap “Replay” to open the last seconds while recording continues.
> Teams use the reviewer's own iCloud account (CloudKit sharing). Create a team in the sidebar, then touch and hold
> a video and choose “Share to team”. Inviting needs a second Apple ID; all data stays in iCloud and the developer
> has no server.

## 5. Screenshoty

App Store vyžaduje iPad 13" (2064×2752). Vygeneruješ je ze **skutečného** záznamu zápasu:

```sh
scripts/screenshots.sh ~/Movies/zapas.mp4     # → AppStore/screenshots/{cs,en}/
```

Vzniknou tři: knihovna, rozbor s kresbami a živý režim. Do gitu se necommitují.

## 6. Build a odeslání

- [ ] Xcode › Product › Archive (schéma Playmaker, zařízení „Any iOS Device“).
- [ ] Organizer › Distribute App › App Store Connect › Upload.
- [ ] Nejdřív TestFlight: vyzkoušet na iPadu včetně Týmů s produkčním iCloudem.
- [ ] V App Store Connect přiřadit build, vyplnit všechno výše a odeslat ke schválení.

Před každou další verzí zvýšit `MARKETING_VERSION` nebo `CURRENT_PROJECT_VERSION` v `project.yml`.
