// swift-tools-version:5.9
// CharlieScreen – Bildschirmaufnahme in festen Formaten (5:4, 16:9, 9:16, 4:5) mit Drittel-Raster.
// Bauen: ./scripts/install-macos.command (Doppelklick) – braucht nur die Xcode Command Line Tools.
import PackageDescription

let package = Package(
    name: "CharlieScreen",
    platforms: [.macOS(.v13)],
    targets: [
        // Reine Logik ohne AppKit (Formate, Geometrie) – läuft auch unter Linux, damit sie testbar ist.
        .target(name: "CharlieCore"),
        // Die Mac-App: Menüleiste, Auswahl-Overlay, Aufnahme (ScreenCaptureKit + AVAssetWriter).
        .executableTarget(name: "CharlieScreen", dependencies: ["CharlieCore"]),
        .testTarget(name: "CharlieCoreTests", dependencies: ["CharlieCore"]),
    ]
)
