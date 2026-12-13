# CLAUDE.md – Projektgedächtnis für Claude Code

## Projekt
- **Name:** CharlieScreen – Menüleisten-App für den Mac: Bildschirmausschnitt in festem Format (5:4, 16:9, 9:16, 4:5)
  mit Drittel-Raster wählen, mit Ton vom Mac in hoher Qualität (HEVC) aufnehmen, Ergebnis landet in
  iCloud Drive › `clip transfer` (gleicher Ordner wie Reelation `EXPORT_DEFAULT`).
- **Nutzer:** M1 Max MacBook Pro (2021). Will es einfacher als OBS: Rahmen platzieren → Aufnehmen.
- **Geschwister-Projekte:** `ketose-cloud/Reelation` (Python, nutzt 5:4 = 1350×1080 und 4:5 = 1080×1350,
  Export nach iCloud › clip transfer), `ketose-cloud/WaterLevel` (JUCE; Vorbild für `install-macos.command`,
  GitHub-Actions-Build mit „Test build“-Release, Farben aus `WaterLookAndFeel.h`).

## Tech-Stack
- Swift 5.9 (Sprachmodus 5), Swift Package Manager, AppKit, ScreenCaptureKit, AVFoundation, VideoToolbox, Carbon (Hotkey).
- macOS 13+. Kein Xcode-Projekt: gebaut wird mit `swift build` (Command Line Tools reichen).

## Befehle
```bash
swift test                                   # Tests für CharlieCore (auf dem Mac)
scripts/make-app.sh build                    # build/CharlieScreen.app (eigene Architektur)
scripts/make-app.sh dist universal           # wie im CI
./scripts/install-macos.command              # bauen, signieren, nach /Applications, starten
```
Im Linux-Container gibt es kein AppKit: Nur `CharlieCore` lässt sich testen. Dafür ein Hilfspaket bauen, das nur
`Sources/CharlieCore` und `Tests/CharlieCoreTests` enthält (Swift-Toolchain für Ubuntu von swift.org).
Die ganze App kompiliert nur der GitHub-Build (`.github/workflows/build.yml`, macos-15). Ob er grün war, zeigt das
Release `test-build`: `gh api repos/ketose-cloud/CharlieScreen/releases/tags/test-build` (die Actions-API ist im
Container gesperrt).

## Struktur
```
Sources/CharlieCore/Formats.swift        Formate, Ausgabegrößen, Bitrate (EncoderPlan)
Sources/CharlieCore/FrameGeometry.swift  Rahmen: aufziehen, Griffe, verschieben, skalieren, Raster, sourceRect
Sources/CharlieScreen/AppDelegate.swift  Menüleiste, Zustände (idle/selecting/starting/recording/stopping), Speichern
Sources/CharlieScreen/SelectionOverlay.swift  Overlay je Bildschirm, Rahmen + Raster + Werkzeugleiste, Tastatur/Maus
Sources/CharlieScreen/Recorder.swift     ScreenCaptureKit → AVAssetWriter (HEVC + AAC, .mp4)
Sources/CharlieScreen/RecordingHUD.swift roter Rahmen + Stopp-Knopf während der Aufnahme
Sources/CharlieScreen/Settings.swift     UserDefaults, Speicherorte, gemerkte Rahmen je Bildschirm+Format
Sources/CharlieScreen/HotKey.swift       ⌥⌘R global (Carbon)
scripts/                                 make-app.sh, install-macos.command, Info.plist, make-icon.swift
```

## Arbeitsregeln für Claude
1. Antworte auf Deutsch. UI-Texte Deutsch, Du-Form, einfach.
2. Kleine Commits im Format Conventional Commits (`feat:`, `fix:`, `docs:` …).
3. Bei jeder Version `VERSION` hochzählen (Info.plist bekommt sie beim Bauen).
4. Nach Änderungen an `CharlieCore`: Tests laufen lassen. Nach Änderungen an der App: Push, dann prüfen, ob `test-build` neu ist.

## Feedback lesen
Der Nutzer schickt `CharlieScreen-Bericht-*.md` (Knopf „Bericht für Claude“). Inhalt: System und Bildschirme, Einstellungen, alle
JSONL-Ereignisse der letzten 24 h. Die Feldnamen stehen im Kopfkommentar von `Sources/CharlieScreen/Log.swift`. Wichtig für Qualität:
`aufnahme/stat` (übersprungene Bilder), `aufnahme/stopp` (fpsSchnitt), `pruefung` (bildMinusTon = A/V-Längenunterschied,
Farb-Tags, Datenrate).

## Verlauf
- **0.1.0** – Menüleisten-Recorder, vier Formate, Drittel-Raster, HEVC, iCloud › clip transfer.
- **0.2.0** – Feedback 13.12.: Mini-Fenster (SwiftUI, `ControlPanel.swift` + `AppModel.swift`), Log und Bericht wie WaterLevel und
  Reelation. Rahmen in der Mitte nicht greifbar: Das Innere war Alpha 0, deshalb gingen Klicks an das Fenster darunter. Jetzt ist
  `ignoresMouseEvents = false` ausdrücklich gesetzt und das Innere mit Alpha 0,01 gefüllt. Der Nutzer mochte aber, dass er darunter
  das Webcam-Fenster verschieben konnte, deshalb gilt: **⌘ halten = durchklicken** (Timer fragt `NSEvent.modifierFlags` ab, ohne
  Bedienungshilfen).
- **0.3.0** – Bericht 13.12. 19:11 (MacBookPro18,4 = 14" M1 Max, 1512×982 pt, macOS 26.6): Ablauf funktioniert, HEVC, Rec. 709
  und A/V passen (Bild minus Ton 0,09 s). Es kamen aber nur 49 fps an, weil ProMotion bei wenig Bewegung seltener Bilder liefert. Jetzt
  füllt `Recorder.append` Lücken mit dem letzten Bild (`aufgefuellt` im Log). Neu: **Kamera-Fenster** (`CameraWindow.swift`), weil
  Photo Booth sich nicht kleiner ziehen lässt. Es nutzt AVCaptureSession + PreviewLayer in einem randlosen Panel über dem Overlay
  (Level screenSaver+1), das Seitenverhältnis der Kamera bleibt fest. Es wird über `exceptingWindows` mit aufgenommen, obwohl die
  eigene App ausgeschlossen ist. Bedienung: ⌥⌘K; Hotkeys prüfen jetzt ihre ID.
- **0.4.0** – Feedback: 16:9 sieht nicht immer gut aus, das Fenster wirkt zu selbstgebaut. Jetzt gibt es Kamera-Formate (16:9, 4:3, 1:1,
  4:5, 9:16), mittig zugeschnitten mit `resizeAspectFill`. Neu ist auch ein **macOS-Fensterrahmen** (Titelleiste, die mit der Breite
  skaliert, maximal 28 pt, Ampel, Kameraname, Schatten). Die **Ampel-Punkte sind Format-Knöpfe**: rot 16:9, gelb 1:1, grün 4:5
  (`CameraFormat.dots`). Beim Drüberfahren zeigen sie die Form des Formats. Der Rahmen ist abschaltbar.
- **0.5.0** – Bericht 19:33: Ein versehentlicher Klick neben den Rahmen hat ihn nach 0,0 verschoben („klick-daneben“). Jetzt nimmt das
  Overlay nur noch im Rahmen, in der Griffzone (Kanten ±10 pt, Ecken 22 pt) und auf der Werkzeugleiste Klicks an. Daneben geht alles
  an die Fenster darunter (`SelectionController.routeMouse`, 60 Hz, setzt `ignoresMouseEvents` je Panel). Klick-daneben und
  Neu-Aufziehen sind entfernt. **⌘Z / „↶ Zurück“** macht Rahmen- und Formatänderungen rückgängig (`history`). Kamera: Größe an allen
  vier Ecken und Kanten ändern; die Ampel-Punkte sind Gruppen, ein zweiter Klick wechselt innerhalb (rot 16:9 ↔ 4:3, grün 4:5 ↔ 9:16),
  die letzte Wahl je Punkt wird gemerkt (`cameraDot<i>`). Der Nutzer will meist 4:3.
  Nachtrag: Den Punkten soll man die Format-Funktion im Video **nicht ansehen**. Beim Drüberfahren erscheinen deshalb die echten
  macOS-Symbole (× − Vollbild-Pfeile) nur über der Punkte-Gruppe, statt Format-Formen. Die Funktion verrät nur der Tooltip, und der
  ist nie im Video.
- **0.6.0** – Bericht 19:45 („so wie ich es mir vorgestellt habe“): Alles läuft, Kamera im Video, A/V 0,08 s. Es kamen aber nur
  56,8 fps an, weil das Auffüllen erst ab Lücken von 1,5 Bildern griff. Jetzt gibt es ein **festes Bildraster** (wie BetterCapture):
  Zeitstempel = sessionStart + k/fps, zwei Bilder im selben Platz → das zweite fällt weg, leere Plätze bekommen das letzte Bild,
  beim Stopp wird bis zum Ende aufgefüllt. Erwartet sind ab jetzt im Log `fpsSchnitt` ≈ 60 und in `pruefung` fps = 60.
- **0.7.0** – Bericht 14.12. 00:04: 60 fps bestätigt (718 von 3510 Bildern aufgefüllt). **Problem: Das Video zeigte nicht genau
  den gezeichneten Ausschnitt**, die Kamera stand nicht mehr auf der Drittel-Linie. Ursache: Das Overlay-Panel wurde von macOS
  vermutlich unter die Menüleiste geschoben (`constrainFrameRect`), gerechnet wurde aber mit `screen.frame`. Jetzt überschreibt
  `OverlayPanel.constrainFrameRect` das, und `confirm()` rechnet den Rahmen über `window.convertToScreen` um. Im Log stehen
  `overlayFenster` und `bildschirmFrame` zum Gegenprüfen. Kamera-Ampel neu: **rot = schließen** („das X soll X sein“),
  **gelb = nächstes Format** (4:3 → 16:9 → 1:1 → 4:5 → 9:16), **grün = nächster Look** (Neutral, Warm, Schwarzweiß, Vintage).
  Die Kamera läuft jetzt über `AVCaptureVideoDataOutput` → `CameraFrameSink` (Zuschnitt, Spiegeln und Look mit CoreImage, auf
  Fenster-Pixel verkleinert) statt über PreviewLayer. Das Mini-Fenster ist frischer: Karten, Kapsel-Schalter und kaum Erklärtext.

## Design-Entscheidungen
- **Eigene schlanke App statt BetterCapture-Fork:** Der Nutzer braucht nur Bereich + Format + Systemton. BetterCapture braucht Xcode
  (.xcodeproj), wir bauen mit den Command Line Tools. Übernommen wurden nur Ideen (MIT): `sourceRect`, Encoder-Keys, Frame-Status.
- **Overlay nicht im Video:** Overlay wird vor dem Start geschlossen. Rahmen und Stopp-Knopf während der Aufnahme gehören zur eigenen
  App, und die schließt der `SCContentFilter` aus (`excludingApplications`). Zusätzlich ist `sharingType = .none` gesetzt.
- **Farben:** `colorSpaceName = sRGB` (P3 → Rec.-709-Primärfarben) und BGRA; der Writer taggt Rec. 709.
- **Standbilder:** Bei Frame-Status `.idle` wird das letzte Bild wiederholt (gleichmäßige Bildrate), beim Stopp wird es bis zum
  Ende gehalten (Video so lang wie der Ton). Deshalb `queueDepth = 8`.
- **Speichern:** Erst in den Temp-Ordner schreiben, danach verschieben. So lädt iCloud nie eine halbe Datei hoch.
- **Signatur:** `install-macos.command` legt einmalig ein lokales Zertifikat „CharlieScreen Local Signing“ an. Dadurch bleibt die
  Bildschirmaufnahme-Erlaubnis über Updates erhalten. Fallback ist ad hoc plus `tccutil reset`.
