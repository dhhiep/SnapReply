import CoreGraphics
import XCTest
@testable import SnapReply

final class ScrollStitcherTests: XCTestCase {
    // Deterministic pseudo-"document": random text-like bars on white.
    private func makeDocument(width: Int = 240, height: Int = 2000) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var seed: UInt64 = 12345
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        var y = 6
        while y < height - 20 {
            let lineH = 6 + next() % 8
            let x0 = 8 + next() % 20
            let len = 40 + next() % (width - 80)
            let g = CGFloat(next() % 60) / 255
            ctx.setFillColor(CGColor(gray: g, alpha: 1))
            ctx.fill(CGRect(x: x0, y: y, width: len, height: lineH))
            y += lineH + 6 + next() % 14
        }
        return ctx.makeImage()!
    }

    /// Frame = window of the document starting `top` pixels from the document's top.
    private func frame(of doc: CGImage, top: Int, height: Int) -> CGImage {
        doc.cropping(to: CGRect(x: 0, y: top, width: doc.width, height: height))!
    }

    private func meanAbsDiff(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 255 }
        let sa = RowSignature(image: a, cols: a.width)!, sb = RowSignature(image: b, cols: b.width)!
        var sum = 0
        for i in 0..<sa.data.count { sum += abs(Int(sa.data[i]) - Int(sb.data[i])) }
        return Double(sum) / Double(sa.data.count)
    }

    func testStitchScrollingDown() {
        let doc = makeDocument()
        let st = ScrollStitcher()
        let offsets = [0, 130, 270, 400, 560, 700, 820]
        XCTAssertEqual(st.add(frame(of: doc, top: offsets[0], height: 400)), .first)
        for o in offsets.dropFirst() { XCTAssertEqual(st.add(frame(of: doc, top: o, height: 400)), .extended) }
        let out = st.finish()!
        XCTAssertEqual(out.height, 820 + 400)
        XCTAssertLessThan(meanAbsDiff(out, frame(of: doc, top: 0, height: 1220)), 1.0)
    }

    func testStitchScrollingUp() {
        let doc = makeDocument()
        let st = ScrollStitcher()
        let offsets = [900, 780, 650, 500, 380]
        st.add(frame(of: doc, top: offsets[0], height: 400))
        for o in offsets.dropFirst() { XCTAssertEqual(st.add(frame(of: doc, top: o, height: 400)), .extended) }
        let out = st.finish()!
        XCTAssertEqual(out.height, 900 + 400 - 380)
        XCTAssertLessThan(meanAbsDiff(out, frame(of: doc, top: 380, height: 920)), 1.0)
    }

    func testIdenticalFrameIsUnchanged() {
        let doc = makeDocument()
        let st = ScrollStitcher()
        st.add(frame(of: doc, top: 0, height: 400))
        XCTAssertEqual(st.add(frame(of: doc, top: 0, height: 400)), .unchanged)
        XCTAssertEqual(st.totalHeight, 400)
    }

    func testJumpWithoutOverlapIsLost() {
        let doc = makeDocument()
        let st = ScrollStitcher()
        st.add(frame(of: doc, top: 0, height: 400))
        XCTAssertEqual(st.add(frame(of: doc, top: 1200, height: 400)), .lost)
        XCTAssertEqual(st.totalHeight, 400)
    }

    func testScrollBackOverKnownAreaAddsNothing() {
        let doc = makeDocument()
        let st = ScrollStitcher()
        st.add(frame(of: doc, top: 0, height: 400))
        st.add(frame(of: doc, top: 150, height: 400))
        let before = st.totalHeight
        XCTAssertEqual(st.add(frame(of: doc, top: 60, height: 400)), .moved)
        XCTAssertEqual(st.totalHeight, before)
    }
}

final class ScrollPreviewTests: XCTestCase {
    func testPreviewScalesWholeImageAndGrows() {
        func solid(_ h: Int, gray: CGFloat) -> CGImage {
            let ctx = CGContext(data: nil, width: 400, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(gray: gray, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: h))
            return ctx.makeImage()!
        }
        let st = ScrollStitcher()
        XCTAssertNil(st.makePreview())
        st.add(solid(300, gray: 0.5))
        let p1 = st.makePreview(previewWidth: 200)!
        XCTAssertEqual(p1.width, 200)
        XCTAssertEqual(p1.height, 150)
    }
}
