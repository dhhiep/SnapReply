import CoreGraphics
import Foundation

/// Per-row grayscale signature of a frame: every pixel row is reduced to `cols` averaged gray values.
/// Vertical resolution is kept 1:1 so scroll offsets can be found to the exact pixel.
struct RowSignature {
    let rows: Int
    let cols: Int
    let data: [UInt8]

    init?(image: CGImage, cols: Int = 48) {
        let h = image.height
        guard h > 0, image.width > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: cols * h)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: cols, height: h, bitsPerComponent: 8, bytesPerRow: cols,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: cols, height: h))
            return true
        }
        guard ok else { return nil }
        self.rows = h
        self.cols = cols
        self.data = buf
    }

    /// For tests: build directly from rows of gray values.
    init(rows: Int, cols: Int, data: [UInt8]) {
        self.rows = rows; self.cols = cols; self.data = data
    }
}

enum ScrollMatch: Equatable {
    case unchanged        // nothing moved
    case shift(Int)       // > 0: content moved up (scrolled down); < 0: content moved down (scrolled up)
    case lost             // changed, but no confident alignment (scrolled too fast / content changed)
}

/// Finds the vertical scroll offset between two consecutive frames of the same region.
/// Static rows (headers, footers) are ignored: only rows that changed at offset 0 vote.
enum ScrollMatcher {
    static let rowTolerance = 6          // mean abs gray diff per row considered "same row"
    static let minOverlapFraction = 0.15
    static let acceptRatio = 0.6

    static func match(_ a: RowSignature, _ b: RowSignature) -> ScrollMatch {
        guard a.rows == b.rows, a.cols == b.cols, a.rows > 8 else { return .lost }
        let h = a.rows

        var moving: [Int] = []
        for r in 0..<h where !rowsMatch(a, r, b, r) { moving.append(r) }
        if moving.count < max(2, h / 100) { return .unchanged }

        let maxShift = h - Int(Double(h) * minOverlapFraction)
        let coarseRows = stride(from: 0, to: moving.count, by: 4).map { moving[$0] }

        var best: (s: Int, score: Int)?
        for s in -maxShift...maxShift where s != 0 {
            let (score, _) = score(a, b, shift: s, rows: coarseRows)
            if let cur = best {
                if score > cur.score || (score == cur.score && abs(s) < abs(cur.s)) { best = (s, score) }
            } else { best = (s, score) }
        }
        guard let coarse = best, coarse.score > 0 else { return .lost }

        // refine on all moving rows around the coarse winner
        var refined: (s: Int, score: Int, denom: Int)?
        for s in (coarse.s - 3)...(coarse.s + 3) where s != 0 && abs(s) <= maxShift {
            let (sc, den) = score(a, b, shift: s, rows: moving)
            if let cur = refined {
                if sc > cur.score || (sc == cur.score && abs(s) < abs(cur.s)) { refined = (s, sc, den) }
            } else { refined = (s, sc, den) }
        }
        guard let r = refined, r.denom > 0,
              r.score >= max(6, Int(Double(r.denom) * acceptRatio)) else { return .lost }
        return .shift(r.s)
    }

    /// Rows r (of b) whose content equals row r+shift of a.  Returns (matches, rows compared).
    private static func score(_ a: RowSignature, _ b: RowSignature, shift: Int, rows: [Int]) -> (Int, Int) {
        var matches = 0, compared = 0
        for r in rows {
            let ar = r + shift
            guard ar >= 0, ar < a.rows else { continue }
            compared += 1
            if rowsMatch(a, ar, b, r) { matches += 1 }
        }
        return (matches, compared)
    }

    @inline(__always)
    private static func rowsMatch(_ a: RowSignature, _ ar: Int, _ b: RowSignature, _ br: Int) -> Bool {
        let cols = a.cols
        var sum = 0
        a.data.withUnsafeBufferPointer { pa in
            b.data.withUnsafeBufferPointer { pb in
                let oa = ar * cols, ob = br * cols
                for c in 0..<cols { sum += abs(Int(pa[oa + c]) - Int(pb[ob + c])) }
            }
        }
        return sum <= rowTolerance * cols
    }
}

enum StitchEvent: Equatable {
    case first
    case unchanged
    case extended          // canvas grew
    case moved             // aligned but no new content (scrolled back over known area)
    case lost
    case full              // reached the height cap
}

/// Assembles consecutive frames of a scrolling region into one tall image.
/// Works for scrolling down or up (chat apps usually scroll up to older messages).
/// Limitation: the region should contain only the scrolling area (no sticky header/footer).
final class ScrollStitcher {
    static let maxHeightPixels = 24_000

    private struct Strip { let top: Int; let image: CGImage }

    private var strips: [Strip] = []
    private var thumbCache: [Int: CGImage] = [:]   // downscaled strips for the live preview (strips are append-only)
    private var minY = 0
    private var maxY = 0
    private var refTop = 0
    private var refSig: RowSignature?
    private var width = 0

    var totalHeight: Int { maxY - minY }
    var isEmpty: Bool { strips.isEmpty }

    @discardableResult
    func add(_ frame: CGImage) -> StitchEvent {
        guard let sig = RowSignature(image: frame) else { return .lost }
        guard let ref = refSig else {
            strips = [Strip(top: 0, image: frame)]
            minY = 0; maxY = frame.height; refTop = 0; refSig = sig; width = frame.width
            return .first
        }
        guard frame.width == width, sig.rows == ref.rows else { return .lost }
        if totalHeight >= Self.maxHeightPixels { return .full }

        switch ScrollMatcher.match(ref, sig) {
        case .unchanged:
            return .unchanged
        case .lost:
            return .lost
        case .shift(let s):
            let newTop = refTop + s
            let h = frame.height
            var event = StitchEvent.moved
            if newTop + h > maxY {
                let ext = newTop + h - maxY
                if let crop = frame.cropping(to: CGRect(x: 0, y: h - ext, width: frame.width, height: ext)) {
                    strips.append(Strip(top: maxY, image: crop))
                    maxY = newTop + h
                    event = .extended
                }
            } else if newTop < minY {
                let ext = minY - newTop
                if let crop = frame.cropping(to: CGRect(x: 0, y: 0, width: frame.width, height: ext)) {
                    strips.append(Strip(top: newTop, image: crop))
                    minY = newTop
                    event = .extended
                }
            }
            refTop = newTop
            refSig = sig
            return event
        }
    }

    /// Small composite of everything captured so far, for the live preview (whole image, scaled to `previewWidth`).
    func makePreview(previewWidth: Int = 260) -> CGImage? {
        guard !strips.isEmpty, width > 0, totalHeight > 0 else { return nil }
        let s = min(1, CGFloat(previewWidth) / CGFloat(width))
        let outW = max(1, Int((CGFloat(width) * s).rounded()))
        let outH = max(1, Int((CGFloat(totalHeight) * s).rounded()))
        guard let ctx = CGContext(
            data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        ctx.interpolationQuality = .medium
        for (i, st) in strips.enumerated() {
            let thumb: CGImage
            if let cached = thumbCache[i] { thumb = cached }
            else if let made = Self.downscale(st.image, by: s) { thumbCache[i] = made; thumb = made }
            else { continue }
            let y = CGFloat(st.top - minY) * s
            let h = CGFloat(st.image.height) * s
            ctx.draw(thumb, in: CGRect(x: 0, y: CGFloat(outH) - y - h, width: CGFloat(outW), height: h))
        }
        return ctx.makeImage()
    }

    private static func downscale(_ image: CGImage, by scale: CGFloat) -> CGImage? {
        let w = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let h = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Paints all strips into one image (top of the canvas = top of the image).
    func finish() -> CGImage? {
        guard !strips.isEmpty, width > 0, totalHeight > 0 else { return nil }
        guard let ctx = CGContext(
            data: nil, width: width, height: totalHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))
        for s in strips {
            let yFromTop = s.top - minY
            let rect = CGRect(x: 0, y: totalHeight - yFromTop - s.image.height, width: width, height: s.image.height)
            ctx.draw(s.image, in: rect)
        }
        return ctx.makeImage()
    }
}
