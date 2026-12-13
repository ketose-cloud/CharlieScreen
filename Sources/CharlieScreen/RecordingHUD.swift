import AppKit

/// Während der Aufnahme: roter Rahmen um den Ausschnitt (außen, nicht im Video) und ein Stopp-Knopf mit Zeit.
/// Beide Fenster gehören zu CharlieScreen und werden deshalb nie mit aufgenommen.
@MainActor
final class RecordingHUD {
    private let border: NSPanel
    private let pill: NSPanel
    private let pillView: PillView

    init(globalRect: CGRect, screenFrame: CGRect, onStop: @escaping () -> Void) {
        let borderPanel = RecordingHUD.makePanel(frame: globalRect.insetBy(dx: -4, dy: -4))
        borderPanel.ignoresMouseEvents = true
        borderPanel.contentView = BorderView(frame: CGRect(origin: .zero, size: borderPanel.frame.size))

        let size = CGSize(width: 168, height: 36)
        let stopView = PillView(frame: CGRect(origin: .zero, size: size))
        stopView.onStop = onStop
        let pillPanel = RecordingHUD.makePanel(frame: RecordingHUD.pillFrame(size: size, around: globalRect, in: screenFrame))
        pillPanel.contentView = stopView

        border = borderPanel
        pill = pillPanel
        pillView = stopView
    }

    private static func makePanel(frame: CGRect) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.setFrame(frame, display: false)
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.sharingType = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }

    /// Unter dem Ausschnitt, sonst darüber, sonst daneben, sonst unten links im Ausschnitt.
    private static func pillFrame(size: CGSize, around r: CGRect, in screen: CGRect) -> CGRect {
        let x = min(max(r.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        if r.minY - size.height - 12 >= screen.minY + 4 {
            return CGRect(x: x, y: r.minY - size.height - 12, width: size.width, height: size.height)
        }
        if r.maxY + size.height + 12 <= screen.maxY - 28 {
            return CGRect(x: x, y: r.maxY + 12, width: size.width, height: size.height)
        }
        if r.maxX + size.width + 16 <= screen.maxX {
            return CGRect(x: r.maxX + 16, y: r.minY + 16, width: size.width, height: size.height)
        }
        if r.minX - size.width - 16 >= screen.minX {
            return CGRect(x: r.minX - size.width - 16, y: r.minY + 16, width: size.width, height: size.height)
        }
        return CGRect(x: r.minX + 16, y: r.minY + 16, width: size.width, height: size.height)
    }

    func show() {
        border.orderFrontRegardless()
        pill.orderFrontRegardless()
    }

    func update(elapsed: TimeInterval) {
        pillView.elapsed = elapsed
    }

    func close() {
        border.orderOut(nil)
        pill.orderOut(nil)
        border.close()
        pill.close()
    }
}

@MainActor
private final class BorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        p.lineWidth = 3
        Theme.critical.withAlphaComponent(0.9).setStroke()
        p.stroke()
    }
}

@MainActor
private final class PillView: NSView {
    var onStop: (() -> Void)?
    var elapsed: TimeInterval = 0 { didSet { needsDisplay = true } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onStop?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        Theme.background.withAlphaComponent(0.94).setFill()
        bg.fill()
        Theme.outline.setStroke()
        bg.lineWidth = 1
        bg.stroke()

        // blinkender Punkt
        let on = Int(elapsed * 2) % 2 == 0
        Theme.critical.withAlphaComponent(on ? 1 : 0.35).setFill()
        NSBezierPath(ovalIn: CGRect(x: 14, y: bounds.midY - 5, width: 10, height: 10)).fill()

        let total = Int(elapsed)
        let time = String(format: "%d:%02d", total / 60, total % 60)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: Theme.text,
        ]
        let t = NSAttributedString(string: time, attributes: attrs)
        t.draw(at: CGPoint(x: 32, y: bounds.midY - t.size().height / 2))

        // Stopp-Symbol + Text
        let stopAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: Theme.text,
        ]
        let s = NSAttributedString(string: "Stopp", attributes: stopAttrs)
        let sw = s.size().width
        let sx = bounds.maxX - 16 - sw
        s.draw(at: CGPoint(x: sx, y: bounds.midY - s.size().height / 2))
        Theme.critical.setFill()
        NSBezierPath(roundedRect: CGRect(x: sx - 18, y: bounds.midY - 5, width: 10, height: 10), xRadius: 2, yRadius: 2).fill()
    }
}
