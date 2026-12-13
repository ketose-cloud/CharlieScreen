import AppKit
import CharlieCore

/// Ergebnis der Auswahl: welcher Bildschirm, welcher Ausschnitt, welches Format.
struct Selection {
    let displayID: CGDirectDisplayID
    let screenName: String
    /// Bildschirm in globalen Koordinaten (AppKit, Ursprung unten links).
    let screenFrame: CGRect
    /// Rahmen relativ zum Bildschirm (Punkte, Ursprung unten links).
    let rect: CGRect
    let scale: CGFloat
    let format: AspectFormat

    var globalRect: CGRect { rect.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY) }
    var sourceRect: CGRect { FrameGeometry.sourceRect(for: rect, screenHeight: screenFrame.height) }
}

/// Randloses Vollbild-Fenster, das Tastatur annehmen darf.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Nie unter die Menüleiste schieben lassen (0.7.0: auf dem MacBook mit Notch lag der gezeichnete Rahmen sonst
    /// um die Menüleistenhöhe neben dem, was aufgenommen wurde).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Zeigt auf jedem Bildschirm ein abgedunkeltes Overlay. Auf einem davon liegt der Rahmen mit Drittel-Raster.
/// Nur der Rahmen (mit Griffzone) und die Werkzeugleiste nehmen Klicks an – daneben klickt man ganz normal auf
/// alles darunter (0.5.0: vorher sprang der Rahmen bei einem Klick daneben dorthin).
/// Solange ⌘ gedrückt ist, gehen auch Klicks in den Rahmen durch. ⌘Z / „Zurück“ macht den letzten Schritt rückgängig.
/// Klick auf einen anderen Bildschirm holt den Rahmen dorthin.
@MainActor
final class SelectionController {
    private var panels: [OverlayPanel] = []
    private var views: [OverlayView] = []
    private weak var activeView: OverlayView?
    private(set) var format: AspectFormat
    private let onConfirm: (Selection) -> Void
    private let onCancel: () -> Void
    private let onFormat: (AspectFormat) -> Void
    private var modifierTimer: Timer?
    private(set) var passThrough = false
    /// Frühere Stände (Format, Rahmen) für ⌘Z.
    private var history: [(AspectFormat, CGRect)] = []

    init(format: AspectFormat, onConfirm: @escaping (Selection) -> Void, onCancel: @escaping () -> Void,
         onFormat: @escaping (AspectFormat) -> Void) {
        self.format = format
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        self.onFormat = onFormat
    }

    func present() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { onCancel(); return }
        let mouse = NSEvent.mouseLocation
        let start = screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? screens.first(where: { $0.displayID == Settings.shared.lastDisplayID })
            ?? NSScreen.main ?? screens[0]

        for screen in screens {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            if panel.frame != screen.frame {
                Log.event("overlay", ["aktion": "fenster-verschoben", "fenster": Log.rect(panel.frame), "bildschirm": Log.rect(screen.frame)])
                panel.setFrame(screen.frame, display: false)
            }
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.sharingType = .none
            // ausdrücklich false: dann bekommt das Fenster auch Klicks auf durchsichtige Stellen
            // (sonst gehen Klicks in den Rahmen an das Fenster darunter)
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, controller: self)
            panel.contentView = view
            panel.orderFrontRegardless()
            panels.append(panel)
            views.append(view)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let v = views.first(where: { $0.screen == start }) ?? views.first {
            activate(v, reason: "start")
        }
        // Maus und ⌘ abfragen (ohne Bedienungshilfen-Freigabe): 60× pro Sekunde entscheiden, ob das Overlay
        // an dieser Stelle Klicks annimmt oder durchlässt
        modifierTimer = Timer.scheduledTimer(timeInterval: 1.0 / 60, target: self, selector: #selector(routeMouse),
                                             userInfo: nil, repeats: true)
        routeMouse()
    }

    @objc private func routeMouse() {
        let cmd = NSEvent.modifierFlags.contains(.command)
        if cmd != passThrough {
            passThrough = cmd
            for v in views { v.needsDisplay = true }
            Log.event("overlay", ["aktion": cmd ? "durchklicken-an" : "durchklicken-aus"])
        }
        let mouse = NSEvent.mouseLocation
        for (panel, view) in zip(panels, views) {
            let local = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
            let catches: Bool
            if view.isDragging {
                catches = true                       // laufende Bewegung nie unterbrechen
            } else if cmd {
                catches = false
            } else if !view.isActive {
                catches = true                       // anderer Bildschirm: Klick holt den Rahmen her
            } else {
                catches = view.catchesMouse(at: local)
            }
            if panel.ignoresMouseEvents == catches {
                panel.ignoresMouseEvents = !catches
                if catches && view.bounds.contains(local) { view.updateCursorNow(at: local) }
            }
        }
    }

    // MARK: Rückgängig

    func pushHistory() {
        guard let v = activeView else { return }
        if let last = history.last, last.0 == format, last.1 == v.rect { return }
        history.append((format, v.rect))
        if history.count > 100 { history.removeFirst() }
    }

    /// Letzten Eintrag wieder weg, wenn sich doch nichts geändert hat.
    func dropHistoryIfUnchanged() {
        guard let v = activeView, let last = history.last, last.0 == format, last.1 == v.rect else { return }
        history.removeLast()
    }

    var canUndo: Bool { !history.isEmpty }

    func undo(via: String) {
        guard let v = activeView else { return }
        v.flushGestures()
        guard let (f, rect) = history.popLast() else {
            NSSound.beep()
            return
        }
        let old = v.rect
        if f != format {
            remember(v)
            format = f
            onFormat(f)
        }
        v.show(rect: rect, format: f)
        Log.event("rahmen", ["aktion": "zurück-\(via)", "format": f.rawValue, "von": Log.rect(old), "nach": Log.rect(rect),
                             "nochZurueck": history.count])
    }

    /// Rahmen auf diesen Bildschirm holen.
    func activate(_ view: OverlayView, reason: String = "klick") {
        if let old = activeView, old !== view {
            remember(old)
            old.deactivate()
        }
        activeView = view
        let (rect, remembered) = initialRect(for: view, center: nil)
        view.show(rect: rect, format: format)
        view.window?.makeKeyAndOrderFront(nil)
        view.window?.makeFirstResponder(view)
        Log.event("overlay", [
            "aktion": reason == "start" ? "geöffnet" : "bildschirm-gewechselt",
            "bildschirm": view.screen.displayName, "format": format.rawValue,
            "rahmen": Log.rect(rect), "gemerkt": remembered, "bildschirme": panels.count,
        ])
    }

    func setFormat(_ f: AspectFormat, via: String) {
        guard let view = activeView, f != format else { return }
        view.flushGestures()
        pushHistory()
        remember(view)
        let center = CGPoint(x: view.rect.midX, y: view.rect.midY)
        let old = view.rect
        format = f
        onFormat(f)
        let (rect, remembered) = initialRect(for: view, center: center)
        view.show(rect: rect, format: f)
        Log.event("rahmen", ["aktion": "format-\(via)", "format": f.rawValue, "von": Log.rect(old),
                             "nach": Log.rect(rect), "gemerkt": remembered])
    }

    /// Gemerkter Rahmen für Bildschirm + Format, sonst das volle Format (so groß wie möglich).
    private func initialRect(for view: OverlayView, center: CGPoint?) -> (CGRect, Bool) {
        let a = format.aspect
        if let saved = Settings.shared.frame(display: view.screen.displayID, format: format) {
            // exakt aufs Verhältnis bringen (gespeichert wird gerundet) und in den Bildschirm schieben
            let w = saved.width, h = w / a
            let r = CGRect(x: saved.midX - w / 2, y: saved.midY - h / 2, width: w, height: h)
            return (FrameGeometry.clamped(r, aspect: a, in: view.bounds), true)
        }
        let full = FrameGeometry.fitted(aspect: a, in: view.bounds)
        if let c = center {
            return (FrameGeometry.centered(full, at: c, aspect: a, in: view.bounds), false)
        }
        return (full, false)
    }

    private func remember(_ view: OverlayView) {
        guard view.rect.width > 0 else { return }
        Settings.shared.setFrame(view.rect, display: view.screen.displayID, format: format)
    }

    func confirm(via: String) {
        guard let view = activeView else { return }
        view.flushGestures()
        remember(view)
        Settings.shared.lastDisplayID = view.screen.displayID
        // Den Rahmen über die echte Fensterlage in Bildschirm-Koordinaten umrechnen – nicht annehmen, dass das
        // Overlay-Fenster genau auf dem Bildschirm liegt. So ist aufgenommen, was gezeichnet war.
        let screenFrame = view.screen.frame
        var rect = view.rect
        if let win = view.window {
            let global = win.convertToScreen(view.convert(view.rect, to: nil))
            rect = global.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        }
        let sel = Selection(displayID: view.screen.displayID, screenName: view.screen.displayName,
                            screenFrame: screenFrame, rect: rect,
                            scale: view.screen.backingScaleFactor, format: format)
        Log.event("overlay", ["aktion": "bestätigt", "via": via, "bildschirm": sel.screenName, "format": format.rawValue,
                              "rahmen": Log.rect(view.rect), "rahmenAufBildschirm": Log.rect(rect),
                              "overlayFenster": Log.rect(view.window?.frame ?? .zero), "bildschirmFrame": Log.rect(screenFrame),
                              "sourceRect": Log.rect(sel.sourceRect)])
        close()
        onConfirm(sel)
    }

    func cancel(reason: String) {
        if let view = activeView {
            view.flushGestures()
            remember(view)
        }
        Log.event("overlay", ["aktion": "abgebrochen", "via": reason])
        close()
        onCancel()
    }

    private func close() {
        modifierTimer?.invalidate()
        modifierTimer = nil
        for p in panels {
            p.orderOut(nil)
            p.close()
        }
        panels.removeAll()
        views.removeAll()
        NSCursor.arrow.set()
    }
}

// MARK: - Overlay-Ansicht

@MainActor
final class OverlayView: NSView {
    let screen: NSScreen
    private weak var controller: SelectionController?
    private(set) var rect: CGRect = .zero
    private(set) var format: AspectFormat = .portrait9x16
    private(set) var isActive = false
    private let toolbar = OverlayToolbar()

    private enum Drag {
        case none
        case move(offset: CGVector)
        case resize(FrameHandle)
    }
    private var drag: Drag = .none
    var isDragging: Bool { if case .none = drag { return false }; return true }

    /// Griffzone um den Rahmen (außen und innen), Ecken etwas größer.
    private let edgeZone: CGFloat = 10
    private let cornerZone: CGFloat = 22

    // fürs Log: eine Zeile pro fertiger Bewegung
    private var gestureStart: CGRect?
    private var gestureKind = ""
    private var continuousStart: CGRect?
    private var continuousKind = ""

    init(frame: CGRect, screen: NSScreen, controller: SelectionController) {
        self.screen = screen
        self.controller = controller
        super.init(frame: frame)
        toolbar.isHidden = true
        toolbar.onFormat = { [weak self] f in self?.controller?.setFormat(f, via: "leiste") }
        toolbar.onRecord = { [weak self] in self?.controller?.confirm(via: "knopf") }
        toolbar.onCancel = { [weak self] in self?.controller?.cancel(reason: "knopf") }
        toolbar.onMax = { [weak self] in self?.fillScreen(via: "knopf") }
        toolbar.onUndo = { [weak self] in self?.controller?.undo(via: "knopf") }
        toolbar.onFocusBack = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
        addSubview(toolbar)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht benutzt") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(rect: CGRect, format: AspectFormat) {
        self.format = format
        isActive = true
        toolbar.isHidden = false
        setRect(rect)
    }

    func deactivate() {
        flushGestures()
        isActive = false
        toolbar.isHidden = true
        drag = .none
        needsDisplay = true
    }

    private func setRect(_ r: CGRect) {
        rect = r
        updateToolbar()
        needsDisplay = true
    }

    private func fillScreen(via: String) {
        flushGestures()
        controller?.pushHistory()
        let old = rect
        setRect(FrameGeometry.fitted(aspect: format.aspect, in: bounds))
        logMove("maximal-\(via)", from: old)
    }

    // MARK: Log

    private func logMove(_ kind: String, from old: CGRect, extra: [String: Any] = [:]) {
        guard old != rect else { return }
        var f: [String: Any] = ["aktion": kind, "von": Log.rect(old), "nach": Log.rect(rect)]
        for (k, v) in extra { f[k] = v }
        Log.event("rahmen", f)
    }

    private func beginGesture(_ kind: String) {
        flushContinuous()
        controller?.pushHistory()
        gestureStart = rect
        gestureKind = kind
    }

    private func endGesture() {
        if let start = gestureStart {
            logMove(gestureKind, from: start)
            controller?.dropHistoryIfUnchanged()
        }
        gestureStart = nil
    }

    /// Scrollen, Pfeiltasten, +/-: viele kleine Schritte → eine Log-Zeile, wenn 0,6 s Ruhe ist.
    private func continuous(_ kind: String) {
        if continuousStart != nil && continuousKind != kind { flushContinuous() }
        if continuousStart == nil {
            controller?.pushHistory()
            continuousStart = rect
            continuousKind = kind
        }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(continuousIdle), object: nil)
        perform(#selector(continuousIdle), with: nil, afterDelay: 0.6)
    }

    @objc private func continuousIdle() { flushContinuous() }

    private func flushContinuous() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(continuousIdle), object: nil)
        if let start = continuousStart { logMove(continuousKind, from: start) }
        continuousStart = nil
    }

    func flushGestures() {
        endGesture()
        flushContinuous()
    }

    // MARK: Werkzeugleiste

    private func updateToolbar() {
        let s = Settings.shared
        toolbar.setUndoEnabled(controller?.canUndo ?? false)
        let out = format.outputSize(s.resolution)
        let native = FrameGeometry.nativePixels(rect, scale: screen.backingScaleFactor)
        let sharp = FrameGeometry.isSharp(native: native, output: out)
        var text = "\(out) · \(s.fps) fps"
        text += sharp ? "  ✓ scharf" : "  ⚠︎ hochgerechnet – größer ziehen"
        if NSScreen.screens.count > 1 { text += "  · \(screen.displayName)" }
        toolbar.update(format: format, info: text, sharp: sharp)

        let size = toolbar.fittingSize
        var x = rect.midX - size.width / 2
        x = min(max(x, bounds.minX + 12), bounds.maxX - size.width - 12)
        var y = rect.minY - size.height - 14
        if y < bounds.minY + 12 { y = rect.maxY + 14 }
        if y + size.height > bounds.maxY - 12 { y = rect.minY + 24 }   // kein Platz außen: unten im Rahmen
        toolbar.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    // MARK: Zeichnen

    override func draw(_ dirtyRect: NSRect) {
        let through = controller?.passThrough ?? false
        let dim = NSColor.black.withAlphaComponent(through ? 0.25 : (isActive ? 0.5 : 0.62))
        guard isActive else {
            dim.setFill()
            bounds.fill()
            drawHint()
            return
        }
        // Innen fast unsichtbar füllen: so gehören Klicks in den Rahmen dem Rahmen (Alpha 0 = Klick geht durch)
        NSColor.black.withAlphaComponent(0.01).setFill()
        rect.fill()

        dim.setFill()
        let outside = NSBezierPath(rect: bounds)
        outside.append(NSBezierPath(rect: rect))
        outside.windingRule = .evenOdd
        outside.fill()

        if Settings.shared.showsGrid {
            for (a, b) in FrameGeometry.thirdsLines(rect) {
                let shadow = NSBezierPath()
                shadow.move(to: a); shadow.line(to: b)
                shadow.lineWidth = 3
                NSColor.black.withAlphaComponent(0.35).setStroke()
                shadow.stroke()
                let line = NSBezierPath()
                line.move(to: a); line.line(to: b)
                line.lineWidth = 1
                NSColor.white.withAlphaComponent(0.85).setStroke()
                line.stroke()
            }
        }

        let border = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        (through ? Theme.warning : Theme.accent).setStroke()
        if through { border.setLineDash([8, 5], count: 2, phase: 0) }
        border.stroke()

        if !through {
            for (h, r) in handleRects() {
                let p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
                NSColor.white.setFill()
                p.fill()
                p.lineWidth = h.isCorner ? 2 : 1.5
                Theme.accent.setStroke()
                p.stroke()
            }
        }

        drawBadge(through ? "\(format.rawValue) · ⌘ Klicks gehen durch" : format.rawValue,
                  color: through ? Theme.warning : Theme.accent)
    }

    /// Schild oben links im Rahmen, z. B. „9:16“.
    private func drawBadge(_ title: String, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: Theme.background,
        ]
        let text = NSAttributedString(string: title, attributes: attrs)
        let size = text.size()
        let box = CGRect(x: rect.minX + 10, y: rect.maxY - size.height - 16, width: size.width + 14, height: size.height + 6)
        guard box.maxY < bounds.maxY - 2 else { return }
        color.setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        text.draw(at: CGPoint(x: box.minX + 7, y: box.minY + 3))
    }

    private func drawHint() {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.85),
        ]
        let text = NSAttributedString(string: "Klick, um auf diesem Bildschirm aufzunehmen", attributes: attrs)
        let s = text.size()
        text.draw(at: CGPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2))
    }

    private func handleRects() -> [(FrameHandle, CGRect)] {
        let s: CGFloat = 12
        let points: [(FrameHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.maxY)), (.top, CGPoint(x: rect.midX, y: rect.maxY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.maxY)), (.right, CGPoint(x: rect.maxX, y: rect.midY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.minY)), (.bottom, CGPoint(x: rect.midX, y: rect.minY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.minY)), (.left, CGPoint(x: rect.minX, y: rect.midY)),
        ]
        return points.map { ($0.0, CGRect(x: $0.1.x - s / 2, y: $0.1.y - s / 2, width: s, height: s)) }
    }

    private func handle(at p: CGPoint) -> FrameHandle? {
        // Ecken: Quadrat von cornerZone um die Ecke (innen und außen)
        let corners: [(FrameHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.maxY)), (.topRight, CGPoint(x: rect.maxX, y: rect.maxY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.minY)), (.bottomRight, CGPoint(x: rect.maxX, y: rect.minY)),
        ]
        for (h, c) in corners where abs(p.x - c.x) <= cornerZone && abs(p.y - c.y) <= cornerZone { return h }
        // Kanten: Streifen von edgeZone beidseits der Linie
        let inY = p.y > rect.minY - edgeZone && p.y < rect.maxY + edgeZone
        let inX = p.x > rect.minX - edgeZone && p.x < rect.maxX + edgeZone
        if inY && abs(p.x - rect.minX) <= edgeZone { return .left }
        if inY && abs(p.x - rect.maxX) <= edgeZone { return .right }
        if inX && abs(p.y - rect.maxY) <= edgeZone { return .top }
        if inX && abs(p.y - rect.minY) <= edgeZone { return .bottom }
        return nil
    }

    /// Nimmt das Overlay hier Klicks an? Nur im Rahmen, in der Griffzone und auf der Werkzeugleiste.
    func catchesMouse(at p: CGPoint) -> Bool {
        if !toolbar.isHidden && toolbar.frame.insetBy(dx: -4, dy: -4).contains(p) { return true }
        return rect.insetBy(dx: -cornerZone, dy: -cornerZone).contains(p) && (rect.contains(p) || handle(at: p) != nil)
    }

    func updateCursorNow(at p: CGPoint) { updateCursor(at: p) }

    private func handleName(_ h: FrameHandle) -> String {
        switch h {
        case .topLeft: return "oben-links"
        case .top: return "oben"
        case .topRight: return "oben-rechts"
        case .right: return "rechts"
        case .bottomRight: return "unten-rechts"
        case .bottom: return "unten"
        case .bottomLeft: return "unten-links"
        case .left: return "links"
        }
    }

    // MARK: Maus

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard isActive else {
            controller?.activate(self)
            return
        }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 && rect.contains(p) {
            controller?.confirm(via: "doppelklick")
            return
        }
        if let h = handle(at: p) {
            drag = .resize(h)
            beginGesture("griff-\(handleName(h))")
        } else if rect.contains(p) {
            drag = .move(offset: CGVector(dx: p.x - rect.minX, dy: p.y - rect.minY))
            beginGesture("verschieben")
            NSCursor.closedHand.set()
        }
        // daneben: nichts (dort gehen Klicks normalerweise ohnehin an die Fenster darunter)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isActive else { return }
        let p = convert(event.locationInWindow, from: nil)
        let a = format.aspect
        switch drag {
        case .resize(let h):
            setRect(FrameGeometry.resized(rect, handle: h, to: p, aspect: a, in: bounds))
        case .move(let off):
            let target = CGRect(x: p.x - off.dx, y: p.y - off.dy, width: rect.width, height: rect.height)
            setRect(FrameGeometry.clamped(target, aspect: a, in: bounds))
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        endGesture()
        drag = .none
        updateCursor(at: p)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isActive else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        guard dy != 0 else { return }
        continuous("scrollen")
        setRect(FrameGeometry.scaled(rect, by: 1 + dy * 0.004, aspect: format.aspect, in: bounds))
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(at p: CGPoint) {
        guard isActive else { NSCursor.pointingHand.set(); return }
        if !toolbar.isHidden && toolbar.frame.contains(p) { NSCursor.arrow.set(); return }
        if let h = handle(at: p) {
            switch h {
            case .left, .right: NSCursor.resizeLeftRight.set()
            case .top, .bottom: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
        } else if rect.contains(p) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    // MARK: Tastatur

    override func keyDown(with event: NSEvent) {
        guard isActive else { super.keyDown(with: event); return }
        let a = format.aspect
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        if event.keyCode == 6 && event.modifierFlags.contains(.command) {     // ⌘Z
            Log.event("taste", ["taste": "cmd-z"])
            controller?.undo(via: "taste")
            return
        }
        switch event.keyCode {
        case 53: Log.event("taste", ["taste": "esc"]); controller?.cancel(reason: "esc"); return
        case 36, 76: Log.event("taste", ["taste": "enter"]); controller?.confirm(via: "enter"); return
        case 48: Log.event("taste", ["taste": "tab"]); controller?.setFormat(format.next, via: "tab"); return
        case 123:
            continuous("pfeiltasten"); setRect(FrameGeometry.moved(rect, dx: -step, dy: 0, aspect: a, in: bounds)); return
        case 124:
            continuous("pfeiltasten"); setRect(FrameGeometry.moved(rect, dx: step, dy: 0, aspect: a, in: bounds)); return
        case 125:
            continuous("pfeiltasten"); setRect(FrameGeometry.moved(rect, dx: 0, dy: -step, aspect: a, in: bounds)); return
        case 126:
            continuous("pfeiltasten"); setRect(FrameGeometry.moved(rect, dx: 0, dy: step, aspect: a, in: bounds)); return
        default: break
        }
        let all = AspectFormat.allCases
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch key {
        case "1", "2", "3", "4":
            Log.event("taste", ["taste": key])
            if let i = Int(key), i - 1 < all.count { controller?.setFormat(all[i - 1], via: "taste") }
        case "f", "m":
            Log.event("taste", ["taste": key])
            fillScreen(via: "taste")
        case "g":
            Settings.shared.showsGrid.toggle()
            Log.event("taste", ["taste": "g", "raster": Settings.shared.showsGrid])
            needsDisplay = true
        case "+", "=":
            continuous("plus-minus")
            setRect(FrameGeometry.scaled(rect, by: 1.05, aspect: a, in: bounds))
        case "-":
            continuous("plus-minus")
            setRect(FrameGeometry.scaled(rect, by: 1 / 1.05, aspect: a, in: bounds))
        default:
            super.keyDown(with: event)
        }
    }
}

// MARK: - Werkzeugleiste

@MainActor
final class OverlayToolbar: NSView {
    var onFormat: ((AspectFormat) -> Void)?
    var onRecord: (() -> Void)?
    var onCancel: (() -> Void)?
    var onMax: (() -> Void)?
    var onUndo: (() -> Void)?
    var onFocusBack: (() -> Void)?
    private let undoButton = NSButton(title: "↶ Zurück", target: nil, action: nil)

    private let segments = NSSegmentedControl(labels: AspectFormat.allCases.map(\.label),
                                              trackingMode: .selectOne, target: nil, action: nil)
    private let info = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString:
        "⌘Z zurück · ⌘ halten = durchklicken · Enter = Aufnehmen · Esc = Abbrechen")

    init() {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.withAlphaComponent(0.94).cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = Theme.outline.cgColor

        segments.target = self
        segments.action = #selector(formatChanged)
        segments.segmentStyle = .rounded

        info.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        info.textColor = Theme.textDim

        hint.font = .systemFont(ofSize: 11)
        hint.textColor = Theme.textDim

        let maxButton = NSButton(title: "Maximal", target: self, action: #selector(maxClicked))
        let cancelButton = NSButton(title: "Abbrechen", target: self, action: #selector(cancelClicked))
        let recordButton = NSButton(title: "●  Aufnehmen", target: self, action: #selector(recordClicked))
        recordButton.bezelColor = Theme.critical
        recordButton.font = .systemFont(ofSize: 13, weight: .semibold)
        undoButton.target = self
        undoButton.action = #selector(undoClicked)
        undoButton.toolTip = "Letzten Schritt rückgängig (⌘Z)"
        for b in [undoButton, maxButton, cancelButton, recordButton] {
            b.bezelStyle = .rounded
            b.refusesFirstResponder = true
        }
        segments.refusesFirstResponder = true

        let row = NSStackView(views: [segments, info, undoButton, maxButton, cancelButton, recordButton])
        row.orientation = .horizontal
        row.spacing = 12
        row.alignment = .centerY
        let column = NSStackView(views: [row, hint])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 6
        column.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht benutzt") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(format: AspectFormat, info text: String, sharp: Bool) {
        if let i = AspectFormat.allCases.firstIndex(of: format) { segments.selectedSegment = i }
        info.stringValue = text
        info.textColor = sharp ? Theme.textDim : Theme.warning
    }

    @objc private func formatChanged() {
        let i = segments.selectedSegment
        if i >= 0 && i < AspectFormat.allCases.count { onFormat?(AspectFormat.allCases[i]) }
        onFocusBack?()
    }

    @objc private func maxClicked() { onMax?(); onFocusBack?() }
    @objc private func undoClicked() { onUndo?(); onFocusBack?() }

    func setUndoEnabled(_ on: Bool) { undoButton.isEnabled = on }
    @objc private func cancelClicked() { onCancel?() }
    @objc private func recordClicked() { onRecord?() }
}
