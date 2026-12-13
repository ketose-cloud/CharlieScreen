import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Griffe am Aufnahme-Rahmen.
public enum FrameHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    public var isCorner: Bool {
        switch self {
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return true
        default: return false
        }
    }
}

/// Geometrie des Aufnahme-Rahmens. Koordinaten wie in AppKit: Ursprung unten links, y zeigt nach oben.
/// `bounds` ist der Bildschirm (in Punkten, lokal zum Overlay-Fenster).
/// Jede Funktion liefert einen Rahmen, der exakt das Seitenverhältnis `aspect` (Breite / Höhe) hat
/// und vollständig im Bildschirm liegt.
public enum FrameGeometry {
    /// Kürzeste erlaubte Seite in Punkten (kleiner ergibt keine sinnvolle Aufnahme).
    public static let minShortSide: CGFloat = 120

    public static func minSize(aspect: CGFloat) -> CGSize {
        aspect >= 1
            ? CGSize(width: minShortSide * aspect, height: minShortSide)
            : CGSize(width: minShortSide, height: minShortSide / aspect)
    }

    /// Größter Rahmen im Verhältnis, mittig im Bildschirm. `fill` < 1 lässt Rand.
    public static func fitted(aspect: CGFloat, in bounds: CGRect, fill: CGFloat = 1) -> CGRect {
        var w = bounds.width * fill
        var h = w / aspect
        if h > bounds.height * fill {
            h = bounds.height * fill
            w = h * aspect
        }
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }

    /// Schiebt den Rahmen in den Bildschirm. Ist er größer als der Bildschirm, wird er im Verhältnis verkleinert.
    public static func clamped(_ rect: CGRect, aspect: CGFloat, in bounds: CGRect) -> CGRect {
        var r = rect.standardized
        if r.width > bounds.width + 0.001 || r.height > bounds.height + 0.001 {
            let f = fitted(aspect: aspect, in: bounds)
            r = CGRect(x: r.midX - f.width / 2, y: r.midY - f.height / 2, width: f.width, height: f.height)
        }
        r.origin.x = min(max(r.origin.x, bounds.minX), bounds.maxX - r.width)
        r.origin.y = min(max(r.origin.y, bounds.minY), bounds.maxY - r.height)
        return r
    }

    /// Rahmen, der von `anchor` (fester Punkt) bis zum Mauszeiger `point` aufgezogen wird.
    /// Die größere Bewegung bestimmt die Größe, das Verhältnis bleibt gesperrt.
    public static func spanned(from anchor: CGPoint, to point: CGPoint, aspect: CGFloat, in bounds: CGRect) -> CGRect {
        let dirX: CGFloat = point.x >= anchor.x ? 1 : -1
        let dirY: CGFloat = point.y >= anchor.y ? 1 : -1
        var w = max(abs(point.x - anchor.x), abs(point.y - anchor.y) * aspect)
        let availW = dirX > 0 ? bounds.maxX - anchor.x : anchor.x - bounds.minX
        let availH = dirY > 0 ? bounds.maxY - anchor.y : anchor.y - bounds.minY
        w = min(w, availW, availH * aspect)
        w = max(w, minSize(aspect: aspect).width)
        let h = w / aspect
        let x = dirX > 0 ? anchor.x : anchor.x - w
        let y = dirY > 0 ? anchor.y : anchor.y - h
        return clamped(CGRect(x: x, y: y, width: w, height: h), aspect: aspect, in: bounds)
    }

    /// Größe ändern über einen Griff. Ecken: die gegenüberliegende Ecke bleibt stehen.
    /// Kanten: die gegenüberliegende Kante bleibt stehen, die Mitte der anderen Achse bleibt.
    public static func resized(_ rect: CGRect, handle: FrameHandle, to p: CGPoint,
                               aspect: CGFloat, in bounds: CGRect) -> CGRect {
        let minS = minSize(aspect: aspect)
        switch handle {
        case .topLeft:
            return spanned(from: CGPoint(x: rect.maxX, y: rect.minY), to: p, aspect: aspect, in: bounds)
        case .topRight:
            return spanned(from: CGPoint(x: rect.minX, y: rect.minY), to: p, aspect: aspect, in: bounds)
        case .bottomLeft:
            return spanned(from: CGPoint(x: rect.maxX, y: rect.maxY), to: p, aspect: aspect, in: bounds)
        case .bottomRight:
            return spanned(from: CGPoint(x: rect.minX, y: rect.maxY), to: p, aspect: aspect, in: bounds)
        case .left, .right:
            let right = handle == .right
            let anchorX = right ? rect.minX : rect.maxX
            let availW = right ? bounds.maxX - anchorX : anchorX - bounds.minX
            var w = right ? p.x - anchorX : anchorX - p.x
            w = min(max(w, minS.width), availW, bounds.height * aspect)
            let h = w / aspect
            let r = CGRect(x: right ? anchorX : anchorX - w, y: rect.midY - h / 2, width: w, height: h)
            return clamped(r, aspect: aspect, in: bounds)
        case .top, .bottom:
            let top = handle == .top
            let anchorY = top ? rect.minY : rect.maxY
            let availH = top ? bounds.maxY - anchorY : anchorY - bounds.minY
            var h = top ? p.y - anchorY : anchorY - p.y
            h = min(max(h, minS.height), availH, bounds.width / aspect)
            let w = h * aspect
            let r = CGRect(x: rect.midX - w / 2, y: top ? anchorY : anchorY - h, width: w, height: h)
            return clamped(r, aspect: aspect, in: bounds)
        }
    }

    /// Verschieben (Maus oder Pfeiltasten), bleibt im Bildschirm.
    public static func moved(_ rect: CGRect, dx: CGFloat, dy: CGFloat, aspect: CGFloat, in bounds: CGRect) -> CGRect {
        clamped(rect.offsetBy(dx: dx, dy: dy), aspect: aspect, in: bounds)
    }

    /// Mitte des Rahmens auf einen Punkt setzen (Klick neben den Rahmen).
    public static func centered(_ rect: CGRect, at p: CGPoint, aspect: CGFloat, in bounds: CGRect) -> CGRect {
        moved(rect, dx: p.x - rect.midX, dy: p.y - rect.midY, aspect: aspect, in: bounds)
    }

    /// Um die Mitte vergrößern/verkleinern (Scrollrad, Plus/Minus).
    public static func scaled(_ rect: CGRect, by factor: CGFloat, aspect: CGFloat, in bounds: CGRect) -> CGRect {
        let maxW = fitted(aspect: aspect, in: bounds).width
        let w = min(max(rect.width * factor, minSize(aspect: aspect).width), maxW)
        let h = w / aspect
        return clamped(CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h), aspect: aspect, in: bounds)
    }

    /// Drittel-Raster: zwei senkrechte und zwei waagerechte Linien (Start, Ende).
    public static func thirdsLines(_ rect: CGRect) -> [(CGPoint, CGPoint)] {
        var lines: [(CGPoint, CGPoint)] = []
        for i in 1...2 {
            let x = rect.minX + rect.width * CGFloat(i) / 3
            lines.append((CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: rect.maxY)))
            let y = rect.minY + rect.height * CGFloat(i) / 3
            lines.append((CGPoint(x: rect.minX, y: y), CGPoint(x: rect.maxX, y: y)))
        }
        return lines
    }

    /// Rahmen (Overlay-Koordinaten, Ursprung unten links) → `sourceRect` für ScreenCaptureKit
    /// (Punkte relativ zum Bildschirm, Ursprung oben links).
    public static func sourceRect(for rect: CGRect, screenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Echte Bildschirm-Pixel im Rahmen (Retina: Punkte × 2).
    public static func nativePixels(_ rect: CGRect, scale: CGFloat) -> PixelSize {
        PixelSize(width: Int((rect.width * scale).rounded()), height: Int((rect.height * scale).rounded()))
    }

    /// Ob die Ausgabe ohne Hochrechnen scharf ist (Bildschirm-Pixel ≥ Ausgabe-Pixel, 2 % Toleranz).
    public static func isSharp(native: PixelSize, output: PixelSize) -> Bool {
        Double(native.height) >= Double(output.height) * 0.98 && Double(native.width) >= Double(output.width) * 0.98
    }

    // MARK: - Speichern als Text (UserDefaults)

    public static func encode(_ r: CGRect) -> String {
        String(format: "%.1f,%.1f,%.1f,%.1f", Double(r.minX), Double(r.minY), Double(r.width), Double(r.height))
    }

    public static func decode(_ s: String) -> CGRect? {
        let v = s.split(separator: ",").compactMap { Double($0) }
        guard v.count == 4, v[2] > 0, v[3] > 0 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }
}
