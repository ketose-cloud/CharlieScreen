# CharlieScreen

Bildschirmaufnahme für den Mac in festen Formaten. Du legst ein Fensterchen mit Drittel-Raster genau dahin, wo du willst, und drückst auf Aufnehmen. Das Video landet mit Ton vom Mac in iCloud Drive › `clip transfer` (wie bei Reelation) und ist danach auf dem iPhone.

| Format | Datei (1080p) | 1440p | 4K |
|---|---|---|---|
| **5:4 quer** | 1350 × 1080 | 1800 × 1440 | 2700 × 2160 |
| **16:9 quer** | 1920 × 1080 | 2560 × 1440 | 3840 × 2160 |
| **9:16 hoch** | 1080 × 1920 | 1440 × 2560 | 2160 × 3840 |
| **4:5 hoch** | 1080 × 1350 | 1440 × 1800 | 2160 × 2700 |

Video: HEVC (H.265), 60 fps, ca. 25 Mbit/s bei 1080p (sehr hoch für Bildschirm-Inhalte), Farben Rec. 709. Ton: AAC 48 kHz Stereo, 256 kbit/s. Die Datei ist eine `.mp4`, die auf jedem aktuellen iPhone direkt läuft.

## Installieren

1. Repo mit **GitHub Desktop** klonen (oder `git clone`).
2. Im Finder `scripts/install-macos.command` doppelklicken.
   - Das Skript holt den neuesten Stand, baut die App und installiert sie nach „Programme“. Danach startet sie.
   - Es braucht nur die Xcode Command Line Tools. Fehlen sie, bietet macOS die Installation an.
3. Beim ersten Start die Bildschirmaufnahme erlauben: **Systemeinstellungen › Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme › CharlieScreen** einschalten. Danach CharlieScreen einmal beenden und neu öffnen.

Für Updates einfach wieder `install-macos.command` doppelklicken. Das Skript signiert jede Version mit demselben lokalen Zertifikat, deshalb bleibt die Erlaubnis erhalten.

Alternativ ohne Bauen: **Releases › Test build** öffnen, die `.zip` laden, `CharlieScreen.app` nach „Programme“ ziehen und mit Rechtsklick › Öffnen starten. Bei dieser Variante musst du die Erlaubnis nach jedem Update neu setzen.

## Bedienung

- **⌥⌘R** (oder Klick auf das Kreis-Symbol oben rechts) zeigt den Rahmen. Nochmal **⌥⌘R** stoppt die Aufnahme.
- Rahmen **ziehen** = verschieben. **Ecken, Kanten oder Scrollen** = Größe ändern, das Format bleibt dabei fest.
- **Neben den Rahmen klicken** setzt den Rahmen dorthin. **Neben dem Rahmen ziehen** zieht einen neuen auf.
- **Anderer Bildschirm:** Klick auf ihn, und der Rahmen wandert dorthin.
- **1–4** oder **Tab** wechseln das Format: 5:4, 16:9, 9:16, 4:5.
- **F** macht den Rahmen so groß wie möglich, z. B. volles 9:16 über die ganze Bildschirmhöhe.
- **G** schaltet das Drittel-Raster an oder aus. **Pfeiltasten** verschieben um 1 pt, mit Shift um 10 pt.
- **Enter** oder Doppelklick in den Rahmen startet die Aufnahme. **Esc** bricht ab.
- Während der Aufnahme siehst du einen roten Rahmen und darunter einen **Stopp**-Knopf mit Zeit. Beides ist nicht im Video.
- Der letzte Rahmen wird je Bildschirm und Format gemerkt.

Die Leiste unter dem Rahmen zeigt, ob der Ausschnitt **scharf** ist, also genug echte Bildschirm-Pixel für die gewählte Auflösung hat. Steht dort **hochgerechnet**, zieh den Rahmen größer oder stell die Auflösung im Menü auf 1080p.

**Menü** (Kreis-Symbol): Format, Auflösung (1080p, 1440p, 4K), Bildrate (60/30), Ton vom Mac, Mauszeiger, Raster und Speicherort. Als Speicherort gehen iCloud › clip transfer, Filme, Downloads oder Schreibtisch. Für die letzte Aufnahme gibt es Abspielen, Im Finder zeigen und **Per AirDrop senden**.

Bei Problemen: Menü › **Log im Finder zeigen**. Diese eine Datei (`~/Library/Logs/CharlieScreen.log`) mitschicken.

## Technik

- Swift, AppKit, **ScreenCaptureKit** (Bild und Ton vom Mac, ohne Zusatztreiber) und **AVAssetWriter** (HEVC-Hardware-Encoder).
- `Sources/CharlieCore`: Formate und Rahmen-Geometrie, ohne AppKit, mit Tests (`swift test`).
- `Sources/CharlieScreen`: Menüleiste, Overlay, Aufnahme.
- `.github/workflows/build.yml` baut bei jedem Push auf einem Mac, testet und legt die App unter Releases › Test build ab.
- Ideen aus [BetterCapture](https://github.com/jsattler/BetterCapture) (MIT): Bereichsauswahl über `sourceRect`, Encoder-Einstellungen, Umgang mit Standbildern. Mehr dazu in [PLAN.md](PLAN.md).

Voraussetzung: macOS 13 oder neuer. Empfohlen ist Apple Silicon (getestet wird für das M1 Max MacBook Pro).
