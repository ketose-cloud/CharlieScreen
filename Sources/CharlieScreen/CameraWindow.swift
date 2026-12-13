import AppKit
import AVFoundation

struct CameraDevice: Hashable {
    let id: String
    let name: String
}

/// Schwebendes Kamera-Fensterchen: beliebige Kamera des Macs (eingebaut, extern, iPhone), so klein oder groß wie
/// gewünscht, Seitenverhältnis der Kamera bleibt fest. Liegt über allem (auch über dem Rahmen-Overlay) und ist als
/// einziges eigenes Fenster in der Aufnahme sichtbar.
///   ziehen = verschieben · Ecke ziehen / scrollen = Größe · Rechtsklick = Menü
@MainActor
final class CameraController: NSObject {
    /// Aktionen aus dem Rechtsklick-Menü (setzt der AppDelegate, damit Fenster und Einstellungen gleich bleiben).
    var onPickDevice: ((String) -> Void)?
    var onToggleMirror: (() -> Void)?
    var onHide: (() -> Void)?
    var devicesForMenu: (() -> [CameraDevice])?

    private var panel: CameraPanel?
    private var cameraView: CameraView?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "charliescreen.kamera")
    private var input: AVCaptureDeviceInput?
    private(set) var aspect: CGFloat = 16.0 / 9.0
    private(set) var deviceID: String?
    private(set) var mirror = true

    static let minWidth: CGFloat = 80

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Fenster-Nummer, damit die Aufnahme genau dieses eigene Fenster mit aufnimmt.
    var visibleWindowID: CGWindowID? {
        guard let p = panel, p.isVisible else { return nil }
        return CGWindowID(p.windowNumber)
    }

    static func devices() -> [CameraDevice] {
        let s = AVCaptureDevice.DiscoverySession(deviceTypes: deviceTypes, mediaType: .video, position: .unspecified)
        return s.devices.map { CameraDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    // MARK: - Ein / aus

    enum ShowResult { case shown, askingPermission, denied, noCamera }

    /// Zeigt das Fenster mit dieser Kamera. `completion` kommt nach der Erlaubnis-Frage nochmal.
    func show(deviceID wanted: String, mirror: Bool, completion: @escaping (ShowResult) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            Log.event("kamera", ["aktion": "erlaubnis-frage"])
            AVCaptureDevice.requestAccess(for: .video) { ok in
                Task { @MainActor in
                    Log.event("kamera", ["aktion": ok ? "erlaubt" : "abgelehnt"])
                    if ok { self.show(deviceID: wanted, mirror: mirror, completion: completion) } else { completion(.denied) }
                }
            }
            completion(.askingPermission)
            return
        default:
            Log.event("fehler", ["wo": "kamera", "text": "Kamera-Erlaubnis fehlt"])
            completion(.denied)
            return
        }

        let all = AVCaptureDevice.DiscoverySession(
            deviceTypes: CameraController.deviceTypes, mediaType: .video, position: .unspecified).devices
        guard let device = all.first(where: { $0.uniqueID == wanted }) ?? AVCaptureDevice.default(for: .video) ?? all.first else {
            Log.event("fehler", ["wo": "kamera", "text": "Keine Kamera gefunden"])
            completion(.noCamera)
            return
        }

        if device.uniqueID != deviceID {
            configure(device)
        }
        self.mirror = mirror
        ensurePanel()
        cameraView?.setMirror(mirror)
        fitPanelToAspect()
        panel?.orderFrontRegardless()
        let session = self.session
        sessionQueue.async {
            if !session.isRunning { session.startRunning() }
        }
        Log.event("kamera", ["aktion": "an", "geraet": device.localizedName, "seitenverhaeltnis": Double(aspect),
                             "spiegeln": mirror, "fenster": Log.rect(panel?.frame ?? .zero)])
        completion(.shown)
    }

    func hide() {
        guard let panel else { return }
        if panel.isVisible { Log.event("kamera", ["aktion": "aus"]) }
        panel.orderOut(nil)
        let session = self.session
        sessionQueue.async {
            if session.isRunning { session.stopRunning() }
        }
    }

    func setMirror(_ m: Bool) {
        mirror = m
        cameraView?.setMirror(m)
    }

    private static var deviceTypes: [AVCaptureDevice.DeviceType] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types += [.external, .continuityCamera]
        } else {
            types.append(.externalUnknown)
        }
        return types
    }

    private func configure(_ device: AVCaptureDevice) {
        session.beginConfiguration()
        if let input { session.removeInput(input) }
        input = nil
        do {
            let newInput = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(newInput) {
                session.addInput(newInput)
                input = newInput
            }
        } catch {
            Log.error("kamera-eingang", error)
        }
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        session.commitConfiguration()
        deviceID = device.uniqueID
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        if dims.width > 0 && dims.height > 0 {
            aspect = CGFloat(dims.width) / CGFloat(dims.height)
        }
        Log.event("kamera", ["aktion": "geraet", "geraet": device.localizedName,
                             "format": "\(dims.width)×\(dims.height)", "id": device.uniqueID])
    }

    // MARK: - Fenster

    private func ensurePanel() {
        guard panel == nil else { return }
        let frame = Settings.shared.cameraFrame ?? defaultFrame()
        let p = CameraPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.setFrame(frame, display: false)
        // über allem, auch über dem Rahmen-Overlay – so lässt es sich beim Ausrichten direkt verschieben
        p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.acceptsMouseMovedEvents = true
        p.sharingType = .readOnly            // muss in der Aufnahme sichtbar sein
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = CameraView(frame: CGRect(origin: .zero, size: frame.size), session: session, controller: self)
        p.contentView = view
        panel = p
        cameraView = view
    }

    private func defaultFrame() -> CGRect {
        let vf = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let w: CGFloat = 240
        let h = w / aspect
        return CGRect(x: vf.maxX - w - 24, y: vf.minY + 24, width: w, height: h)
    }

    /// Höhe ans Seitenverhältnis der Kamera anpassen (Breite und Mitte bleiben).
    private func fitPanelToAspect() {
        guard let panel else { return }
        let f = panel.frame
        let h = f.width / aspect
        guard abs(h - f.height) > 0.5 else { return }
        panel.setFrame(CGRect(x: f.minX, y: f.midY - h / 2, width: f.width, height: h), display: true)
        saveFrame()
    }

    func saveFrame() {
        if let f = panel?.frame { Settings.shared.cameraFrame = f }
    }

    /// Größe ändern um die Mitte (Scrollen, Menü).
    func resize(width: CGFloat, why: String) {
        guard let panel else { return }
        let old = panel.frame
        let maxW = (panel.screen ?? NSScreen.main)?.frame.width ?? 3000
        let w = min(max(width, CameraController.minWidth), maxW)
        let h = w / aspect
        panel.setFrame(CGRect(x: old.midX - w / 2, y: old.midY - h / 2, width: w, height: h), display: true)
        saveFrame()
        if why != "scrollen" {
            Log.event("kamera", ["aktion": "groesse-\(why)", "von": Log.rect(old), "nach": Log.rect(panel.frame)])
        }
    }

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let devMenu = NSMenu()
        for d in devicesForMenu?() ?? [] {
            let item = NSMenuItem(title: d.name, action: #selector(menuPickDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = d.id
            item.state = d.id == deviceID ? .on : .off
            devMenu.addItem(item)
        }
        let devItem = NSMenuItem(title: "Kamera", action: nil, keyEquivalent: "")
        devItem.submenu = devMenu
        menu.addItem(devItem)

        let mirrorItem = NSMenuItem(title: "Spiegeln", action: #selector(menuMirror), keyEquivalent: "")
        mirrorItem.target = self
        mirrorItem.state = mirror ? .on : .off
        menu.addItem(mirrorItem)

        let sizeMenu = NSMenu()
        for (title, w) in [("Mini", 120.0), ("Klein", 180.0), ("Mittel", 280.0), ("Groß", 440.0)] {
            let item = NSMenuItem(title: title, action: #selector(menuSize(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(w)
            sizeMenu.addItem(item)
        }
        let sizeItem = NSMenuItem(title: "Größe", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)
        menu.addItem(.separator())
        let hideItem = NSMenuItem(title: "Kamera ausblenden (⌥⌘K)", action: #selector(menuHide), keyEquivalent: "")
        hideItem.target = self
        menu.addItem(hideItem)
        return menu
    }

    @objc private func menuPickDevice(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onPickDevice?(id) }
    }
    @objc private func menuMirror() { onToggleMirror?() }
    @objc private func menuSize(_ sender: NSMenuItem) { resize(width: CGFloat(sender.tag), why: "menü") }
    @objc private func menuHide() { onHide?() }
}

final class CameraPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

/// Zeigt das Kamerabild, kümmert sich um Verschieben und Größe.
@MainActor
final class CameraView: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    private weak var controller: CameraController?

    private enum Drag {
        case none
        case move(startMouse: CGPoint, startOrigin: CGPoint)
        case resize(anchor: CGPoint, dirX: CGFloat, dirY: CGFloat)
    }
    private var drag: Drag = .none
    private var dragStartFrame: CGRect = .zero
    private var scrollStart: CGRect?
    private let corner: CGFloat = 18

    init(frame: CGRect, session: AVCaptureSession, controller: CameraController) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        self.controller = controller
        super.init(frame: frame)
        let root = CALayer()
        root.cornerRadius = 12
        root.masksToBounds = true
        root.backgroundColor = NSColor.black.cgColor
        root.borderWidth = 1
        root.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer = root
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        preview.frame = bounds
        root.addSublayer(preview)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht benutzt") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = preview.affineTransform()
        preview.setAffineTransform(.identity)
        preview.frame = bounds
        preview.setAffineTransform(t)
        CATransaction.commit()
    }

    /// Spiegeln über die Ebene (eindeutig, egal was die Kamera-Verbindung automatisch macht).
    func setMirror(_ mirror: Bool) {
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = false
        }
        preview.setAffineTransform(mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func cornerHit(_ p: CGPoint) -> (CGFloat, CGFloat)? {
        let nearLeft = p.x < corner, nearRight = p.x > bounds.width - corner
        let nearBottom = p.y < corner, nearTop = p.y > bounds.height - corner
        if (nearLeft || nearRight) && (nearBottom || nearTop) {
            return (nearRight ? 1 : -1, nearTop ? 1 : -1)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let p = convert(event.locationInWindow, from: nil)
        dragStartFrame = window.frame
        if let (dx, dy) = cornerHit(p) {
            let f = window.frame
            let anchor = CGPoint(x: dx > 0 ? f.minX : f.maxX, y: dy > 0 ? f.minY : f.maxY)
            drag = .resize(anchor: anchor, dirX: dx, dirY: dy)
        } else {
            drag = .move(startMouse: NSEvent.mouseLocation, startOrigin: window.frame.origin)
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let controller else { return }
        let m = NSEvent.mouseLocation
        switch drag {
        case .move(let startMouse, let startOrigin):
            window.setFrameOrigin(CGPoint(x: startOrigin.x + m.x - startMouse.x, y: startOrigin.y + m.y - startMouse.y))
        case .resize(let a, let dx, let dy):
            let aspect = controller.aspect
            let maxW = (window.screen ?? NSScreen.main)?.frame.width ?? 3000
            var w = max(abs(m.x - a.x), abs(m.y - a.y) * aspect)
            w = min(max(w, CameraController.minWidth), maxW)
            let h = w / aspect
            let x = dx > 0 ? a.x : a.x - w
            let y = dy > 0 ? a.y : a.y - h
            window.setFrame(CGRect(x: x, y: y, width: w, height: h), display: true)
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let window else { return }
        let kind: String
        switch drag {
        case .move: kind = "verschoben"
        case .resize: kind = "groesse-ecke"
        case .none: kind = ""
        }
        drag = .none
        if !kind.isEmpty && window.frame != dragStartFrame {
            controller?.saveFrame()
            Log.event("kamera", ["aktion": kind, "von": Log.rect(dragStartFrame), "nach": Log.rect(window.frame)])
        }
        updateCursor(convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let window, let controller else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        guard dy != 0 else { return }
        if scrollStart == nil { scrollStart = window.frame }
        controller.resize(width: window.frame.width * (1 + dy * 0.006), why: "scrollen")
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(scrollIdle), object: nil)
        perform(#selector(scrollIdle), with: nil, afterDelay: 0.6)
    }

    @objc private func scrollIdle() {
        if let start = scrollStart, let window, start != window.frame {
            Log.event("kamera", ["aktion": "groesse-scrollen", "von": Log.rect(start), "nach": Log.rect(window.frame)])
        }
        scrollStart = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        Log.event("kamera", ["aktion": "rechtsklick-menü"])
        return controller?.contextMenu()
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(convert(event.locationInWindow, from: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(_ p: CGPoint) {
        if cornerHit(p) != nil { NSCursor.crosshair.set() } else { NSCursor.openHand.set() }
    }
}
