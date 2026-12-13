import AppKit

/// Sitzungs-Log wie bei WaterLevel: eine JSON-Zeile pro Ereignis, eine Datei pro App-Start.
/// Ordner: ~/Library/Logs/CharlieScreen (die neuesten 40 Sitzungen bleiben).
/// „Bericht für Claude“ (wie bei Reelation) packt System, Einstellungen und alle Ereignisse der letzten 24 Stunden
/// in eine einzige .md-Datei – die mitschicken, dann ist nachvollziehbar, was passiert ist.
///
/// Jede Zeile hat "t" (Sekunden seit App-Start), "zeit" (Uhrzeit) und "ev":
///   start      Version, Mac, macOS, Bildschirme, Einstellungen
///   fenster    Mini-Fenster gezeigt / versteckt
///   knopf      ein Knopf oder Menüpunkt
///   einstellung  key, von, nach, quelle (fenster, menü, overlay)
///   overlay    geöffnet / Bildschirm gewechselt / bestätigt / abgebrochen (mit Rahmen)
///   rahmen     eine fertige Bewegung: aktion (verschieben, griff, aufziehen, klick, scrollen, pfeiltasten, maximal), von, nach
///   taste      Taste im Overlay
///   aufnahme   start (alles, was an ScreenCaptureKit/Encoder ging), erstes-bild, stat (alle 10 s), stopp
///   gespeichert  Pfad, Größe
///   pruefung   die fertige Datei nachgemessen: Codec, Größe, fps, Dauer Bild/Ton, Datenrate, Farb-Tags
///   fehler     alles, was schiefging
///   notiz      freier Text
enum Log {
    static let folder: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CharlieScreen")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static let started = Date()
    private static let queue = DispatchQueue(label: "charliescreen.log")

    static let sessionFile: URL = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return folder.appendingPathComponent("sitzung-\(f.string(from: started)).jsonl")
    }()

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    /// Ein Ereignis. Werte: String, Zahl, Bool, Arrays/Dictionaries daraus.
    static func event(_ ev: String, _ fields: [String: Any] = [:]) {
        let now = Date()
        queue.async {
            var obj: [String: Any] = [
                "t": (now.timeIntervalSince(started) * 1000).rounded() / 1000,
                "zeit": clock.string(from: now),
                "ev": ev,
            ]
            for (k, v) in fields { obj[k] = jsonSafe(v) }
            guard JSONSerialization.isValidJSONObject(obj),
                  let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
            append(data + Data([0x0a]))
        }
    }

    /// Freier Text (für Stellen ohne feste Felder).
    static func write(_ message: String) {
        event("notiz", ["text": message])
    }

    static func error(_ wo: String, _ error: Error) {
        event("fehler", ["wo": wo, "text": error.localizedDescription, "detail": String(describing: error)])
    }

    private static func append(_ data: Data) {
        if let h = try? FileHandle(forWritingTo: sessionFile) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: sessionFile)
            prune()
        }
    }

    /// Nur die neuesten 40 Sitzungen behalten.
    private static func prune() {
        let files = sessionFiles().sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in files.dropFirst(40) { try? FileManager.default.removeItem(at: old) }
    }

    private static func sessionFiles() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return all.filter { $0.lastPathComponent.hasPrefix("sitzung-") && $0.pathExtension == "jsonl" }
    }

    private static func jsonSafe(_ v: Any) -> Any {
        switch v {
        case let x as String: return x
        case let x as Bool: return x
        case let x as Int: return x
        case let x as Int32: return Int(x)
        case let x as UInt32: return Int(x)
        case let x as Double: return x.isFinite ? (x * 1000).rounded() / 1000 : String(describing: x)
        case let x as Float: return jsonSafe(Double(x))
        case let x as CGFloat: return jsonSafe(Double(x))
        case let x as CGRect: return rect(x)
        case let x as CGSize: return "\(Int(x.width.rounded()))×\(Int(x.height.rounded()))"
        case let x as [Any]: return x.map(jsonSafe)
        case let x as [String: Any]: return x.mapValues(jsonSafe)
        case let x as URL: return x.path
        default: return String(describing: v)
        }
    }

    /// Rahmen lesbar: „x,y b×h“ in Punkten.
    static func rect(_ r: CGRect) -> String {
        String(format: "%.0f,%.0f %.0f×%.0f", Double(r.minX), Double(r.minY), Double(r.width), Double(r.height))
    }

    // MARK: - Bericht für Claude

    /// Schreibt eine Datei mit System, Einstellungen und allen Ereignissen der letzten 24 Stunden.
    static func writeReport(system: [String: Any], settings: [String: Any]) -> URL {
        // erst alles Ausstehende schreiben
        queue.sync {}
        let reports = folder.appendingPathComponent("Berichte")
        try? FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        let url = reports.appendingPathComponent("CharlieScreen-Bericht-\(f.string(from: Date())).md")

        let cutoff = Date().addingTimeInterval(-24 * 3600)
        let files = sessionFiles().filter {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= cutoff
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }

        var lines: [String] = []
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            lines.append("# \(file.lastPathComponent)")
            lines.append(contentsOf: text.split(separator: "\n").map(String.init))
        }
        if lines.count > 6000 { lines = ["… (\(lines.count - 6000) ältere Zeilen weggelassen)"] + lines.suffix(6000) }

        func pretty(_ d: [String: Any]) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: d.mapValues(jsonSafe), options: [.prettyPrinted, .sortedKeys]) else { return "{}" }
            return String(decoding: data, as: UTF8.self)
        }

        var md = "# CharlieScreen \(AppInfo.version) – Bericht für Claude\n\n"
        md += "Erstellt: \(clock.string(from: Date())). Nur lokal erzeugt, enthält nur Bedienung, Einstellungen und Messwerte.\n\n"
        md += "## System\n```json\n\(pretty(system))\n```\n\n"
        md += "## Einstellungen\n```json\n\(pretty(settings))\n```\n\n"
        md += "## Ereignisse der letzten 24 Stunden (\(files.count) Sitzung(en))\n"
        md += "Felder: siehe Kommentar in Sources/CharlieScreen/Log.swift.\n```\n"
        md += lines.joined(separator: "\n")
        md += "\n```\n"
        try? md.data(using: .utf8)?.write(to: url)
        event("bericht", ["datei": url.path, "zeilen": lines.count])
        return url
    }
}

/// Infos über App, Mac und Bildschirme – für den Start-Eintrag und den Bericht.
enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "?" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    @MainActor
    static func screens() -> [[String: Any]] {
        NSScreen.screens.map { s in
            [
                "name": s.localizedName,
                "id": Int(s.displayID),
                "punkte": "\(Int(s.frame.width))×\(Int(s.frame.height))",
                "ursprung": "\(Int(s.frame.minX)),\(Int(s.frame.minY))",
                "faktor": Double(s.backingScaleFactor),
                "hauptbildschirm": s == NSScreen.screens.first,
            ]
        }
    }

    @MainActor
    static func system() -> [String: Any] {
        [
            "version": version,
            "mac": macModel,
            "macos": ProcessInfo.processInfo.operatingSystemVersionString,
            "bildschirme": screens(),
            "aufnahmeErlaubnis": CGPreflightScreenCaptureAccess(),
            "app": Bundle.main.bundlePath,
        ]
    }
}
