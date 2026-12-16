import AppKit
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Region capture through the system `screencapture` tool (same UX as Cmd+Shift+4).
enum CaptureService {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Returns the PNG file URL, or nil when the user cancelled (Esc).
    static func captureRegion() async -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snapreply-\(UUID().uuidString).png")
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-i", "-x", url.path]
            p.terminationHandler = { _ in cont.resume() }
            do { try p.run() } catch { cont.resume() }
        }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Local OCR with Apple Vision (on-device, no network).
enum OCRService {
    /// Preferred Vision languages, in priority order; filtered to what this macOS supports (never empty).
    static func recognitionLanguages(supported: [String]) -> [String] {
        let preferred = ["en-US", "vi-VT", "ja-JP", "ko-KR", "zh-Hans", "zh-Hant", "fr-FR", "de-DE", "es-ES",
                         "pt-BR", "it-IT", "ru-RU", "th-TH", "ar-SA"]
        let langs = preferred.filter { supported.contains($0) }
        return langs.isEmpty ? ["en-US"] : langs
    }

    static func recognize(_ url: URL) async -> String {
        await Task.detached(priority: .userInitiated) { () -> String in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return "" }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            // Every language the app can read/reply in (those this macOS supports), with automatic detection.
            let supported = (try? req.supportedRecognitionLanguages()) ?? []
            req.recognitionLanguages = recognitionLanguages(supported: supported)
            req.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(cgImage: cg).perform([req])
            let lines: [OCRLine] = (req.results ?? []).compactMap { obs in
                guard let text = obs.topCandidates(1).first?.string else { return nil }
                return OCRLine(text: text, box: obs.boundingBox)
            }
            // keeps left/right bubble information as [them] / [me] tags when the capture looks like a two-sided chat
            return ChatSideTagger.tag(lines)
        }.value
    }
}

/// Downscale + JPEG-encode so uploads are small and fast.
/// Tall images (scroll captures) are split into overlapping tiles so text stays readable.
enum ImagePrep {
    static let maxTiles = 8

    /// One JPEG for normal captures; several consecutive tiles (top to bottom) for tall ones.
    static func jpegTiles(from url: URL) -> [Data] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
        let ratio = Double(full.height) / Double(max(full.width, 1))
        guard ratio > 1.8 else { return jpegData(from: url).map { [$0] } ?? [] }

        // scale to at most 1200 px wide, then cut into tiles about 1.4x as tall as wide
        let w = min(full.width, 1200)
        let h = Int(Double(full.height) * Double(w) / Double(full.width))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.interpolationQuality = .high
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = ctx.makeImage() else { return [] }

        let tileH = min(1568, Int(Double(w) * 1.4))
        let overlap = 60
        var tiles: [Data] = []
        var y = 0
        while y < h && tiles.count < maxTiles {
            let hh = min(tileH, h - y)
            if let crop = scaled.cropping(to: CGRect(x: 0, y: y, width: w, height: hh)), let d = encodeJPEG(crop) { tiles.append(d) }
            if y + hh >= h { break }
            y += tileH - overlap
        }
        return tiles
    }

    private static func encodeJPEG(_ cg: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? data as Data : nil
    }

    static func jpegData(from url: URL, maxSide: Int = 1568, quality: Double = 0.85) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? data as Data : nil
    }
}
