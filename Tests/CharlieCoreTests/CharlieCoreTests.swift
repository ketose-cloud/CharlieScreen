import XCTest
@testable import CharlieCore

final class FormatTests: XCTestCase {
    func testOutputSizes() {
        XCTAssertEqual(AspectFormat.landscape5x4.outputSize(.p1080), PixelSize(width: 1350, height: 1080))
        XCTAssertEqual(AspectFormat.portrait4x5.outputSize(.p1080), PixelSize(width: 1080, height: 1350))
        XCTAssertEqual(AspectFormat.landscape16x9.outputSize(.p1080), PixelSize(width: 1920, height: 1080))
        XCTAssertEqual(AspectFormat.portrait9x16.outputSize(.p1080), PixelSize(width: 1080, height: 1920))
        XCTAssertEqual(AspectFormat.portrait9x16.outputSize(.p1440), PixelSize(width: 1440, height: 2560))
        XCTAssertEqual(AspectFormat.landscape16x9.outputSize(.p2160), PixelSize(width: 3840, height: 2160))
        XCTAssertEqual(AspectFormat.landscape5x4.outputSize(.p2160), PixelSize(width: 2700, height: 2160))
        XCTAssertEqual(AspectFormat.portrait4x5.outputSize(.p1440), PixelSize(width: 1440, height: 1800))
    }

    func testAllSizesEvenAndExact() {
        for f in AspectFormat.allCases {
            for r in OutputResolution.allCases {
                let s = f.outputSize(r)
                XCTAssertEqual(s.width % 2, 0, "\(f) \(r)")
                XCTAssertEqual(s.height % 2, 0, "\(f) \(r)")
                XCTAssertEqual(s.width * f.ratio.h, s.height * f.ratio.w, "\(f) \(r) nicht exakt im Verhältnis")
            }
        }
    }

    func testBitrate() {
        let b = EncoderPlan.videoBitrate(size: PixelSize(width: 1080, height: 1920), fps: 60)
        XCTAssertEqual(b, 24_883_200)
        XCTAssertEqual(EncoderPlan.videoBitrate(size: PixelSize(width: 3840, height: 2160), fps: 60), 99_532_800)
    }

    func testNextCycles() {
        var f = AspectFormat.landscape5x4
        var seen: [AspectFormat] = []
        for _ in 0..<4 { seen.append(f); f = f.next }
        XCTAssertEqual(Set(seen.map(\.rawValue)).count, 4)
        XCTAssertEqual(f, .landscape5x4)
    }
}

final class GeometryTests: XCTestCase {
    // MacBook Pro 16" (M1 Max), Standard-Auflösung in Punkten
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    func assertAspect(_ r: CGRect, _ aspect: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.width / r.height, aspect, accuracy: 0.0001, file: file, line: line)
    }

    func assertInside(_ r: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(r.minX, screen.minX - 0.001, file: file, line: line)
        XCTAssertGreaterThanOrEqual(r.minY, screen.minY - 0.001, file: file, line: line)
        XCTAssertLessThanOrEqual(r.maxX, screen.maxX + 0.001, file: file, line: line)
        XCTAssertLessThanOrEqual(r.maxY, screen.maxY + 0.001, file: file, line: line)
    }

    func testFittedFullPortrait() {
        let a = AspectFormat.portrait9x16.aspect
        let r = FrameGeometry.fitted(aspect: a, in: screen)
        XCTAssertEqual(r.height, 1117, accuracy: 0.001)   // volles 9:16 = ganze Bildschirmhöhe
        assertAspect(r, a)
        XCTAssertEqual(r.midX, screen.midX, accuracy: 0.001)
    }

    func testFittedFullLandscape() {
        let a = AspectFormat.landscape16x9.aspect
        let r = FrameGeometry.fitted(aspect: a, in: screen)
        XCTAssertEqual(r.width, 1728, accuracy: 0.001)
        assertAspect(r, a)
        let r54 = FrameGeometry.fitted(aspect: AspectFormat.landscape5x4.aspect, in: screen)
        XCTAssertEqual(r54.height, 1117, accuracy: 0.001)
    }

    func testSpannedKeepsAspectAllDirections() {
        for f in AspectFormat.allCases {
            let anchor = CGPoint(x: 800, y: 500)
            for p in [CGPoint(x: 1200, y: 900), CGPoint(x: 100, y: 50), CGPoint(x: 1700, y: 10), CGPoint(x: 0, y: 1117), CGPoint(x: 801, y: 501)] {
                let r = FrameGeometry.spanned(from: anchor, to: p, aspect: f.aspect, in: screen)
                assertAspect(r, f.aspect)
                assertInside(r)
                XCTAssertGreaterThanOrEqual(min(r.width, r.height), FrameGeometry.minShortSide - 0.001)
            }
        }
    }

    func testSpannedAnchorStays() {
        let a = AspectFormat.landscape5x4.aspect
        let r = FrameGeometry.spanned(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 600, y: 300), aspect: a, in: screen)
        XCTAssertEqual(r.minX, 100, accuracy: 0.001)
        XCTAssertEqual(r.minY, 100, accuracy: 0.001)
        XCTAssertEqual(r.width, 500, accuracy: 0.001)
        XCTAssertEqual(r.height, 400, accuracy: 0.001)
    }

    func testResizeEveryHandle() {
        for f in AspectFormat.allCases {
            let start = FrameGeometry.fitted(aspect: f.aspect, in: screen, fill: 0.5)
            for h in FrameHandle.allCases {
                for p in [CGPoint(x: -500, y: -500), CGPoint(x: 5000, y: 5000), CGPoint(x: start.midX, y: start.midY), CGPoint(x: 900, y: 1000)] {
                    let r = FrameGeometry.resized(start, handle: h, to: p, aspect: f.aspect, in: screen)
                    assertAspect(r, f.aspect)
                    assertInside(r)
                }
            }
        }
    }

    func testResizeRightEdgeKeepsLeftEdge() {
        let a = AspectFormat.landscape16x9.aspect
        let start = CGRect(x: 200, y: 300, width: 480, height: 270)
        let r = FrameGeometry.resized(start, handle: .right, to: CGPoint(x: 1000, y: 0), aspect: a, in: screen)
        XCTAssertEqual(r.minX, 200, accuracy: 0.001)
        XCTAssertEqual(r.width, 800, accuracy: 0.001)
        XCTAssertEqual(r.midY, start.midY, accuracy: 0.001)
    }

    func testMoveClamps() {
        let a = AspectFormat.portrait9x16.aspect
        let r = FrameGeometry.fitted(aspect: a, in: screen, fill: 0.5)
        let m = FrameGeometry.moved(r, dx: 5000, dy: -5000, aspect: a, in: screen)
        XCTAssertEqual(m.maxX, screen.maxX, accuracy: 0.001)
        XCTAssertEqual(m.minY, screen.minY, accuracy: 0.001)
        XCTAssertEqual(m.size, r.size)
    }

    func testScaledLimits() {
        let a = AspectFormat.portrait4x5.aspect
        let r = FrameGeometry.fitted(aspect: a, in: screen, fill: 0.5)
        let big = FrameGeometry.scaled(r, by: 10, aspect: a, in: screen)
        XCTAssertEqual(big.height, screen.height, accuracy: 0.001)
        assertInside(big)
        let small = FrameGeometry.scaled(r, by: 0.01, aspect: a, in: screen)
        XCTAssertEqual(small.width, FrameGeometry.minShortSide, accuracy: 0.001)
        assertAspect(small, a)
    }

    func testClampShrinksOversized() {
        let a = AspectFormat.landscape16x9.aspect
        let r = FrameGeometry.clamped(CGRect(x: -100, y: -100, width: 3200, height: 1800), aspect: a, in: screen)
        assertInside(r)
        assertAspect(r, a)
    }

    func testThirds() {
        let lines = FrameGeometry.thirdsLines(CGRect(x: 0, y: 0, width: 300, height: 600))
        XCTAssertEqual(lines.count, 4)
        let xs = lines.filter { $0.0.x == $0.1.x }.map(\.0.x).sorted()
        let ys = lines.filter { $0.0.y == $0.1.y }.map(\.0.y).sorted()
        XCTAssertEqual(xs, [100, 200])
        XCTAssertEqual(ys, [200, 400])
    }

    func testSourceRectFlipsY() {
        let s = FrameGeometry.sourceRect(for: CGRect(x: 10, y: 20, width: 100, height: 200), screenHeight: 1117)
        XCTAssertEqual(s, CGRect(x: 10, y: 1117 - 220, width: 100, height: 200))
    }

    func testSharpness() {
        // volles 9:16 auf dem 16"-MacBook: 628 × 1117 pt → 1257 × 2234 px → 1080×1920 scharf, 1440×2560 nicht
        let r = FrameGeometry.fitted(aspect: AspectFormat.portrait9x16.aspect, in: screen)
        let native = FrameGeometry.nativePixels(r, scale: 2)
        XCTAssertTrue(FrameGeometry.isSharp(native: native, output: AspectFormat.portrait9x16.outputSize(.p1080)))
        XCTAssertFalse(FrameGeometry.isSharp(native: native, output: AspectFormat.portrait9x16.outputSize(.p1440)))
    }

    func testEncodeDecode() {
        let r = CGRect(x: 12.5, y: 30, width: 400, height: 320)
        XCTAssertEqual(FrameGeometry.decode(FrameGeometry.encode(r)), r)
        XCTAssertNil(FrameGeometry.decode("kaputt"))
        XCTAssertNil(FrameGeometry.decode("1,2,0,4"))
    }
}
