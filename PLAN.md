# CharlieScreen – Planung

Ein Screen Recorder für macOS mit festen Seitenverhältnissen (16:9, 9:16, 5:4, 4:5, 1:1 …), Drittel-Raster zur Wahl des Ausschnitts **vor** der Aufnahme, System-Audio und iPhone-tauglichem High-Quality-Export.

Stand der Recherche: 13.12.2026

---

## Update 13.12.2026 – Entscheidungen nach deiner Rückmeldung

- **Formate:** 5:4 quer, 16:9 quer, 9:16 hoch (voll), 4:5 hoch. Kein Mittelkreuz, nur Drittel-Raster.
- **Ton:** nur Ton vom Mac, kein Mikrofon.
- **Speichern:** iCloud Drive › `clip transfer`, also derselbe Ordner wie bei Reelation. Wählbar sind auch Filme, Downloads oder Schreibtisch. Dazu kommt „Per AirDrop senden“.
- **Mac:** M1 Max MacBook Pro 2021.
- **Bauweise geändert:** Statt eines Forks von BetterCapture gibt es eine eigene, schlanke Swift-App. BetterCapture braucht Xcode, CharlieScreen baut mit den Command Line Tools per Doppelklick auf `install-macos.command`, wie WaterLevel. Von BetterCapture (MIT) sind nur die bewährten Ideen übernommen: `sourceRect`, Encoder-Einstellungen, Frame-Status.
- Umgesetzt in Version 0.1.0, siehe [README.md](README.md).

---

## 1. Was es schon gibt (Recherche GitHub + Web)

| Projekt | Lizenz | ★ | Stack | Relevant für uns | Fehlt |
|---|---|---|---|---|---|
| [jsattler/BetterCapture](https://github.com/jsattler/BetterCapture) | **MIT** | ~1.8k | Swift, SwiftUI, ScreenCaptureKit | HEVC / H.264 / ProRes 422+4444, HDR, System-Audio + Mikro gleichzeitig, **Bereichsauswahl per `sourceRect`** (mit Griffen, Pixelgröße, Snap auf gerade Pixel), Menüleiste, CLI, URL-Scheme, aktiv gepflegt | kein Seitenverhältnis-Lock, kein Raster |
| [lihaoyun6/QuickRecorder](https://github.com/lihaoyun6/QuickRecorder) | AGPL-3.0 | ~8.9k | Swift, ScreenCaptureKit | System-Audio ohne Treiber, HEVC mit Alpha, getrennte Audiospuren, Presenter Overlay | Copyleft-Lizenz → nur als Ideengeber, kein Code übernehmen |
| [Mnpn/Azayaka](https://github.com/Mnpn/Azayaka) | (prüfen) | ~770 | Swift, ScreenCaptureKit | sehr kleine, lesbare Referenz: H.264/H.265, MP4/MOV, AAC/ALAC/FLAC/Opus | Bereichsauswahl |
| [jkuri/Reframed](https://github.com/jkuri/Reframed) | MIT | ~180 | Swift | Seitenverhältnisse 16:9, 1:1, 4:3, **9:16** – aber nur als Canvas **im Editor nach** der Aufnahme; Export H.264/H.265/ProRes, Plattform-Presets | Ausschnitt-Wahl vor der Aufnahme |
| [jcm93/Record](https://github.com/jcm93/Record) | (keine angegeben) | ~30 | Swift | **Farbtreue**: native P3-Aufnahme, korrektes Mapping auf Rec. 709 | experimentell |
| [lzhgus/Capso](https://github.com/lzhgus/Capso) | MIT (laut GitHub; README prüfen) | ~1.6k | Swift | Presets 1:1, 4:3, 16:9 | 9:16, Raster |
| [imbhargav5/open-recorder](https://github.com/imbhargav5/open-recorder) | Apache-2.0 | ~100 | Swift + Rust | Crop- und Aspect-Controls (nach der Aufnahme) | |
| [CapSoftware/Cap](https://github.com/CapSoftware/Cap) | eigene Lizenz | ~26k | Rust/Tauri | Loom-Alternative, Editor | schwergewichtig, Lizenz |
| [obsproject/obs-studio](https://github.com/obsproject/obs-studio) | GPL-2.0 | ~81k | C/C++ | kann 9:16 über Canvas-Größe, ScreenCaptureKit-Quelle | kein Raster-Auswahl-Workflow, komplex |
| [wulkano/Kap](https://github.com/wulkano/Kap), [wulkano/Aperture](https://github.com/wulkano/Aperture) | MIT | 19k / 1.3k | Electron / Swift | Klassiker | seit 2024 kaum Pflege |

**Ergebnis:** Kein Projekt bietet „Seitenverhältnis wählen → Rahmen mit Drittel-Raster auf dem Bildschirm platzieren → aufnehmen“. Genau das ist unsere Lücke. Alles andere (Capture, Audio, Encoding) ist in BetterCapture bereits sauber gelöst – unter MIT-Lizenz.

---

## 2. Entscheidung: Fork von BetterCapture

**Empfehlung:** CharlieScreen als Fork von BetterCapture (MIT) aufbauen und die fehlenden Features ergänzen.

- Übernommen wird: ScreenCaptureKit-Engine, System-Audio + Mikro, HEVC/ProRes-Writer, Bereichsauswahl-Overlay (`AreaSelectionOverlay.swift`, ~775 Zeilen), Menüleisten-UI, Tests.
- Neu gebaut wird: Seitenverhältnis-Lock, Drittel-Raster, Ausgabe-Presets, iPhone-Workflow.
- Ideen (kein Code) von: QuickRecorder (getrennte Audiospuren), Record (P3 → Rec. 709), Reframed (Plattform-Presets).
- Lizenz: MIT-Hinweis von BetterCapture bleibt erhalten. BetterCapture schließt Feature-PRs ohne vorherige Diskussion → wir pflegen einen eigenen Fork und ziehen Upstream-Fixes regelmäßig nach.

Alternative (nicht empfohlen): eigene App von Null. Das kostet ein Vielfaches an Zeit für Dinge, die BetterCapture bereits gelöst hat (Audio-Sync, HDR, Berechtigungen, Edge Cases).

---

## 3. Funktionsumfang

### 3.1 Seitenverhältnis-Presets
| Preset | Ausgabe Standard | Ausgabe Max | Einsatz |
|---|---|---|---|
| 16:9 | 1920×1080 | 3840×2160 | YouTube, Querformat |
| 9:16 | 1080×1920 | 2160×3840 | iPhone hochkant, Reels, TikTok, Shorts |
| 5:4 | 1350×1080 | 2700×2160 | Querformat, fast quadratisch |
| 4:5 | 1080×1350 | 2160×2700 | Instagram-Feed hochkant |
| 4:3 | 1440×1080 | 2880×2160 | Präsentationen, iPad |
| 1:1 | 1080×1080 | 2160×2160 | Feed quadratisch |
| Frei | gerade Pixelzahl | – | wie bisher |

Zusätzlich eine Option „Nativ“: die echten Retina-Pixel des Ausschnitts, auf gerade Werte und exaktes Verhältnis gerundet. Hochskalieren bringt keine Qualität: Für echtes 4K bei 9:16 muss der Ausschnitt mindestens 3840 physische Pixel hoch sein. Die App zeigt deshalb live an, ob ein Preset „nativ“ oder „hochskaliert“ ist.

### 3.2 Auswahl-Overlay mit Raster (vor der Aufnahme)
- Preset-Leiste oben im Overlay (Tasten `1`–`7` oder `Tab` zum Durchschalten).
- Rahmen aufziehen, verschieben und skalieren, **immer im gewählten Verhältnis gesperrt**. Ecken skalieren proportional; Kanten skalieren um die Mitte; Begrenzung auf den Bildschirmrand ohne Verhältnisverlust.
- **Drittel-Raster** (2 horizontale + 2 vertikale Linien), optional:
  - Mittelkreuz
  - Safe Zones für 9:16 (Bereiche, die von Instagram-/TikTok-UI verdeckt werden)
  - Goldener Schnitt (Phi-Raster)
- Live-Anzeige: Ausgabeauflösung, Seitenverhältnis, „nativ / hochskaliert“.
- Pfeiltasten verschieben um 1 pt, mit `Shift` um 10 pt; `Enter` bestätigt, `Esc` bricht ab.
- Letzte Position pro Bildschirm und Preset wird gespeichert, damit man sofort wieder denselben Ausschnitt hat.
- Während der Aufnahme optional ein dünner Rahmen **außerhalb** des Ausschnitts (nicht im Video).

### 3.3 Audio
- System-Audio über ScreenCaptureKit (`capturesAudio`), ohne Zusatztreiber wie BlackHole.
- Optional Mikrofon (`captureMicrophone`, macOS 15+), als **getrennte Spur** oder in die Hauptspur gemischt.
- Eigene App-Sounds ausschließen (`excludesCurrentProcessAudio`).
- AAC-LC, 48 kHz, Stereo, 256–320 kbit/s.

### 3.4 Video-Qualität und Codec (iPhone-tauglich)
| Profil | Codec | Farbtiefe | fps | Bitrate (1080×1920) | Container |
|---|---|---|---|---|---|
| **iPhone Optimal (Standard)** | HEVC Main (`hvc1`) | 8-bit, Rec. 709 | 60 | ~20–30 Mbit/s | .mp4 |
| iPhone Max | HEVC Main | 8-bit | 60 | ~40–60 Mbit/s (4K: ~80) | .mp4 |
| HDR | HEVC Main10 | 10-bit, HLG/PQ | 60 | wie oben | .mov |
| Kompatibel | H.264 High | 8-bit | 60 | ~25 Mbit/s | .mp4 |
| Master (Schnitt) | ProRes 422 HQ | 10-bit | 60 | sehr groß | .mov |

Hinweise:
- HEVC wird auf Apple Silicon in Hardware kodiert und läuft auf jedem aktuellen iPhone nativ in der Fotos-App.
- Das Tag `hvc1` (nicht `hev1`) ist Pflicht, damit iPhone und QuickTime die Datei abspielen. AVAssetWriter setzt es standardmäßig.
- Farbe: Mac-Displays sind Display P3. Für korrekte Farben auf dem iPhone wird nach Rec. 709 konvertiert und das Video entsprechend getaggt (Vorbild: jcm93/Record). Achtung: BetterCapture vermerkt im Code, dass `colorSpaceName` in SCK einen internen CoreGraphics-Fehler auslösen kann. Das muss getestet werden.
- Keyframe-Intervall 1–2 s, gerade Pixelmaße, konstante 60 fps (oder 30 fps als Option).

### 3.5 Aufs iPhone bringen
- Nach dem Stoppen: „In Fotos sichern“ (PhotoKit). Bei aktivierten iCloud-Fotos ist das Video automatisch auf dem iPhone.
- Alternativ ein Teilen-Button (AirDrop) direkt in der Menüleiste.
- Dateiname: `CharlieScreen_9x16_2026-12-13_15-42.mp4`.

### 3.6 Bedienung
- Globaler Hotkey für Start/Stopp und „Bereich wählen“ (Bibliothek `sindresorhus/KeyboardShortcuts`, MIT).
- Countdown 3-2-1 optional.
- CLI aus BetterCapture erweitern: `charliescreen record --aspect 9:16 --preset iphone-max`.

---

## 4. Technische Architektur

```
Menüleiste (SwiftUI)
 ├─ Preset-Wahl (Seitenverhältnis + Qualitätsprofil)
 ├─ AreaSelectionOverlay (NSPanel, pro Bildschirm)
 │    ├─ AspectLockedSelection  ← NEU: Geometrie-Logik, unit-getestet
 │    └─ GridRenderer           ← NEU: Drittel / Mitte / Safe Zones / Phi
 ├─ OutputPresetResolver        ← NEU: sourceRect + Preset → Ausgabe-Pixel
 ├─ CaptureEngine (ScreenCaptureKit)
 │    SCContentFilter(display:, excludingApplications: [CharlieScreen])
 │    SCStreamConfiguration: sourceRect, width/height, scalesToFit,
 │    minimumFrameInterval, capturesAudio, sampleRate 48000, channelCount 2,
 │    captureMicrophone, showsCursor
 ├─ AssetWriter (AVAssetWriter: HEVC/H.264/ProRes + AAC)
 └─ ExportService               ← NEU: Fotos-Import, AirDrop, Dateinamen
```

Wichtige Details:
- **Koordinaten:** NSScreen hat den Ursprung unten links, `sourceRect` oben links (Punkte). Die Umrechnung existiert in BetterCapture bereits.
- **Overlay nicht mitfilmen:** Die eigene App wird per `SCContentFilter(…excludingApplications:)` ausgeschlossen. `NSWindow.sharingType = .none` gilt bei ScreenCaptureKit unter neueren macOS-Versionen als unzuverlässig.
- **Exaktes Verhältnis:** Die Ausgabemaße kommen aus der Preset-Tabelle (damit exakt 9:16). Der `sourceRect` wird im selben Verhältnis gesperrt; minimale Rundungsabweichungen gleicht `scalesToFit` aus, ohne sichtbare Verzerrung.
- **Mindestgröße:** Der Rahmen darf nicht kleiner werden als 24 pt (aus BetterCapture übernommen).

---

## 5. Umsetzungsphasen

| Phase | Inhalt | Ergebnis |
|---|---|---|
| 0 | BetterCapture forken, umbenennen, auf dem Mac bauen, Aufnahme + System-Audio testen | lauffähige Basis |
| 1 | `AspectLockedSelection` (Geometrie + Unit-Tests), Preset-Leiste im Overlay | Rahmen in festem Verhältnis |
| 2 | `GridRenderer`: Drittel-Raster, Mittelkreuz, Safe Zones, Toggles | Raster vor der Aufnahme |
| 3 | `OutputPresetResolver` + Qualitätsprofile (HEVC 8-bit Rec. 709 als Standard), Anzeige „nativ / hochskaliert“ | exakte Ausgabeformate |
| 4 | Export: Fotos-Import, AirDrop, Dateinamen, Hotkeys, Countdown | iPhone-Workflow |
| 5 | Testmatrix: jedes Preset auf dem iPhone abspielen (Fotos-App), Farbvergleich, A/V-Sync bei 60 min, Multi-Monitor, Retina vs. extern | Release 1.0 |

---

## 6. Voraussetzungen

- macOS 15 (Sequoia) oder neuer: BetterCapture verlangt 15.2; Mikrofon über SCK ab 15.
- Apple-Silicon-Mac empfohlen (Hardware-HEVC, ProRes-Engine ab M1 Pro/Max).
- Xcode 16+, Apple-Developer-Account für Signierung/Notarisierung (für Eigengebrauch reicht lokales Signieren).
- Bauen und Testen geht **nur auf einem Mac**. Diese Cloud-Umgebung ist Linux; hier kann Code geschrieben, aber nicht kompiliert oder ausprobiert werden.

---

## 7. Risiken

- DRM-Inhalte (z. B. Netflix, Apple TV+) erscheinen schwarz. Das ist von macOS so gewollt und lässt sich nicht umgehen.
- Bildschirmaufnahme-Berechtigung (TCC) muss nach jedem unsignierten Neubau evtl. neu erteilt werden.
- P3 → Rec. 709 Farbkonvertierung kann mit SCK-Eigenheiten kollidieren (siehe 3.4) und braucht Tests.
- Upstream-Änderungen in BetterCapture: Wir halten den Fork klein, damit Merges einfach bleiben.

---

## 8. Offene Fragen

1. Fork von BetterCapture als Basis – einverstanden?
2. Meinst du **5:4** (Querformat) oder **4:5** (Instagram hochkant)? Geplant sind beide.
3. Mikrofon zusätzlich zum System-Audio – ja/nein, getrennte Spur?
4. Welcher Mac (Modell, macOS-Version, externer Monitor)? Das bestimmt, welche Auflösungen nativ möglich sind.
5. Soll das Raster während der Aufnahme sichtbar bleiben (nur für dich, nicht im Video)?

---

## Quellen

- BetterCapture README und Code: https://github.com/jsattler/BetterCapture (insb. `docs/specs/0001-area-selection.md`, `BetterCapture/Service/CaptureEngine.swift`, `BetterCapture/View/AreaSelectionOverlay.swift`)
- QuickRecorder: https://github.com/lihaoyun6/QuickRecorder
- Azayaka: https://github.com/Mnpn/Azayaka
- Reframed: https://github.com/jkuri/Reframed
- Record (Farbtreue): https://github.com/jcm93/Record
- Capso: https://github.com/lzhgus/Capso
- Open Recorder: https://github.com/imbhargav5/open-recorder
- Cap: https://github.com/CapSoftware/Cap
- OBS Studio: https://github.com/obsproject/obs-studio
- Kap / Aperture: https://github.com/wulkano/Kap, https://github.com/wulkano/Aperture
- screencapturekit (Rust): https://docs.rs/crate/screencapturekit
- KeyboardShortcuts: https://github.com/sindresorhus/KeyboardShortcuts
