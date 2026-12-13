import AppKit

/// Farben aus WaterLevel (WaterLookAndFeel.h) – damit alle eigenen Apps gleich aussehen.
enum Theme {
    static func hex(_ v: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: alpha)
    }

    static let background = hex(0x121214)
    static let panel = hex(0x1a1a1e)
    static let outline = hex(0x34343c)
    static let text = hex(0xececf1)
    static let textDim = hex(0x8e8e99)
    static let accent = hex(0x3fd8e8)        // Neon-Cyan
    static let accentViolet = hex(0xb06cff)
    static let good = hex(0x46d39a)
    static let warning = hex(0xf2c14e)
    static let critical = hex(0xe0475b)
}
