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

**Mini-Fenster** (öffnet sich beim Start, sonst Dock-Symbol oder Menüleiste › Fenster zeigen):
- Format, Qualität, Ton, Mauszeiger, Raster und Speicherort einstellen.
- **Rahmen setzen & aufnehmen** drücken. Das Fenster verschwindet, und der Rahmen erscheint.
- Nach dem Stopp kommt das Fenster mit der fertigen Aufnahme zurück. Dort gibt es Abspielen, Im Finder und AirDrop.
- **Bericht für Claude** packt alles, was du in den letzten 24 Stunden gemacht hast, in eine Datei und zeigt sie im Finder. Die Datei mitschicken. Darin stehen Klicks, Rahmen-Bewegungen, Einstellungen, Aufnahme-Statistik und die Nachmessung jeder Datei (Codec, fps, Dauer von Bild und Ton).

**Kamera-Fenster** (Mini-Fenster › Kamera-Fenster › Zeigen, oder **⌥⌘K**):
- Zur Wahl stehen alle Kameras des Macs: eingebaut, extern oder das iPhone als Kamera.
- Das Fenster sieht aus wie ein macOS-Fenster mit Titelleiste und den drei Ampel-Punkten. Die **Punkte wechseln das Format**: rot = quer (16:9, nochmal klicken = 4:3), gelb = 1:1, grün = hoch (4:5, nochmal klicken = 9:16). Jeder Punkt merkt sich deine letzte Wahl. Das Bild wird mittig zugeschnitten, nicht verzerrt. Der Fensterrahmen ist abschaltbar.
- Ziehen = verschieben. Alle Ecken, Kanten oder Scrollen = Größe; das Format bleibt dabei fest. Rechtsklick = Format, Kamera, Größe, Fensterrahmen, Spiegeln, Ausblenden.
- Das Fenster liegt über allem, auch über dem Rahmen, und kommt mit ins Video, wenn es im Rahmen liegt.

**Rahmen:**
- Nur der Rahmen selbst reagiert auf die Maus: reingreifen = verschieben, Ecken oder Kanten = Größe. **Daneben klickst du ganz normal** auf alles darunter; der Rahmen springt nicht mehr weg.
- **⌘Z** oder **↶ Zurück** in der Leiste macht den letzten Schritt rückgängig, auch mehrmals hintereinander.
- **⌘ gedrückt halten:** Klicks gehen durch den Rahmen und das Overlay auf die Fenster darunter, z. B. um das Webcam-Fenster zu verschieben. Der Rahmen ist dann gelb gestrichelt. Loslassen, und der Rahmen ist wieder dran.
- **⌥⌘R** (oder Klick auf das Kreis-Symbol oben rechts) zeigt den Rahmen. Nochmal **⌥⌘R** stoppt die Aufnahme.
- Rahmen **ziehen** = verschieben. **Ecken, Kanten oder Scrollen** = Größe ändern, das Format bleibt dabei fest.
- **Anderer Bildschirm:** Klick auf ihn, und der Rahmen wandert dorthin.
- **1–4** oder **Tab** wechseln das Format: 5:4, 16:9, 9:16, 4:5.
- **F** macht den Rahmen so groß wie möglich, z. B. volles 9:16 über die ganze Bildschirmhöhe.
- **G** schaltet das Drittel-Raster an oder aus. **Pfeiltasten** verschieben um 1 pt, mit Shift um 10 pt.
- **Enter** oder Doppelklick in den Rahmen startet die Aufnahme. **Esc** bricht ab.
- Während der Aufnahme siehst du einen roten Rahmen und darunter einen **Stopp**-Knopf mit Zeit. Beides ist nicht im Video.
- Der letzte Rahmen wird je Bildschirm und Format gemerkt.

Die Leiste unter dem Rahmen zeigt, ob der Ausschnitt **scharf** ist, also genug echte Bildschirm-Pixel für die gewählte Auflösung hat. Steht dort **hochgerechnet**, zieh den Rahmen größer oder stell die Auflösung im Menü auf 1080p.

**Menü** (Kreis-Symbol): Format, Auflösung (1080p, 1440p, 4K), Bildrate (60/30), Ton vom Mac, Mauszeiger, Raster und Speicherort. Als Speicherort gehen iCloud › clip transfer, Filme, Downloads oder Schreibtisch. Für die letzte Aufnahme gibt es Abspielen, Im Finder zeigen und **Per AirDrop senden**.

Bei Problemen oder Feedback: **Bericht für Claude** im Fenster drücken und die Datei mitschicken. Die Logs liegen in `~/Library/Logs/CharlieScreen/`, eine `.jsonl`-Datei pro Sitzung; die Berichte liegen im Unterordner `Berichte`.

## Technik

- Swift, AppKit, **ScreenCaptureKit** (Bild und Ton vom Mac, ohne Zusatztreiber) und **AVAssetWriter** (HEVC-Hardware-Encoder).
- `Sources/CharlieCore`: Formate und Rahmen-Geometrie, ohne AppKit, mit Tests (`swift test`).
- `Sources/CharlieScreen`: Menüleiste, Overlay, Aufnahme.
- `.github/workflows/build.yml` baut bei jedem Push auf einem Mac, testet und legt die App unter Releases › Test build ab.
- Ideen aus [BetterCapture](https://github.com/jsattler/BetterCapture) (MIT): Bereichsauswahl über `sourceRect`, Encoder-Einstellungen, Umgang mit Standbildern. Mehr dazu in [PLAN.md](PLAN.md).

Voraussetzung: macOS 13 oder neuer. Empfohlen ist Apple Silicon (getestet wird für das M1 Max MacBook Pro).
