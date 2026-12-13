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
}

/// Zeigt auf jedem Bildschirm ein abgedunkeltes Overlay. Auf einem davon liegt der Rahmen mit Drittel-Raster.
/// Klick auf einen anderen Bildschirm holt den Rahmen dorthin.
@MainActor
final class SelectionController {
    private var panels: [OverlayPanel] = []
    private var views: [OverlayView] = []
    private weak var activeView: OverlayView?
    private(set) var format: AspectFormat
    private let onConfirm: (Selection) -> Void
    private let onCancel: () -> Void

    init(format: AspectFormat, onConfirm: @escaping (Selection) -> Void, onCancel: @escaping () -> Void) {
        self.format = format
        self.onConfirm = onConfirm
        self.onCancel = onCancel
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
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.sharingType = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, controller: self)
            panel.contentView = view
            panel.orderFrontRegardless()
            panels.append(panel)
            views.append(view)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let v = views.first(where: { $0.screen == start }) ?? views.first {
            activate(v)
        }
    }

    /// Rahmen auf diesen Bildschirm holen.
    func activate(_ view: OverlayView) {
        if let old = activeView, old !== view {
            remember(old)
            old.deactivate()
        }
        activeView = view
        view.show(rect: initialRect(for: view, center: nil), format: format)
        view.window?.makeKeyAndOrderFront(nil)
        view.window?.makeFirstResponder(view)
    }

    func setFormat(_ f: AspectFormat) {
        guard let view = activeView, f != format else { return }
        remember(view)
        let center = CGPoint(x: view.rect.midX, y: view.rect.midY)
        format = f
        Settings.shared.format = f
        view.show(rect: initialRect(for: view, center: center), format: f)
    }

    /// Gemerkter Rahmen für Bildschirm + Format, sonst das volle Format (so groß wie möglich).
    private func initialRect(for view: OverlayView, center: CGPoint?) -> CGRect {
        let a = format.aspect
        if let saved = Settings.shared.frame(display: view.screen.displayID, format: format) {
            // exakt aufs Verhältnis bringen (gespeichert wird gerundet) und in den Bildschirm schieben
            let w = saved.width, h = w / a
            let r = CGRect(x: saved.midX - w / 2, y: saved.midY - h / 2, width: w, height: h)
            return FrameGeometry.clamped(r, aspect: a, in: view.bounds)
        }
        let full = FrameGeometry.fitted(aspect: a, in: view.bounds)
        if let c = center {
            return FrameGeometry.centered(full, at: c, aspect: a, in: view.bounds)
        }
        return full
    }

    private func remember(_ view: OverlayView) {
        guard view.rect.width > 0 else { return }
        Settings.shared.setFrame(view.rect, display: view.screen.displayID, format: format)
    }

    func confirm() {
        guard let view = activeView else { return }
        remember(view)
        Settings.shared.format = format
        Settings.shared.lastDisplayID = view.screen.displayID
        let sel = Selection(displayID: view.screen.displayID, screenName: view.screen.displayName,
                            screenFrame: view.screen.frame, rect: view.rect,
                            scale: view.screen.backingScaleFactor, format: format)
        close()
        onConfirm(sel)
    }

    func cancel() {
        if let view = activeView { remember(view) }
        close()
        onCancel()
    }

    private func close() {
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
        case draw(anchor: CGPoint, moved: Bool)
    }
    private var drag: Drag = .none

    init(frame: CGRect, screen: NSScreen, controller: SelectionController) {
        self.screen = screen
        self.controller = controller
        super.init(frame: frame)
        toolbar.isHidden = true
        toolbar.onFormat = { [weak self] f in self?.controller?.setFormat(f) }
        toolbar.onRecord = { [weak self] in self?.controller?.confirm() }
        toolbar.onCancel = { [weak self] in self?.controller?.cancel() }
        toolbar.onMax = { [weak self] in self?.fillScreen() }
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

    private func fillScreen() {
        setRect(FrameGeometry.fitted(aspect: format.aspect, in: bounds))
    }

    // MARK: Werkzeugleiste

    private func updateToolbar() {
        let s = Settings.shared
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
        let dim = NSColor.black.withAlphaComponent(isActive ? 0.5 : 0.62)
        dim.setFill()
        guard isActive else {
            bounds.fill()
            drawHint()
            return
        }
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
        Theme.accent.setStroke()
        border.stroke()

        for (h, r) in handleRects() {
            let p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            NSColor.white.setFill()
            p.fill()
            p.lineWidth = h.isCorner ? 2 : 1.5
            Theme.accent.setStroke()
            p.stroke()
        }

        drawBadge()
    }

    /// Format-Schild oben links im Rahmen, z. B. „9:16“.
    private func drawBadge() {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: Theme.background,
        ]
        let text = NSAttributedString(string: format.rawValue, attributes: attrs)
        let size = text.size()
        let box = CGRect(x: rect.minX + 10, y: rect.maxY - size.height - 16, width: size.width + 14, height: size.height + 6)
        guard box.maxY < bounds.maxY - 2 else { return }
        Theme.accent.setFill()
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
        let rects = handleRects()
        for (h, r) in rects where h.isCorner && r.insetBy(dx: -8, dy: -8).contains(p) { return h }
        for (h, r) in rects where !h.isCorner && r.insetBy(dx: -8, dy: -8).contains(p) { return h }
        let tol: CGFloat = 6
        let inY = p.y > rect.minY && p.y < rect.maxY
        let inX = p.x > rect.minX && p.x < rect.maxX
        if inY && abs(p.x - rect.minX) < tol { return .left }
        if inY && abs(p.x - rect.maxX) < tol { return .right }
        if inX && abs(p.y - rect.maxY) < tol { return .top }
        if inX && abs(p.y - rect.minY) < tol { return .bottom }
        return nil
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
            controller?.confirm()
            return
        }
        if let h = handle(at: p) {
            drag = .resize(h)
        } else if rect.contains(p) {
            drag = .move(offset: CGVector(dx: p.x - rect.minX, dy: p.y - rect.minY))
            NSCursor.closedHand.set()
        } else {
            drag = .draw(anchor: p, moved: false)
        }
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
        case .draw(let anchor, let moved):
            if moved || abs(p.x - anchor.x) + abs(p.y - anchor.y) > 5 {
                setRect(FrameGeometry.spanned(from: anchor, to: p, aspect: a, in: bounds))
                drag = .draw(anchor: anchor, moved: true)
            }
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if case .draw(let anchor, let moved) = drag, !moved {
            // einfacher Klick neben den Rahmen: Rahmen dorthin
            setRect(FrameGeometry.centered(rect, at: anchor, aspect: format.aspect, in: bounds))
        }
        drag = .none
        updateCursor(at: p)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isActive else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        guard dy != 0 else { return }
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
            NSCursor.crosshair.set()
        }
    }

    // MARK: Tastatur

    override func keyDown(with event: NSEvent) {
        guard isActive else { super.keyDown(with: event); return }
        let a = format.aspect
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: controller?.cancel(); return                                    // Esc
        case 36, 76: controller?.confirm(); return                               // Enter
        case 48: controller?.setFormat(format.next); return                      // Tab
        case 123: setRect(FrameGeometry.moved(rect, dx: -step, dy: 0, aspect: a, in: bounds)); return
        case 124: setRect(FrameGeometry.moved(rect, dx: step, dy: 0, aspect: a, in: bounds)); return
        case 125: setRect(FrameGeometry.moved(rect, dx: 0, dy: -step, aspect: a, in: bounds)); return
        case 126: setRect(FrameGeometry.moved(rect, dx: 0, dy: step, aspect: a, in: bounds)); return
        default: break
        }
        let all = AspectFormat.allCases
        switch event.charactersIgnoringModifiers?.lowercased() ?? "" {
        case "1", "2", "3", "4":
            let i = Int(event.charactersIgnoringModifiers!)! - 1
            if i < all.count { controller?.setFormat(all[i]) }
        case "f", "m":
            fillScreen()
        case "g":
            Settings.shared.showsGrid.toggle()
            needsDisplay = true
        case "+", "=":
            setRect(FrameGeometry.scaled(rect, by: 1.05, aspect: a, in: bounds))
        case "-":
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
    var onFocusBack: (() -> Void)?

    private let segments = NSSegmentedControl(labels: AspectFormat.allCases.map(\.label),
                                              trackingMode: .selectOne, target: nil, action: nil)
    private let info = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString:
        "Ziehen = verschieben · Ecken/Kanten oder Scrollen = Größe · 1–4/Tab = Format · F = maximal · G = Raster · Enter = Aufnehmen · Esc = Abbrechen")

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
        for b in [maxButton, cancelButton, recordButton] {
            b.bezelStyle = .rounded
            b.refusesFirstResponder = true
        }
        segments.refusesFirstResponder = true

        let row = NSStackView(views: [segments, info, maxButton, cancelButton, recordButton])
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
    @objc private func cancelClicked() { onCancel?() }
    @objc private func recordClicked() { onRecord?() }
}
