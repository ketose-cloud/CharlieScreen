import AppKit
import CharlieCore

/// Zustand für Mini-Fenster und Menü. Jede Änderung wird gespeichert (Settings) und geloggt.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: String {
        case idle = "bereit"
        case selecting = "rahmen"
        case starting = "startet"
        case recording = "nimmt auf"
        case saving = "speichert"
    }

    struct LastRecording {
        let url: URL
        let bytes: Int64
        let seconds: Double?
        let size: String?
    }

    private let s = Settings.shared

    @Published var phase: Phase = .idle
    @Published var elapsed: TimeInterval = 0
    @Published var last: LastRecording?

    @Published var format: AspectFormat { didSet { changed("format", oldValue.rawValue, format.rawValue) { self.s.format = self.format } } }
    @Published var resolution: OutputResolution { didSet { changed("aufloesung", oldValue.rawValue, resolution.rawValue) { self.s.resolution = self.resolution } } }
    @Published var fps: Int { didSet { changed("fps", oldValue, fps) { self.s.fps = self.fps } } }
    @Published var capturesAudio: Bool { didSet { changed("ton", oldValue, capturesAudio) { self.s.capturesAudio = self.capturesAudio } } }
    @Published var showsCursor: Bool { didSet { changed("mauszeiger", oldValue, showsCursor) { self.s.showsCursor = self.showsCursor } } }
    @Published var showsGrid: Bool { didSet { changed("raster", oldValue, showsGrid) { self.s.showsGrid = self.showsGrid } } }
    @Published var saveLocation: SaveLocation { didSet { changed("speicherort", oldValue.rawValue, saveLocation.rawValue) { self.s.saveLocation = self.saveLocation } } }
    @Published var revealAfterRecording: Bool { didSet { changed("finderDanach", oldValue, revealAfterRecording) { self.s.revealAfterRecording = self.revealAfterRecording } } }

    @Published var cameraOn: Bool { didSet { changed("kamera", oldValue, cameraOn) { self.s.cameraOn = self.cameraOn; self.onCameraChange?() } } }
    @Published var cameraID: String { didSet { changed("kameraGeraet", oldValue, cameraID) { self.s.cameraID = self.cameraID; self.onCameraChange?() } } }
    @Published var cameraMirror: Bool { didSet { changed("kameraSpiegeln", oldValue, cameraMirror) { self.s.cameraMirror = self.cameraMirror; self.onCameraChange?() } } }
    @Published var cameraFormat: CameraFormat { didSet { changed("kameraFormat", oldValue.rawValue, cameraFormat.rawValue) { self.s.cameraFormat = self.cameraFormat.rawValue; self.onCameraChange?() } } }
    @Published var cameraEffect: CameraEffect { didSet { changed("kameraLook", oldValue.rawValue, cameraEffect.rawValue) { self.s.cameraEffect = self.cameraEffect.rawValue; self.onCameraChange?() } } }
    @Published var cameraChrome: Bool { didSet { changed("kameraRahmen", oldValue, cameraChrome) { self.s.cameraChrome = self.cameraChrome; self.onCameraChange?() } } }
    @Published var cameras: [CameraDevice] = []
    var onCameraChange: (() -> Void)?

    /// Woher die nächste Änderung kommt (fürs Log): „fenster“, „menü“, „overlay“.
    var source = "fenster"

    /// Aktionen – setzt der AppDelegate.
    var onRecord: (() -> Void)?
    var onStop: (() -> Void)?

    init() {
        format = s.format
        resolution = s.resolution
        fps = s.fps
        capturesAudio = s.capturesAudio
        showsCursor = s.showsCursor
        showsGrid = s.showsGrid
        saveLocation = s.saveLocation
        revealAfterRecording = s.revealAfterRecording
        cameraOn = s.cameraOn
        cameraID = s.cameraID
        cameraMirror = s.cameraMirror
        cameraFormat = CameraFormat(rawValue: s.cameraFormat) ?? .wide
        cameraChrome = s.cameraChrome
        cameraEffect = CameraEffect(rawValue: s.cameraEffect) ?? .neutral
        if let url = s.lastRecording { setLast(url, seconds: nil, size: nil) }
    }

    private func changed<T: Equatable>(_ key: String, _ old: T, _ new: T, save: () -> Void) {
        guard old != new else { return }
        save()
        Log.event("einstellung", ["key": key, "von": "\(old)", "nach": "\(new)", "quelle": source])
        source = "fenster"
    }

    /// Änderung aus Menü oder Overlay (fürs Log markiert).
    func set(from source: String, _ apply: (AppModel) -> Void) {
        self.source = source
        apply(self)
        self.source = "fenster"
    }

    func setLast(_ url: URL, seconds: Double?, size: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { last = nil; return }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        last = LastRecording(url: url, bytes: bytes, seconds: seconds, size: size)
    }

    var settingsSnapshot: [String: Any] {
        [
            "format": format.rawValue, "aufloesung": format.outputSize(resolution).description, "fps": fps,
            "ton": capturesAudio, "mauszeiger": showsCursor, "raster": showsGrid,
            "speicherort": saveLocation.folder.path, "finderDanach": revealAfterRecording,
            "kamera": cameraOn, "kameraGeraet": cameras.first(where: { $0.id == cameraID })?.name ?? cameraID,
            "kameraSpiegeln": cameraMirror, "kameraFormat": cameraFormat.rawValue, "kameraLook": cameraEffect.rawValue, "kameraRahmen": cameraChrome, "kameras": cameras.map(\.name),
        ]
    }

    // MARK: - Letzte Aufnahme

    func playLast() {
        guard let url = last?.url else { return }
        Log.event("knopf", ["name": "abspielen"])
        NSWorkspace.shared.open(url)
    }

    func revealLast() {
        guard let url = last?.url else { return }
        Log.event("knopf", ["name": "im-finder"])
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func airDropLast() {
        guard let url = last?.url else { return }
        Log.event("knopf", ["name": "airdrop"])
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: [url]) else {
            Log.event("fehler", ["wo": "airdrop", "text": "AirDrop nicht verfügbar"])
            NSSound.beep()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: [url])
    }

    func openSaveFolder() {
        Log.event("knopf", ["name": "ordner-oeffnen"])
        NSWorkspace.shared.open(saveLocation.ensuredFolder())
    }

    func writeReport() {
        Log.event("knopf", ["name": "bericht"])
        let url = Log.writeReport(system: AppInfo.system(), settings: settingsSnapshot)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
