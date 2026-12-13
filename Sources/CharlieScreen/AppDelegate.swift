import AppKit
import AVFoundation
import Carbon
import CharlieCore
import SwiftUI

/// Mini-Fenster + Symbol in der Menüleiste. ⌥⌘R startet/stoppt.
/// Ablauf: Fenster → „Rahmen setzen & aufnehmen“ → Fenster verschwindet, Rahmen erscheint → Enter → Aufnahme
/// (Stopp in der Menüleiste, am roten Knopf oder ⌥⌘R) → Fenster kommt mit der fertigen Aufnahme zurück.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State {
        case idle
        case selecting(SelectionController)
        case starting
        case recording(Recorder, RecordingHUD, Date, Selection)
        case stopping
    }

    private var state: State = .idle {
        didSet { model.phase = phase(of: state) }
    }
    private let model = AppModel()
    private var statusItem: NSStatusItem!
    private var window: NSWindow!
    private var hotKey: HotKey?
    private var cameraHotKey: HotKey?
    private let camera = CameraController()
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.event("start", AppInfo.system().merging(["einstellungen": model.settingsSnapshot]) { a, _ in a })
        model.onRecord = { [weak self] in self?.startSelection(source: "fenster") }
        model.onStop = { [weak self] in self?.stopRecording(source: "fenster") }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusButton()

        buildMainMenu()
        buildWindow()
        showWindow(reason: "start")

        hotKey = HotKey(keyCode: kVK_ANSI_R, modifiers: cmdKey | optionKey, id: 1, name: "⌥⌘R") { [weak self] in
            Task { @MainActor in self?.toggle(source: "tastenkürzel") }
        }
        cameraHotKey = HotKey(keyCode: kVK_ANSI_K, modifiers: cmdKey | optionKey, id: 2, name: "⌥⌘K") { [weak self] in
            Task { @MainActor in self?.model.set(from: "tastenkürzel") { $0.cameraOn.toggle() } }
        }
        setUpCamera()

        if !CGPreflightScreenCaptureAccess() {
            Log.event("notiz", ["text": "Keine Bildschirmaufnahme-Erlaubnis – frage macOS"])
            CGRequestScreenCaptureAccess()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Klick aufs Dock-Symbol: Fenster wieder zeigen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if case .idle = state { showWindow(reason: "dock") }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.event("ende", [:])
        if case .recording(let rec, _, _, _) = state {
            // Beenden während der Aufnahme: Datei trotzdem fertig schreiben (kurz warten)
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                _ = try? await rec.stop()
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 5)
        }
    }

    // MARK: - Kamera-Fenster

    private func setUpCamera() {
        refreshCameras()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.camerasChanged() }
            }
        }
        camera.devicesForMenu = { [weak self] in self?.model.cameras ?? [] }
        camera.onPickDevice = { [weak self] id in self?.model.set(from: "kamera-menü") { $0.cameraID = id } }
        camera.onToggleMirror = { [weak self] in self?.model.set(from: "kamera-menü") { $0.cameraMirror.toggle() } }
        camera.onToggleChrome = { [weak self] in self?.model.set(from: "kamera-menü") { $0.cameraChrome.toggle() } }
        camera.onPickFormat = { [weak self] f, source in self?.model.set(from: source) { $0.cameraFormat = f } }
        camera.onPickEffect = { [weak self] e, source in self?.model.set(from: source) { $0.cameraEffect = e } }
        camera.onHide = { [weak self] in self?.model.set(from: "kamera-menü") { $0.cameraOn = false } }
        model.onCameraChange = { [weak self] in self?.applyCamera() }
        applyCamera()
    }

    private func camerasChanged() {
        refreshCameras()
        Log.event("kamera", ["aktion": "geraete-geaendert", "kameras": model.cameras.map(\.name)])
        if model.cameraOn { applyCamera() }
    }

    private func refreshCameras() {
        model.cameras = CameraController.devices()
        if !model.cameras.contains(where: { $0.id == model.cameraID }), let first = model.cameras.first {
            model.set(from: "automatisch") { $0.cameraID = first.id }
        }
    }

    private func applyCamera() {
        guard model.cameraOn else {
            camera.hide()
            return
        }
        let options = CameraController.Options(deviceID: model.cameraID, format: model.cameraFormat,
                                               mirror: model.cameraMirror, chrome: model.cameraChrome,
                                               effect: model.cameraEffect)
        camera.show(options) { [weak self] result in
            guard let self else { return }
            switch result {
            case .shown, .askingPermission:
                break
            case .denied:
                self.model.set(from: "system") { $0.cameraOn = false }
                self.showCameraPermissionHelp()
            case .noCamera:
                self.model.set(from: "system") { $0.cameraOn = false }
                self.showError("Keine Kamera gefunden.", nil)
            }
        }
    }

    private func showCameraPermissionHelp() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Kamera erlauben"
        alert.informativeText = "Schalte CharlieScreen unter Systemeinstellungen › Datenschutz & Sicherheit › Kamera ein."
        alert.addButton(withTitle: "Einstellungen öffnen")
        alert.addButton(withTitle: "Später")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    private func phase(of s: State) -> AppModel.Phase {
        switch s {
        case .idle: return .idle
        case .selecting: return .selecting
        case .starting: return .starting
        case .recording: return .recording
        case .stopping: return .saving
        }
    }

    // MARK: - Fenster

    /// Minimales App-Menü (⌘Q, ⌘W, ⌘M), weil die App jetzt ein normales Fenster hat.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        add(appMenu, "Rahmen setzen und aufnehmen (⌥⌘R)", #selector(menuStart))
        add(appMenu, "Bericht für Claude erstellen", #selector(writeReport))
        appMenu.addItem(.separator())
        add(appMenu, "CharlieScreen beenden", #selector(quit), key: "q", modifiers: [.command])
        appItem.submenu = appMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Fenster")
        windowMenu.addItem(NSMenuItem(title: "Schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Im Dock ablegen", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        add(windowMenu, "CharlieScreen-Fenster zeigen", #selector(menuShowWindow), key: "0", modifiers: [.command])
        windowItem.submenu = windowMenu
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    private func buildWindow() {
        let hosting = NSHostingView(rootView: ControlPanelView(model: model))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "CharlieScreen"
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Theme.background
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentView = hosting
        w.setContentSize(hosting.fittingSize)
        if !w.setFrameUsingName("CharlieScreenFenster") { w.center() }
        w.setFrameAutosaveName("CharlieScreenFenster")
        window = w
    }

    private func showWindow(reason: String) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        Log.event("fenster", ["aktion": "gezeigt", "grund": reason])
    }

    private func hideWindow(reason: String) {
        guard window.isVisible else { return }
        window.orderOut(nil)
        Log.event("fenster", ["aktion": "versteckt", "grund": reason])
    }

    // MARK: - Ablauf

    private func toggle(source: String) {
        switch state {
        case .idle: startSelection(source: source)
        case .recording: stopRecording(source: source)
        case .selecting(let c): c.cancel(reason: source)
        case .starting, .stopping: break
        }
    }

    private func startSelection(source: String) {
        guard case .idle = state else { return }
        Log.event("knopf", ["name": "rahmen-setzen", "quelle": source])
        guard CGPreflightScreenCaptureAccess() else {
            Log.event("fehler", ["wo": "start", "text": "Keine Bildschirmaufnahme-Erlaubnis"])
            showPermissionHelp()
            return
        }
        hideWindow(reason: "rahmen")
        let controller = SelectionController(format: model.format, onConfirm: { [weak self] sel in
            self?.startRecording(sel)
        }, onCancel: { [weak self] in
            guard let self else { return }
            self.state = .idle
            self.updateStatusButton()
            self.showWindow(reason: "abgebrochen")
        }, onFormat: { [weak self] f in
            self?.model.set(from: "overlay") { $0.format = f }
        })
        state = .selecting(controller)
        updateStatusButton()
        controller.present()
    }

    private func startRecording(_ sel: Selection) {
        state = .starting
        updateStatusButton()
        let output = sel.format.outputSize(model.resolution)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CharlieScreen-\(UUID().uuidString.prefix(8)).mp4")
        var req = RecordingRequest(displayID: sel.displayID, sourceRect: sel.sourceRect, output: output,
                                   fps: model.fps, showsCursor: model.showsCursor,
                                   capturesAudio: model.capturesAudio, fileURL: tmp)
        if let id = camera.visibleWindowID { req.includeWindowIDs = [id] }
        let native = FrameGeometry.nativePixels(sel.rect, scale: sel.scale)
        let recorder = Recorder()
        recorder.onUnexpectedStop = { [weak self] error in
            Task { @MainActor in
                guard let self, case .recording = self.state else { return }
                Log.error("aufnahme-abgebrochen", error)
                self.stopRecording(source: "system")
            }
        }
        Task { @MainActor in
            // dem Overlay einen Moment geben, ganz zu verschwinden
            try? await Task.sleep(nanoseconds: 150_000_000)
            do {
                try await recorder.start(req, context: [
                    "bildschirm": sel.screenName, "format": sel.format.rawValue,
                    "rahmenPunkte": Log.rect(sel.rect), "bildschirmPixel": native.description,
                    "scharf": FrameGeometry.isSharp(native: native, output: output),
                ])
                let hud = RecordingHUD(globalRect: sel.globalRect, screenFrame: sel.screenFrame) { [weak self] in
                    self?.stopRecording(source: "stopp-knopf")
                }
                hud.show()
                self.state = .recording(recorder, hud, Date(), sel)
                self.model.elapsed = 0
                self.startTimer()
                self.updateStatusButton()
            } catch {
                Log.error("start", error)
                self.state = .idle
                self.updateStatusButton()
                self.showWindow(reason: "startfehler")
                if let e = error as? RecorderError, case .noPermission = e {
                    self.showPermissionHelp()
                } else {
                    self.showError("Die Aufnahme konnte nicht starten.", error)
                }
            }
        }
    }

    private func stopRecording(source: String) {
        guard case .recording(let recorder, let hud, _, let sel) = state else { return }
        Log.event("knopf", ["name": "stopp", "quelle": source])
        state = .stopping
        hud.close()
        stopTimer()
        updateStatusButton()
        Task { @MainActor in
            do {
                let result = try await recorder.stop()
                let final = try self.moveToDestination(result.url, format: sel.format)
                Settings.shared.lastRecording = final
                let bytes = (try? FileManager.default.attributesOfItem(atPath: final.path)[.size] as? Int) ?? 0
                Log.event("gespeichert", ["datei": final.path, "bytes": bytes, "sekunden": result.seconds])
                let out = sel.format.outputSize(self.model.resolution)
                self.model.setLast(final, seconds: result.seconds, size: "\(sel.format.rawValue) · \(out)")
                NSSound(named: "Glass")?.play()
                if self.model.revealAfterRecording {
                    NSWorkspace.shared.activateFileViewerSelecting([final])
                }
                // Datei nachmessen (läuft im Hintergrund, nur fürs Log)
                Task.detached { await RecordingCheck.logCheck(of: final) }
            } catch {
                Log.error("stopp", error)
                self.showError("Die Aufnahme konnte nicht gespeichert werden.", error)
            }
            self.state = .idle
            self.updateStatusButton()
            self.showWindow(reason: "aufnahme-fertig")
        }
    }

    /// Fertige Datei aus dem Zwischenordner an ihren Platz (iCloud-Ordner erst, wenn sie komplett ist).
    private func moveToDestination(_ tmp: URL, format: AspectFormat) throws -> URL {
        let folder = model.saveLocation.ensuredFolder()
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

    // MARK: - Zeit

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
        model.elapsed = elapsed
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

    // MARK: - Menü (Menüleiste)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        Log.event("knopf", ["name": "menü-geöffnet"])

        switch state {
        case .recording:
            add(menu, "Aufnahme stoppen", #selector(menuStop), key: "r")
        case .idle:
            add(menu, "Rahmen setzen und aufnehmen …", #selector(menuStart), key: "r")
            add(menu, "Fenster zeigen", #selector(menuShowWindow))
        default:
            add(menu, "Bitte warten …", nil)
        }
        menu.addItem(.separator())

        let formatMenu = NSMenu()
        for f in AspectFormat.allCases {
            let item = add(formatMenu, f.label, #selector(pickFormat(_:)))
            item.representedObject = f.rawValue
            item.state = f == model.format ? .on : .off
        }
        submenu(menu, "Format: \(model.format.label)", formatMenu)

        let resMenu = NSMenu()
        for r in OutputResolution.allCases {
            let item = add(resMenu, "\(r.label) – \(model.format.outputSize(r))", #selector(pickResolution(_:)))
            item.representedObject = r.rawValue
            item.state = r == model.resolution ? .on : .off
        }
        submenu(menu, "Auflösung: \(model.format.outputSize(model.resolution))", resMenu)

        addToggle(menu, "Ton vom Mac aufnehmen", model.capturesAudio, #selector(toggleAudio))
        addToggle(menu, "Kamera-Fenster (⌥⌘K)", model.cameraOn, #selector(toggleCamera))
        menu.addItem(.separator())

        if let last = model.last {
            let header = NSMenuItem(title: "Letzte: \(last.url.lastPathComponent)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            add(menu, "Abspielen", #selector(playLast))
            add(menu, "Im Finder zeigen", #selector(revealLast))
            add(menu, "Per AirDrop senden …", #selector(airDropLast))
            menu.addItem(.separator())
        }

        add(menu, "Bericht für Claude erstellen", #selector(writeReport))
        let about = NSMenuItem(title: "CharlieScreen \(AppInfo.version) · ⌥⌘R startet/stoppt", action: nil, keyEquivalent: "")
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

    private func addToggle(_ menu: NSMenu, _ title: String, _ on: Bool, _ action: Selector) {
        let item = add(menu, title, action)
        item.state = on ? .on : .off
    }

    @objc private func menuStart() { startSelection(source: "menü") }
    @objc private func menuStop() { stopRecording(source: "menü") }
    @objc private func menuShowWindow() { showWindow(reason: "menü") }

    @objc private func pickFormat(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let f = AspectFormat(rawValue: raw) else { return }
        model.set(from: "menü") { $0.format = f }
    }

    @objc private func pickResolution(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let r = OutputResolution(rawValue: raw) else { return }
        model.set(from: "menü") { $0.resolution = r }
    }

    @objc private func toggleAudio() { model.set(from: "menü") { $0.capturesAudio.toggle() } }
    @objc private func toggleCamera() { model.set(from: "menü") { $0.cameraOn.toggle() } }
    @objc private func playLast() { model.playLast() }
    @objc private func revealLast() { model.revealLast() }
    @objc private func airDropLast() { model.airDropLast() }
    @objc private func writeReport() { model.writeReport() }

    @objc private func quit() {
        Log.event("knopf", ["name": "beenden"])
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
        alert.informativeText = (error?.localizedDescription ?? "")
            + "\n\nIm Fenster „Bericht für Claude“ drücken und die Datei mitschicken."
        alert.runModal()
    }
}
