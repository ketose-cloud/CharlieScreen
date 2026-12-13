import AppKit
import CharlieCore

/// Wohin die fertigen Videos kommen.
enum SaveLocation: String, CaseIterable {
    case iCloudClipTransfer = "icloud"
    case movies = "movies"
    case downloads = "downloads"
    case desktop = "desktop"

    var label: String {
        switch self {
        case .iCloudClipTransfer: return "iCloud Drive › clip transfer"
        case .movies: return "Filme › CharlieScreen"
        case .downloads: return "Downloads"
        case .desktop: return "Schreibtisch"
        }
    }

    /// Derselbe Ordner wie in Reelation (EXPORT_DEFAULT) – liegt nach dem Sync auch auf dem iPhone (Dateien-App).
    static let iCloudRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")

    var folder: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch self {
        case .iCloudClipTransfer: return SaveLocation.iCloudRoot.appendingPathComponent("clip transfer")
        case .movies: return home.appendingPathComponent("Movies/CharlieScreen")
        case .downloads: return home.appendingPathComponent("Downloads")
        case .desktop: return home.appendingPathComponent("Desktop")
        }
    }

    /// Ordner anlegen; ohne iCloud Drive geht es nach Filme › CharlieScreen.
    func ensuredFolder() -> URL {
        let fm = FileManager.default
        if self == .iCloudClipTransfer && !fm.fileExists(atPath: SaveLocation.iCloudRoot.path) {
            Log.write("iCloud Drive nicht gefunden – speichere in Filme › CharlieScreen")
            return SaveLocation.movies.ensuredFolder()
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            Log.write("Ordner \(folder.path) geht nicht (\(error)) – speichere in Filme › CharlieScreen")
            let fallback = SaveLocation.movies.folder
            try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
            return fallback
        }
    }
}

/// Alle Einstellungen, gespeichert in UserDefaults.
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    var format: AspectFormat {
        get { AspectFormat(rawValue: d.string(forKey: "format") ?? "") ?? .portrait9x16 }
        set { d.set(newValue.rawValue, forKey: "format") }
    }

    var resolution: OutputResolution {
        get { OutputResolution(rawValue: d.string(forKey: "resolution") ?? "") ?? .p1080 }
        set { d.set(newValue.rawValue, forKey: "resolution") }
    }

    var fps: Int {
        get { let v = d.integer(forKey: "fps"); return v == 30 ? 30 : 60 }
        set { d.set(newValue, forKey: "fps") }
    }

    var showsCursor: Bool {
        get { d.object(forKey: "showsCursor") as? Bool ?? true }
        set { d.set(newValue, forKey: "showsCursor") }
    }

    var capturesAudio: Bool {
        get { d.object(forKey: "capturesAudio") as? Bool ?? true }
        set { d.set(newValue, forKey: "capturesAudio") }
    }

    var showsGrid: Bool {
        get { d.object(forKey: "showsGrid") as? Bool ?? true }
        set { d.set(newValue, forKey: "showsGrid") }
    }

    var revealAfterRecording: Bool {
        get { d.object(forKey: "revealAfterRecording") as? Bool ?? false }
        set { d.set(newValue, forKey: "revealAfterRecording") }
    }

    var saveLocation: SaveLocation {
        get { SaveLocation(rawValue: d.string(forKey: "saveLocation") ?? "") ?? .iCloudClipTransfer }
        set { d.set(newValue.rawValue, forKey: "saveLocation") }
    }

    var lastRecording: URL? {
        get { d.string(forKey: "lastRecording").map { URL(fileURLWithPath: $0) } }
        set { d.set(newValue?.path, forKey: "lastRecording") }
    }

    var cameraOn: Bool {
        get { d.bool(forKey: "cameraOn") }
        set { d.set(newValue, forKey: "cameraOn") }
    }

    var cameraID: String {
        get { d.string(forKey: "cameraID") ?? "" }
        set { d.set(newValue, forKey: "cameraID") }
    }

    var cameraMirror: Bool {
        get { d.object(forKey: "cameraMirror") as? Bool ?? true }
        set { d.set(newValue, forKey: "cameraMirror") }
    }

    var cameraFormat: String {
        get { d.string(forKey: "cameraFormat") ?? "16:9" }
        set { d.set(newValue, forKey: "cameraFormat") }
    }

    var cameraChrome: Bool {
        get { d.object(forKey: "cameraChrome") as? Bool ?? true }
        set { d.set(newValue, forKey: "cameraChrome") }
    }

    /// Welches Format ein Ampel-Punkt zuletzt hatte (z. B. rot = 4:3), damit er beim nächsten Klick dorthin geht.
    func cameraDotChoice(_ i: Int) -> String? { d.string(forKey: "cameraDot\(i)") }
    func setCameraDotChoice(_ i: Int, _ v: String) { d.set(v, forKey: "cameraDot\(i)") }

    var cameraFrame: CGRect? {
        get { d.string(forKey: "cameraFrame").flatMap(FrameGeometry.decode) }
        set { d.set(newValue.map(FrameGeometry.encode), forKey: "cameraFrame") }
    }

    var lastDisplayID: CGDirectDisplayID? {
        get { (d.object(forKey: "lastDisplayID") as? NSNumber).map { CGDirectDisplayID($0.uint32Value) } }
        set { d.set(newValue.map { NSNumber(value: $0) }, forKey: "lastDisplayID") }
    }

    /// Letzter Rahmen je Bildschirm und Format – beim nächsten Mal steht er wieder genau da.
    func frame(display: CGDirectDisplayID, format: AspectFormat) -> CGRect? {
        let all = d.dictionary(forKey: "frames") as? [String: String] ?? [:]
        return all["\(display)-\(format.fileTag)"].flatMap(FrameGeometry.decode)
    }

    func setFrame(_ rect: CGRect, display: CGDirectDisplayID, format: AspectFormat) {
        var all = d.dictionary(forKey: "frames") as? [String: String] ?? [:]
        all["\(display)-\(format.fileTag)"] = FrameGeometry.encode(rect)
        d.set(all, forKey: "frames")
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Name für Menüs, z. B. „Eingebautes Retina-Display“.
    var displayName: String { localizedName }
}
