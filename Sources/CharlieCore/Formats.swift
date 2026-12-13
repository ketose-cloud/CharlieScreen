import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Die Seitenverhältnisse, in denen aufgenommen wird.
/// Größen wie in Reelation: 5:4 = 1350×1080, 4:5 = 1080×1350 (kurze Seite 1080).
public enum AspectFormat: String, CaseIterable, Codable, Sendable {
    case landscape5x4 = "5:4"
    case landscape16x9 = "16:9"
    case portrait9x16 = "9:16"
    case portrait4x5 = "4:5"

    /// Breite und Höhe des Verhältnisses (ganzzahlig).
    public var ratio: (w: Int, h: Int) {
        switch self {
        case .landscape5x4: return (5, 4)
        case .landscape16x9: return (16, 9)
        case .portrait9x16: return (9, 16)
        case .portrait4x5: return (4, 5)
        }
    }

    /// Breite / Höhe.
    public var aspect: CGFloat { CGFloat(ratio.w) / CGFloat(ratio.h) }

    public var isPortrait: Bool { ratio.h > ratio.w }

    /// Anzeige-Name, z. B. „9:16 hoch“.
    public var label: String { rawValue + (isPortrait ? " hoch" : " quer") }

    /// Für Dateinamen: „9x16“.
    public var fileTag: String { "\(ratio.w)x\(ratio.h)" }

    /// Ausgabegröße in Pixeln für eine Qualitätsstufe (kurze Seite = 1080/1440/2160). Immer gerade Werte.
    public func outputSize(_ resolution: OutputResolution) -> PixelSize {
        let short = resolution.shortSide
        let long = Int((Double(short) * Double(max(ratio.w, ratio.h)) / Double(min(ratio.w, ratio.h))).rounded())
        let evenLong = long - (long % 2)
        return isPortrait ? PixelSize(width: short, height: evenLong) : PixelSize(width: evenLong, height: short)
    }

    /// Nächstes Format (Tab-Taste im Overlay).
    public var next: AspectFormat {
        let all = AspectFormat.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

public struct PixelSize: Equatable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
    public var description: String { "\(width) × \(height)" }
}

/// Auflösung der fertigen Datei (kurze Seite).
public enum OutputResolution: String, CaseIterable, Codable, Sendable {
    case p1080 = "1080"
    case p1440 = "1440"
    case p2160 = "2160"

    public var shortSide: Int {
        switch self {
        case .p1080: return 1080
        case .p1440: return 1440
        case .p2160: return 2160
        }
    }

    public var label: String {
        switch self {
        case .p1080: return "1080p (Full HD)"
        case .p1440: return "1440p"
        case .p2160: return "2160p (4K)"
        }
    }
}

/// Kodier-Einstellungen. HEVC (H.265) 8 Bit, Rec. 709 – spielt auf jedem iPhone nativ.
public enum EncoderPlan {
    /// Bits pro Pixel und Bild. 0,2 ist für Bildschirminhalte (Schrift, feine Kanten) sehr hoch:
    /// 1080×1920 bei 60 fps ≈ 25 Mbit/s, 4K bei 60 fps ≈ 100 Mbit/s.
    public static let bitsPerPixel = 0.2

    public static func videoBitrate(size: PixelSize, fps: Int) -> Int {
        let raw = Double(size.width * size.height * fps) * bitsPerPixel
        return Int(min(max(raw, 8_000_000), 120_000_000))
    }

    public static let audioBitrate = 256_000
    public static let audioSampleRate = 48_000
}
