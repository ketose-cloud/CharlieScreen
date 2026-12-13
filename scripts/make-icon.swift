// Zeichnet das App-Symbol (1024 × 1024 PNG): dunkle Kachel, Neon-Rahmen im Drittel-Raster, roter Aufnahmepunkt.
// Aufruf: swift scripts/make-icon.swift <ziel.png>
import AppKit

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
}

// Kachel
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(starting: hex(0x1e1e24), ending: hex(0x0b0b0d))!.draw(in: tilePath, angle: -90)

// Rahmen 9:16 mit Verlauf Cyan → Violett (äußere Fläche mit Verlauf, innen dunkel = Rahmenlinie)
let frame = NSRect(x: 512 - 190, y: 512 - 300, width: 380, height: 600)
NSGradient(starting: hex(0x3fd8e8), ending: hex(0xb06cff))!
    .draw(in: NSBezierPath(roundedRect: frame.insetBy(dx: -17, dy: -17), xRadius: 40, yRadius: 40), angle: -90)
hex(0x121214).setFill()
NSBezierPath(roundedRect: frame.insetBy(dx: 17, dy: 17), xRadius: 12, yRadius: 12).fill()

// Drittel-Raster
hex(0xececf1, 0.55).setStroke()
for i in 1...2 {
    let x = frame.minX + frame.width * CGFloat(i) / 3
    let y = frame.minY + frame.height * CGFloat(i) / 3
    let v = NSBezierPath(); v.move(to: NSPoint(x: x, y: frame.minY + 17)); v.line(to: NSPoint(x: x, y: frame.maxY - 17)); v.lineWidth = 8; v.stroke()
    let h = NSBezierPath(); h.move(to: NSPoint(x: frame.minX + 17, y: y)); h.line(to: NSPoint(x: frame.maxX - 17, y: y)); h.lineWidth = 8; h.stroke()
}

// Aufnahmepunkt
hex(0xe0475b).setFill()
NSBezierPath(ovalIn: NSRect(x: 512 - 70, y: 512 - 70, width: 140, height: 140)).fill()

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: path))
