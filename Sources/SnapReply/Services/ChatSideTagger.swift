import CoreGraphics
import Foundation

/// One recognized line of text with its box, normalized to 0...1 of the capture (origin at the bottom-left, as Vision reports it).
struct OCRLine: Equatable {
    var text: String
    var box: CGRect
}

/// In a chat screenshot the other person's bubbles are on the left and mine on the right. Plain OCR loses that, so the AI cannot
/// tell whose message it is replying to. This marks each line `[them]` or `[me]` from where its text starts horizontally.
///
/// It only tags when the layout is convincing: two clearly separated left edges, enough lines on each side, and the right-hand
/// lines reaching toward the right edge of the capture (right-aligned bubbles). Otherwise the text is returned untouched, because a
/// wrong tag is worse than none (an indented list or a quoted block must not become "me").
enum ChatSideTagger {
    static let minGap: CGFloat = 0.07          // between the left edge of their text and of mine
    static let minLinesPerSide = 2
    static let rightEdgeReach: CGFloat = 0.8   // my lines should end near the right side of the capture

    static func tag(_ lines: [OCRLine]) -> String {
        let ordered = readingOrder(lines)
        guard let split = splitPoint(ordered) else { return ordered.map(\.text).joined(separator: "\n") }
        return ordered.map { ($0.box.minX > split ? "[me] " : "[them] ") + $0.text }.joined(separator: "\n")
    }

    /// Top to bottom (Vision's y grows upwards), left to right inside a row; ties keep the input order.
    static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        lines.enumerated().sorted { a, b in
            let ya = a.element.box.midY, yb = b.element.box.midY
            if abs(ya - yb) > 0.004 { return ya > yb }
            if a.element.box.minX != b.element.box.minX { return a.element.box.minX < b.element.box.minX }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// x position separating "their" left edges from "my" left edges, or nil when the capture does not look like two-sided chat.
    /// Their bubbles are the left-most group of text (at least two lines starting at about the same x); anything that starts clearly
    /// further right (my bubbles, and the times printed beside them) is mine.
    static func splitPoint(_ lines: [OCRLine]) -> CGFloat? {
        let usable = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard usable.count >= minLinesPerSide * 2 else { return nil }

        // group left edges that are within `tolerance` of each other
        let tolerance: CGFloat = 0.025
        var clusters: [(lo: CGFloat, hi: CGFloat, count: Int)] = []
        for x in usable.map({ $0.box.minX }).sorted() {
            if let last = clusters.last, x - last.hi <= tolerance {
                clusters[clusters.count - 1] = (last.lo, x, last.count + 1)
            } else {
                clusters.append((x, x, 1))
            }
        }
        guard let leftmost = clusters.first(where: { $0.count >= minLinesPerSide }),
              let next = clusters.first(where: { $0.lo > leftmost.hi }),
              next.lo - leftmost.hi >= minGap else { return nil }
        let split = (leftmost.hi + next.lo) / 2

        let right = usable.filter { $0.box.minX > split }
        let left = usable.filter { $0.box.minX <= split }
        guard right.count >= minLinesPerSide, left.count >= minLinesPerSide else { return nil }
        // right-aligned bubbles: some of my lines end near the right side
        guard (right.map { $0.box.maxX }.max() ?? 0) >= rightEdgeReach else { return nil }
        return split
    }
}
