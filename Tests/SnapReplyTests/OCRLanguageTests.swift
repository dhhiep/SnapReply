import AppKit
import XCTest
@testable import SnapReply

final class OCRLanguageTests: XCTestCase {
    func testLanguageSelectionIsFilteredAndNeverEmpty() {
        XCTAssertEqual(OCRService.recognitionLanguages(supported: []), ["en-US"])
        XCTAssertEqual(OCRService.recognitionLanguages(supported: ["ja-JP", "xx", "en-US"]), ["en-US", "ja-JP"])
    }

    /// A rendered Japanese line must come back as Japanese text (Vision was previously limited to English/Vietnamese).
    func testReadsJapaneseFromAnImage() async throws {
        let size = NSSize(width: 900, height: 120)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        ("来週の水曜日までに見積もりを送ってください" as NSString).draw(
            at: NSPoint(x: 20, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
        img.unlockFocus()
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-ja-\(UUID().uuidString).png")
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let text = await OCRService.recognize(url)
        XCTAssertTrue(text.contains("見積") || text.contains("水曜日"), "OCR returned: \(text)")
    }
}
