import AppKit
import AVFoundation
import CoreImage

struct CameraDevice: Hashable {
    let id: String
    let name: String
}

/// Format des Kamerabilds. Das Bild wird mittig zugeschnitten (nicht verzerrt).
enum CameraFormat: String, CaseIterable {
    case wide = "16:9"
    case classic = "4:3"
    case square = "1:1"
    case portrait = "4:5"
    case tall = "9:16"

    var aspect: CGFloat {
        switch self {
        case .wide: return 16.0 / 9.0
        case .classic: return 4.0 / 3.0
        case .square: return 1
        case .portrait: return 4.0 / 5.0
        case .tall: return 9.0 / 16.0
        }
    }

    var label: String {
        switch self {
        case .wide: return "16:9 quer"
        case .classic: return "4:3 quer"
        case .square: return "1:1 quadratisch"
        case .portrait: return "4:5 hoch"
        case .tall: return "9:16 hoch"
        }
    }

    /// Gelber Punkt: nächstes Format (4:3 zuerst, weil es am meisten genutzt wird).
    static let cycle: [CameraFormat] = [.classic, .wide, .square, .portrait, .tall]

    var next: CameraFormat {
        let c = CameraFormat.cycle
        return c[((c.firstIndex(of: self) ?? 0) + 1) % c.count]
    }
}

/// Look des Kamerabilds (grüner Punkt schaltet weiter).
enum CameraEffect: String, CaseIterable {
    case neutral, warm, mono, vintage

    var label: String {
        switch self {
        case .neutral: return "Neutral"
        case .warm: return "Warm"
        case .mono: return "Schwarzweiß"
        case .vintage: return "Vintage"
        }
    }

    var next: CameraEffect {
        let all = CameraEffect.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }

    func apply(_ img: CIImage) -> CIImage {
        switch self {
        case .neutral:
            return img
        case .warm:
            let m = CIFilter(name: "CIColorMatrix")!
            m.setValue(img, forKey: kCIInputImageKey)
            m.setValue(CIVector(x: 1.06, y: 0, z: 0, w: 0), forKey: "inputRVector")
            m.setValue(CIVector(x: 0, y: 1.0, z: 0, w: 0), forKey: "inputGVector")
            m.setValue(CIVector(x: 0, y: 0, z: 0.88, w: 0), forKey: "inputBVector")
            let c = CIFilter(name: "CIColorControls")!
            c.setValue(m.outputImage, forKey: kCIInputImageKey)
            c.setValue(1.08, forKey: kCIInputSaturationKey)
            c.setValue(1.04, forKey: kCIInputContrastKey)
            return c.outputImage ?? img
        case .mono:
            let f = CIFilter(name: "CIPhotoEffectNoir")!
            f.setValue(img, forKey: kCIInputImageKey)
            return f.outputImage ?? img
        case .vintage:
            let f = CIFilter(name: "CIPhotoEffectInstant")!
            f.setValue(img, forKey: kCIInputImageKey)
            let v = CIFilter(name: "CIVignette")!
            v.setValue(f.outputImage, forKey: kCIInputImageKey)
            v.setValue(0.9, forKey: kCIInputIntensityKey)
            v.setValue(max(img.extent.width, img.extent.height) * 0.9, forKey: kCIInputRadiusKey)
            return v.outputImage?.cropped(to: img.extent) ?? img
        }
    }
}

/// Bekommt die Kamerabilder, schneidet sie aufs Format zu, spiegelt, legt den Look drüber und rechnet sie genau auf
/// die Pixelgröße des Fensters herunter. So ist im Fenster (und damit im Video) exakt das zu sehen, was eingestellt ist.
final class CameraFrameSink: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var target = CGSize(width: 520, height: 390)
    private var mirror = true
    private var effect: CameraEffect = .neutral
    private let context = CIContext(options: [.cacheIntermediates: false])
    /// Bekommt jedes fertige Bild (auf der Bild-Warteschlange; der Empfänger springt selbst auf den Hauptthread).
    var onFrame: (@Sendable (CGImage) -> Void)?

    func update(target: CGSize, mirror: Bool, effect: CameraEffect) {
        lock.lock()
        self.target = CGSize(width: max(2, target.width.rounded()), height: max(2, target.height.rounded()))
        self.mirror = mirror
        self.effect = effect
        lock.unlock()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        let t = target, m = mirror, fx = effect
        lock.unlock()

        var img = CIImage(cvPixelBuffer: pb)
        let src = img.extent
        let aspect = t.width / t.height
        var crop = src
        if src.width / src.height > aspect {
            crop.size.width = src.height * aspect
            crop.origin.x = src.minX + (src.width - crop.width) / 2
        } else {
            crop.size.height = src.width / aspect
            crop.origin.y = src.minY + (src.height - crop.height) / 2
        }
        img = img.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        let scale = t.width / crop.width
        img = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if m {
            img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -t.width, y: 0))
        }
        img = fx.apply(img)
        guard let cg = context.createCGImage(img, from: CGRect(origin: .zero, size: t)) else { return }
        onFrame?(cg)
    }
}

/// Schwebendes Kamera-Fensterchen im macOS-Look: Titelleiste mit den drei Punkten (= Formate), Kameraname,
/// runde Ecken, Schatten. Beliebige Kamera, beliebig klein, Format fest. Liegt über allem (auch über dem
/// Rahmen-Overlay) und ist als einziges eigenes Fenster in der Aufnahme sichtbar.
///   ziehen = verschieben · Ecke ziehen / scrollen = Größe · Punkte = Format · Rechtsklick = Menü
@MainActor
final class CameraController: NSObject {
    /// Aktionen aus Fenster und Rechtsklick-Menü (setzt der AppDelegate, damit Mini-Fenster und Einstellungen gleich bleiben).
    var onPickDevice: ((String) -> Void)?
    var onPickFormat: ((CameraFormat, String) -> Void)?
    var onPickEffect: ((CameraEffect, String) -> Void)?
    var onToggleMirror: (() -> Void)?
    var onToggleChrome: (() -> Void)?
    var onHide: (() -> Void)?
    var devicesForMenu: (() -> [CameraDevice])?

    private var panel: CameraPanel?
    private var cameraView: CameraView?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "charliescreen.kamera")
    private var input: AVCaptureDeviceInput?
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sink = CameraFrameSink()
    private let sinkQueue = DispatchQueue(label: "charliescreen.kamera.bilder", qos: .userInteractive)
    private(set) var deviceID: String?
    private(set) var deviceName = ""
    private(set) var format: CameraFormat = .wide
    private(set) var chrome = true
    private(set) var mirror = true
    private(set) var effect: CameraEffect = .neutral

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

    private static var deviceTypes: [AVCaptureDevice.DeviceType] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types += [.external, .continuityCamera]
        } else {
            types.append(.externalUnknown)
        }
        return types
    }

    // MARK: - Maße

    /// Höhe der Titelleiste: wächst mit dem Fenster (wie ein verkleinertes echtes Fenster), höchstens 28 pt wie bei macOS.
    func barHeight(forWidth w: CGFloat) -> CGFloat {
        chrome ? min(28, max(12, w * 0.07)) : 0
    }

    func height(forWidth w: CGFloat) -> CGFloat {
        w / format.aspect + barHeight(forWidth: w)
    }

    // MARK: - Ein / aus

    enum ShowResult { case shown, askingPermission, denied, noCamera }

    struct Options: Equatable {
        var deviceID: String
        var format: CameraFormat
        var mirror: Bool
        var chrome: Bool
        var effect: CameraEffect
    }

    /// Zeigt das Fenster mit diesen Einstellungen. `completion` kommt nach der Erlaubnis-Frage nochmal.
    func show(_ o: Options, completion: @escaping (ShowResult) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            Log.event("kamera", ["aktion": "erlaubnis-frage"])
            AVCaptureDevice.requestAccess(for: .video) { ok in
                Task { @MainActor in
                    Log.event("kamera", ["aktion": ok ? "erlaubt" : "abgelehnt"])
                    if ok { self.show(o, completion: completion) } else { completion(.denied) }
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
        guard let device = all.first(where: { $0.uniqueID == o.deviceID }) ?? AVCaptureDevice.default(for: .video) ?? all.first else {
            Log.event("fehler", ["wo": "kamera", "text": "Keine Kamera gefunden"])
            completion(.noCamera)
            return
        }

        let wasVisible = isVisible
        if device.uniqueID != deviceID { configure(device) }
        let layoutChanged = o.format != format || o.chrome != chrome
        format = o.format
        chrome = o.chrome
        mirror = o.mirror
        effect = o.effect
        ensurePanel()
        cameraView?.apply(chrome: chrome, title: deviceName, format: format)
        if layoutChanged || !wasVisible { fitPanel() }
        updateSink()
        panel?.orderFrontRegardless()
        let session = self.session
        sessionQueue.async {
            if !session.isRunning { session.startRunning() }
        }
        if !wasVisible {
            Log.event("kamera", ["aktion": "an", "geraet": deviceName, "format": format.rawValue, "spiegeln": mirror,
                                 "look": effect.rawValue,
                                 "rahmen": chrome, "fenster": Log.rect(panel?.frame ?? .zero)])
        }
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
        if !session.outputs.contains(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(sink, queue: sinkQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        }
        session.commitConfiguration()
        deviceID = device.uniqueID
        deviceName = device.localizedName
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        Log.event("kamera", ["aktion": "geraet", "geraet": device.localizedName,
                             "kameraformat": "\(dims.width)×\(dims.height)", "id": device.uniqueID])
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
        p.hasShadow = true                   // echter Fensterschatten, kommt mit ins Video
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.acceptsMouseMovedEvents = true
        p.sharingType = .readOnly            // muss in der Aufnahme sichtbar sein
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = CameraView(frame: CGRect(origin: .zero, size: frame.size), controller: self)
        p.contentView = view
        panel = p
        cameraView = view
        sink.onFrame = { [weak view] img in
            Task { @MainActor in view?.showFrame(img) }
        }
    }

    /// Pixelgröße des Bildbereichs an die Bildverarbeitung geben (bei jeder Größenänderung).
    func updateSink() {
        guard let view = cameraView else { return }
        let scale = panel?.backingScaleFactor ?? 2
        let size = view.videoRect.size
        // Höchstens 1920 Pixel breit (mehr liefert die Kamera ohnehin nicht)
        let factor = min(scale, 1920 / max(size.width, 1))
        sink.update(target: CGSize(width: size.width * factor, height: size.height * factor), mirror: mirror, effect: effect)
    }

    private func defaultFrame() -> CGRect {
        let vf = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let w: CGFloat = 260
        let h = height(forWidth: w)
        return CGRect(x: vf.maxX - w - 24, y: vf.minY + 24, width: w, height: h)
    }

    /// Höhe an Format und Titelleiste anpassen (Breite und Mitte bleiben).
    private func fitPanel() {
        guard let panel else { return }
        let f = panel.frame
        let h = height(forWidth: f.width)
        if abs(h - f.height) > 0.5 {
            setPanelFrame(CGRect(x: f.minX, y: f.midY - h / 2, width: f.width, height: h))
        }
        saveFrame()
    }

    func setPanelFrame(_ r: CGRect) {
        guard let panel else { return }
        panel.setFrame(r, display: true)
        panel.invalidateShadow()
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
        let h = height(forWidth: w)
        setPanelFrame(CGRect(x: old.midX - w / 2, y: old.midY - h / 2, width: w, height: h))
        saveFrame()
        if why != "scrollen" {
            Log.event("kamera", ["aktion": "groesse-\(why)", "von": Log.rect(old), "nach": Log.rect(panel.frame)])
        }
    }

    /// Ampel: rot = schließen, gelb = nächstes Format, grün = nächster Look.
    func dotClicked(_ i: Int) {
        switch i {
        case 0: onHide?()
        case 1: onPickFormat?(format.next, "ampel-gelb")
        default: onPickEffect?(effect.next, "ampel-grün")
        }
    }

    func dotTooltip(_ i: Int) -> String {
        switch i {
        case 0: return "Kamera schließen"
        case 1: return "Format: \(format.next.label)"
        default: return "Look: \(effect.next.label)"
        }
    }

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector, on: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            return i
        }

        let formatMenu = NSMenu()
        for f in CameraFormat.allCases {
            let i = item(f.label, #selector(menuFormat(_:)), on: f == format)
            i.representedObject = f.rawValue
            formatMenu.addItem(i)
        }
        let formatItem = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        formatItem.submenu = formatMenu
        menu.addItem(formatItem)

        let fxMenu = NSMenu()
        for e in CameraEffect.allCases {
            let i = item(e.label, #selector(menuEffect(_:)), on: e == effect)
            i.representedObject = e.rawValue
            fxMenu.addItem(i)
        }
        let fxItem = NSMenuItem(title: "Look", action: nil, keyEquivalent: "")
        fxItem.submenu = fxMenu
        menu.addItem(fxItem)

        let devMenu = NSMenu()
        for d in devicesForMenu?() ?? [] {
            let i = item(d.name, #selector(menuPickDevice(_:)), on: d.id == deviceID)
            i.representedObject = d.id
            devMenu.addItem(i)
        }
        let devItem = NSMenuItem(title: "Kamera", action: nil, keyEquivalent: "")
        devItem.submenu = devMenu
        menu.addItem(devItem)

        let sizeMenu = NSMenu()
        for (title, w) in [("Mini", 120.0), ("Klein", 180.0), ("Mittel", 280.0), ("Groß", 440.0)] {
            let i = item(title, #selector(menuSize(_:)))
            i.tag = Int(w)
            sizeMenu.addItem(i)
        }
        let sizeItem = NSMenuItem(title: "Größe", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        menu.addItem(item("Fensterrahmen (macOS-Look)", #selector(menuChrome), on: chrome))
        menu.addItem(item("Spiegeln", #selector(menuMirror), on: mirror))
        menu.addItem(.separator())
        menu.addItem(item("Kamera ausblenden (⌥⌘K)", #selector(menuHide)))
        return menu
    }

    @objc private func menuFormat(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let f = CameraFormat(rawValue: raw) { onPickFormat?(f, "kamera-menü") }
    }
    @objc private func menuEffect(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let e = CameraEffect(rawValue: raw) { onPickEffect?(e, "kamera-menü") }
    }
    @objc private func menuPickDevice(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { onPickDevice?(id) }
    }
    @objc private func menuMirror() { onToggleMirror?() }
    @objc private func menuChrome() { onToggleChrome?() }
    @objc private func menuSize(_ sender: NSMenuItem) { resize(width: CGFloat(sender.tag), why: "menü") }
    @objc private func menuHide() { onHide?() }
}

final class CameraPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

/// Zeichnet das Fenster (Titelleiste, Ampel, Titel) und das Kamerabild; kümmert sich um Verschieben und Größe.
@MainActor
final class CameraView: NSView {
    private let videoLayer = CALayer()
    private weak var controller: CameraController?

    private let root = CALayer()
    private let bar = CALayer()
    private let hairline = CALayer()
    private let titleLayer = CATextLayer()
    private var dotLayers: [CAShapeLayer] = []
    private var glyphLayers: [CAShapeLayer] = []

    private var chrome = true
    private var format: CameraFormat = .wide
    private var hoveringBar = false

    // Ampel-Farben wie macOS (Füllung, Rand) und die Farbe der Symbole beim Drüberfahren
    private static let dotColors: [(UInt32, UInt32)] = [(0xff5f57, 0xe0443e), (0xfebc2e, 0xdea123), (0x28c840, 0x1aab29)]
    private static let glyphColors: [UInt32] = [0x820005, 0x985712, 0x0b650d]

    /// × (rot), − (gelb), zwei Dreiecke nach außen (grün, Vollbild) – im Punkt mit Durchmesser `d`.
    static func glyphPath(_ i: Int, size d: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let c = d / 2
        switch i {
        case 0:
            let k = d * 0.2
            p.move(to: CGPoint(x: c - k, y: c - k)); p.addLine(to: CGPoint(x: c + k, y: c + k))
            p.move(to: CGPoint(x: c - k, y: c + k)); p.addLine(to: CGPoint(x: c + k, y: c - k))
        case 1:
            let k = d * 0.25
            p.move(to: CGPoint(x: c - k, y: c)); p.addLine(to: CGPoint(x: c + k, y: c))
        default:
            let k = d * 0.24, t = d * 0.08
            // oben links
            p.move(to: CGPoint(x: c - k, y: c + k))
            p.addLine(to: CGPoint(x: c + t, y: c + k))
            p.addLine(to: CGPoint(x: c - k, y: c - t))
            p.closeSubpath()
            // unten rechts
            p.move(to: CGPoint(x: c + k, y: c - k))
            p.addLine(to: CGPoint(x: c - t, y: c - k))
            p.addLine(to: CGPoint(x: c + k, y: c + t))
            p.closeSubpath()
        }
        return p
    }

    private enum Drag {
        case none
        case move(startMouse: CGPoint, startOrigin: CGPoint)
        case resize(anchor: CGPoint, dirX: CGFloat, dirY: CGFloat)
        case edge(EdgeSide, start: CGRect)
        case dot(Int)
    }
    private enum EdgeSide { case left, right, top, bottom }
    private var drag: Drag = .none
    private var dragStartFrame: CGRect = .zero
    private var scrollStart: CGRect?
    private let corner: CGFloat = 20
    private let edge: CGFloat = 8

    init(frame: CGRect, controller: CameraController) {
        self.controller = controller
        super.init(frame: frame)

        root.masksToBounds = true
        root.backgroundColor = Theme.hex(0x1c1c1e).cgColor
        root.borderWidth = 0.5
        root.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        layer = root
        wantsLayer = true

        videoLayer.contentsGravity = .resizeAspectFill   // Bilder kommen schon passend zugeschnitten
        videoLayer.backgroundColor = NSColor.black.cgColor
        root.addSublayer(videoLayer)

        bar.backgroundColor = Theme.hex(0x2c2c2e).cgColor
        hairline.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        bar.addSublayer(hairline)
        titleLayer.alignmentMode = .center
        titleLayer.foregroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
        titleLayer.truncationMode = .end
        bar.addSublayer(titleLayer)
        for (fill, stroke) in CameraView.dotColors {
            let d = CAShapeLayer()
            d.fillColor = Theme.hex(fill).cgColor
            d.strokeColor = Theme.hex(stroke).cgColor
            bar.addSublayer(d)
            dotLayers.append(d)
            let g = CAShapeLayer()
            g.lineCap = .round
            g.isHidden = true
            d.addSublayer(g)
            glyphLayers.append(g)
        }
        root.addSublayer(bar)

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        layoutChrome()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht benutzt") }

    func apply(chrome: Bool, title: String, format: CameraFormat) {
        self.chrome = chrome
        self.format = format
        titleLayer.string = title
        layoutChrome()
    }

    /// Bildbereich unter der Titelleiste.
    var videoRect: CGRect {
        let bh = chrome ? barHeight : 0
        return CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - bh))
    }

    func showFrame(_ img: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.contents = img
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        titleLayer.contentsScale = scale
        for l in dotLayers + glyphLayers { l.contentsScale = scale }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutChrome()
        controller?.updateSink()
    }

    private var barHeight: CGFloat { controller?.barHeight(forWidth: bounds.width) ?? 0 }

    private func dotRects() -> [CGRect] {
        let bh = barHeight
        let s = bh / 28
        let d = 12 * s
        return (0..<3).map { i in
            CGRect(x: (14 + 20 * CGFloat(i)) * s - d / 2, y: bounds.height - bh / 2 - d / 2, width: d, height: d)
        }
    }

    private func layoutChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = bounds.width, h = bounds.height
        let bh = chrome ? barHeight : 0
        root.cornerRadius = chrome ? min(10, max(4, w * 0.035)) : min(12, max(4, w * 0.04))

        // Kamerabild unter der Leiste (Zuschnitt, Spiegeln und Look macht CameraFrameSink)
        videoLayer.frame = CGRect(x: 0, y: 0, width: w, height: max(0, h - bh))

        bar.isHidden = !chrome
        bar.frame = CGRect(x: 0, y: h - bh, width: w, height: bh)
        hairline.frame = CGRect(x: 0, y: 0, width: w, height: 0.5)

        let s = bh / 28
        let rects = dotRects()
        for (i, d) in dotLayers.enumerated() {
            let r = rects[i].offsetBy(dx: 0, dy: -(h - bh))       // in Leisten-Koordinaten
            d.frame = r
            d.path = CGPath(ellipseIn: CGRect(origin: .zero, size: r.size), transform: nil)
            d.lineWidth = max(0.5, 0.5 * s)
            // Symbole wie bei macOS beim Drüberfahren: × − und die Vollbild-Pfeile. Dass die Punkte das Format wechseln,
            // sieht man ihnen bewusst nicht an – im Video soll es wie ein echtes Apple-Fenster aussehen.
            let g = glyphLayers[i]
            g.frame = CGRect(origin: .zero, size: r.size)
            g.path = CameraView.glyphPath(i, size: r.width)
            g.lineWidth = max(0.7, 1.1 * s)
            let ink = Theme.hex(CameraView.glyphColors[i]).cgColor
            g.strokeColor = i == 2 ? nil : ink
            g.fillColor = i == 2 ? ink : nil
            g.isHidden = !hoveringBar
        }

        let fontSize = 12.5 * s
        titleLayer.fontSize = fontSize
        titleLayer.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let left = (14 + 20 * 2) * s + 10 * s
        titleLayer.frame = CGRect(x: left, y: (bh - fontSize * 1.25) / 2, width: max(0, w - 2 * left), height: fontSize * 1.25)
        titleLayer.isHidden = w < 200
        CATransaction.commit()
    }

    // MARK: Maus

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Alle vier Ecken skalieren (die Ampel-Punkte haben Vorrang, sie werden vorher geprüft).
    private func cornerHit(_ p: CGPoint) -> (CGFloat, CGFloat)? {
        let nearLeft = p.x < corner, nearRight = p.x > bounds.width - corner
        let nearBottom = p.y < corner, nearTop = p.y > bounds.height - corner
        if (nearLeft || nearRight) && (nearBottom || nearTop) {
            return (nearRight ? 1 : -1, nearTop ? 1 : -1)
        }
        return nil
    }

    private func edgeHit(_ p: CGPoint) -> EdgeSide? {
        if p.x < edge { return .left }
        if p.x > bounds.width - edge { return .right }
        if p.y < edge { return .bottom }
        if p.y > bounds.height - edge { return .top }
        return nil
    }

    private func dotHit(_ p: CGPoint) -> Int? {
        guard chrome else { return nil }
        for (i, r) in dotRects().enumerated() where r.insetBy(dx: -3, dy: -3).contains(p) { return i }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let p = convert(event.locationInWindow, from: nil)
        dragStartFrame = window.frame
        if let i = dotHit(p) {
            drag = .dot(i)
            dotLayers[i].opacity = 0.7
        } else if let (dx, dy) = cornerHit(p) {
            let f = window.frame
            let anchor = CGPoint(x: dx > 0 ? f.minX : f.maxX, y: dy > 0 ? f.minY : f.maxY)
            drag = .resize(anchor: anchor, dirX: dx, dirY: dy)
        } else if let side = edgeHit(p) {
            drag = .edge(side, start: window.frame)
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
            let maxW = (window.screen ?? NSScreen.main)?.frame.width ?? 3000
            // Breite aus der größeren Bewegung; Höhe = Bild im Format + Titelleiste
            let fromHeight = (abs(m.y - a.y) - controller.barHeight(forWidth: abs(m.x - a.x))) * controller.format.aspect
            var w = max(abs(m.x - a.x), fromHeight)
            w = min(max(w, CameraController.minWidth), maxW)
            let h = controller.height(forWidth: w)
            controller.setPanelFrame(CGRect(x: dx > 0 ? a.x : a.x - w, y: dy > 0 ? a.y : a.y - h, width: w, height: h))
        case .edge(let side, let f):
            // Kante ziehen: gegenüberliegende Kante bleibt, die andere Achse bleibt mittig
            let maxW = (window.screen ?? NSScreen.main)?.frame.width ?? 3000
            var w: CGFloat
            switch side {
            case .left: w = f.maxX - m.x
            case .right: w = m.x - f.minX
            case .top, .bottom:
                let h = side == .top ? m.y - f.minY : f.maxY - m.y
                w = (h - controller.barHeight(forWidth: f.width)) * controller.format.aspect
            }
            w = min(max(w, CameraController.minWidth), maxW)
            let h = controller.height(forWidth: w)
            let r: CGRect
            switch side {
            case .left: r = CGRect(x: f.maxX - w, y: f.midY - h / 2, width: w, height: h)
            case .right: r = CGRect(x: f.minX, y: f.midY - h / 2, width: w, height: h)
            case .top: r = CGRect(x: f.midX - w / 2, y: f.minY, width: w, height: h)
            case .bottom: r = CGRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
            }
            controller.setPanelFrame(r)
        case .dot, .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let window else { return }
        let p = convert(event.locationInWindow, from: nil)
        var kind = ""
        switch drag {
        case .move: kind = "verschoben"
        case .resize: kind = "groesse-ecke"
        case .edge: kind = "groesse-kante"
        case .dot(let i):
            dotLayers[i].opacity = 1
            if dotHit(p) == i { controller?.dotClicked(i) }
        case .none: break
        }
        drag = .none
        if !kind.isEmpty && window.frame != dragStartFrame {
            controller?.saveFrame()
            Log.event("kamera", ["aktion": kind, "von": Log.rect(dragStartFrame), "nach": Log.rect(window.frame)])
        }
        updateHover(p)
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
        updateHover(convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        updateHover(CGPoint(x: -100, y: -100))
    }

    private func updateHover(_ p: CGPoint) {
        // wie macOS: Symbole nur, wenn die Maus über der Punkte-Gruppe ist
        let rects = dotRects()
        let overBar = chrome && rects[0].union(rects[2]).insetBy(dx: -4, dy: -4).contains(p)
        if overBar != hoveringBar {
            hoveringBar = overBar
            layoutChrome()
        }
        guard bounds.contains(p) else { return }
        if dotHit(p) != nil {
            NSCursor.pointingHand.set()
        } else if cornerHit(p) != nil {
            NSCursor.crosshair.set()
        } else if let side = edgeHit(p) {
            (side == .left || side == .right ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
        } else {
            NSCursor.openHand.set()
        }
        toolTip = dotHit(p).flatMap { controller?.dotTooltip($0) }   // Tooltip ist nie im Video
    }
}
