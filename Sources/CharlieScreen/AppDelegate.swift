import AppKit
import CharlieCore

/// Menüleisten-App: Symbol oben rechts, ⌥⌘R startet/stoppt.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State {
        case idle
        case selecting(SelectionController)
        case starting
        case recording(Recorder, RecordingHUD, Date, Selection)
        case stopping
    }

    private var state: State = .idle
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var timer: Timer?
    private let settings = Settings.shared

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("CharlieScreen \(AppDelegate.version) gestartet (macOS \(ProcessInfo.processInfo.operatingSystemVersionString))")
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusButton()

        hotKey = HotKey { [weak self] in
            Task { @MainActor in self?.toggle() }
        }

        // Erster Start: einmal nach der Bildschirmaufnahme-Erlaubnis fragen
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if case .recording(let rec, _, _, _) = state {
            // Beenden während der Aufnahme: Datei trotzdem fertig schreiben (kurz blockieren)
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                _ = try? await rec.stop()
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 5)
        }
    }

    // MARK: - Ablauf

    @objc func toggle() {
        switch state {
        case .idle: startSelection()
        case .recording: stopRecording()
        case .selecting(let c): c.cancel()
        case .starting, .stopping: break
        }
    }

    @objc private func startSelection() {
        guard case .idle = state else { return }
        guard CGPreflightScreenCaptureAccess() else {
            showPermissionHelp()
            return
        }
        let controller = SelectionController(format: settings.format, onConfirm: { [weak self] sel in
            self?.startRecording(sel)
        }, onCancel: { [weak self] in
            self?.state = .idle
            self?.updateStatusButton()
        })
        state = .selecting(controller)
        updateStatusButton()
        controller.present()
    }

    private func startRecording(_ sel: Selection) {
        state = .starting
        updateStatusButton()
        let output = sel.format.outputSize(settings.resolution)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CharlieScreen-\(UUID().uuidString.prefix(8)).mp4")
        let req = RecordingRequest(displayID: sel.displayID, sourceRect: sel.sourceRect, output: output,
                                   fps: settings.fps, showsCursor: settings.showsCursor,
                                   capturesAudio: settings.capturesAudio, fileURL: tmp)
        let recorder = Recorder()
        recorder.onUnexpectedStop = { [weak self] error in
            Task { @MainActor in
                guard let self, case .recording = self.state else { return }
                Log.write("Unerwarteter Stopp: \(error)")
                self.stopRecording()
            }
        }
        Task { @MainActor in
            // dem Overlay einen Moment geben, ganz zu verschwinden
            try? await Task.sleep(nanoseconds: 150_000_000)
            do {
                try await recorder.start(req)
                let hud = RecordingHUD(globalRect: sel.globalRect, screenFrame: sel.screenFrame) { [weak self] in
                    self?.stopRecording()
                }
                hud.show()
                self.state = .recording(recorder, hud, Date(), sel)
                self.startTimer()
                self.updateStatusButton()
            } catch {
                Log.write("Start fehlgeschlagen: \(error)")
                self.state = .idle
                self.updateStatusButton()
                if let e = error as? RecorderError, case .noPermission = e {
                    self.showPermissionHelp()
                } else {
                    self.showError("Die Aufnahme konnte nicht starten.", error)
                }
            }
        }
    }

    @objc private func stopRecording() {
        guard case .recording(let recorder, let hud, _, let sel) = state else { return }
        state = .stopping
        hud.close()
        stopTimer()
        updateStatusButton()
        Task { @MainActor in
            do {
                let result = try await recorder.stop()
                let final = try self.moveToDestination(result.url, format: sel.format)
                self.settings.lastRecording = final
                Log.write("GESPEICHERT \(final.path) (\(String(format: "%.1f", result.seconds)) s)")
                NSSound(named: "Glass")?.play()
                if self.settings.revealAfterRecording {
                    NSWorkspace.shared.activateFileViewerSelecting([final])
                }
            } catch {
                Log.write("Stopp fehlgeschlagen: \(error)")
                self.showError("Die Aufnahme konnte nicht gespeichert werden.", error)
            }
            self.state = .idle
            self.updateStatusButton()
        }
    }

    /// Fertige Datei aus dem Zwischenordner an ihren Platz (iCloud-Ordner erst, wenn sie komplett ist).
    private func moveToDestination(_ tmp: URL, format: AspectFormat) throws -> URL {
        let folder = settings.saveLocation.ensuredFolder()
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "CharlieScreen \(f.string(from: Date())) \(format.fileTag)"
        var target = folder.appendingPathComponent(base + ".mp4")
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(base) \(n).mp4")
            n += 1
        }
        try FileManager.default.moveItem(at: tmp, to: target)
        return target
    }

    // MARK: - Zeit in der Menüleiste

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: 0.5, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func tick() {
        guard case .recording(_, let hud, let start, _) = state else { return }
        let elapsed = Date().timeIntervalSince(start)
        hud.update(elapsed: elapsed)
        updateStatusButton(elapsed: elapsed)
    }

    private func updateStatusButton(elapsed: TimeInterval? = nil) {
        guard let button = statusItem?.button else { return }
        switch state {
        case .recording:
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Aufnahme läuft")
            button.contentTintColor = Theme.critical
            let t = Int(elapsed ?? 0)
            button.title = String(format: " %d:%02d", t / 60, t % 60)
        case .starting, .stopping:
            button.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Bitte warten")
            button.contentTintColor = nil
            button.title = ""
        default:
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "CharlieScreen")
            button.contentTintColor = nil
            button.title = ""
        }
        button.imagePosition = .imageLeading
    }

    // MARK: - Menü

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch state {
        case .recording:
            add(menu, "Aufnahme stoppen", #selector(stopRecording), key: "r")
        case .idle:
            add(menu, "Ausschnitt wählen und aufnehmen …", #selector(startSelection), key: "r")
        default:
            add(menu, "Bitte warten …", nil)
        }
        menu.addItem(.separator())

        let formatMenu = NSMenu()
        for f in AspectFormat.allCases {
            let item = add(formatMenu, f.label, #selector(pickFormat(_:)))
            item.representedObject = f.rawValue
            item.state = f == settings.format ? .on : .off
        }
        submenu(menu, "Format: \(settings.format.label)", formatMenu)

        let resMenu = NSMenu()
        for r in OutputResolution.allCases {
            let size = settings.format.outputSize(r)
            let item = add(resMenu, "\(r.label) – \(size)", #selector(pickResolution(_:)))
            item.representedObject = r.rawValue
            item.state = r == settings.resolution ? .on : .off
        }
        submenu(menu, "Auflösung: \(settings.format.outputSize(settings.resolution))", resMenu)

        let fpsMenu = NSMenu()
        for fps in [60, 30] {
            let item = add(fpsMenu, "\(fps) Bilder/s", #selector(pickFPS(_:)))
            item.tag = fps
            item.state = fps == settings.fps ? .on : .off
        }
        submenu(menu, "Bildrate: \(settings.fps) fps", fpsMenu)

        addToggle(menu, "Ton vom Mac aufnehmen", settings.capturesAudio, #selector(toggleAudio))
        addToggle(menu, "Mauszeiger aufnehmen", settings.showsCursor, #selector(toggleCursor))
        addToggle(menu, "Drittel-Raster zeigen", settings.showsGrid, #selector(toggleGrid))
        menu.addItem(.separator())

        let saveMenu = NSMenu()
        for loc in SaveLocation.allCases {
            let item = add(saveMenu, loc.label, #selector(pickSaveLocation(_:)))
            item.representedObject = loc.rawValue
            item.state = loc == settings.saveLocation ? .on : .off
        }
        saveMenu.addItem(.separator())
        add(saveMenu, "Ordner öffnen", #selector(openSaveFolder))
        submenu(menu, "Speichern in: \(settings.saveLocation.label)", saveMenu)
        addToggle(menu, "Nach der Aufnahme im Finder zeigen", settings.revealAfterRecording, #selector(toggleReveal))

        if let last = settings.lastRecording, FileManager.default.fileExists(atPath: last.path) {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Letzte: \(last.lastPathComponent)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            add(menu, "Abspielen", #selector(playLast))
            add(menu, "Im Finder zeigen", #selector(revealLast))
            add(menu, "Per AirDrop senden …", #selector(airDropLast))
        }

        menu.addItem(.separator())
        add(menu, "Log im Finder zeigen", #selector(revealLog))
        let about = NSMenuItem(title: "CharlieScreen \(AppDelegate.version) · ⌥⌘R startet/stoppt", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        add(menu, "Beenden", #selector(quit), key: "q", modifiers: [.command])
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, key: String = "",
                     modifiers: NSEvent.ModifierFlags = [.command, .option]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        item.target = self
        menu.addItem(item)
        return item
    }

    private func submenu(_ menu: NSMenu, _ title: String, _ sub: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        menu.addItem(item)
    }

    /// Einstellungen gelten ab der nächsten Aufnahme.
    private func addToggle(_ menu: NSMenu, _ title: String, _ on: Bool, _ action: Selector) {
        let item = add(menu, title, action)
        item.state = on ? .on : .off
    }

    @objc private func pickFormat(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let f = AspectFormat(rawValue: raw) { settings.format = f }
    }

    @objc private func pickResolution(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let r = OutputResolution(rawValue: raw) { settings.resolution = r }
    }

    @objc private func pickFPS(_ sender: NSMenuItem) { settings.fps = sender.tag }
    @objc private func toggleAudio() { settings.capturesAudio.toggle() }
    @objc private func toggleCursor() { settings.showsCursor.toggle() }
    @objc private func toggleGrid() { settings.showsGrid.toggle() }
    @objc private func toggleReveal() { settings.revealAfterRecording.toggle() }

    @objc private func pickSaveLocation(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let l = SaveLocation(rawValue: raw) { settings.saveLocation = l }
    }

    @objc private func openSaveFolder() {
        NSWorkspace.shared.open(settings.saveLocation.ensuredFolder())
    }

    @objc private func playLast() {
        if let url = settings.lastRecording { NSWorkspace.shared.open(url) }
    }

    @objc private func revealLast() {
        if let url = settings.lastRecording { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc private func airDropLast() {
        guard let url = settings.lastRecording, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        if service.canPerform(withItems: [url]) {
            service.perform(withItems: [url])
        } else {
            showError("AirDrop ist gerade nicht verfügbar (WLAN/Bluetooth an?).", nil)
        }
    }

    @objc private func revealLog() {
        Log.write("Log angezeigt")
        NSWorkspace.shared.activateFileViewerSelecting([Log.url])
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Hinweise

    private func showPermissionHelp() {
        CGRequestScreenCaptureAccess()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Bildschirmaufnahme erlauben"
        alert.informativeText = "Schalte CharlieScreen unter Systemeinstellungen › Datenschutz & Sicherheit › "
            + "Bildschirm- & Systemaudioaufnahme ein. Danach CharlieScreen einmal beenden und neu öffnen."
        alert.addButton(withTitle: "Einstellungen öffnen")
        alert.addButton(withTitle: "Später")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showError(_ title: String, _ error: Error?) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = (error?.localizedDescription ?? "") + "\n\nDetails stehen im Log (Menü › Log im Finder zeigen)."
        alert.runModal()
    }
}
