import AppKit
import ScreenCaptureKit

/// Records a screen region at ~10 fps while the user scrolls, feeding frames to ScrollStitcher.
/// Our own windows (selection overlay, HUD) are excluded from the capture.
@MainActor
final class ScrollCaptureSession: ObservableObject {
    @Published private(set) var capturedHeightPoints = 0
    @Published private(set) var frameCount = 0
    @Published private(set) var lostRecently = false
    @Published private(set) var reachedLimit = false
    @Published private(set) var preview: CGImage?
    @Published private(set) var widthPoints = 0

    private let stitcher = ScrollStitcher()
    private var task: Task<Void, Never>?
    private var scale: CGFloat = 2

    func start(selection: RegionSelector.Selection) async throws {
        let rect = selection.rect
        let screen = selection.screen
        scale = screen.backingScaleFactor

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.noDisplay
        }
        let me = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])

        let cfg = SCStreamConfiguration()
        // sourceRect: display-local points, top-left origin
        cfg.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
                                width: rect.width, height: rect.height)
        cfg.width = Int(rect.width * scale)
        cfg.height = Int(rect.height * scale)
        cfg.showsCursor = false

        // Grab the first frame now so a bad permission/config fails immediately.
        let first = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        stitcher.add(first)
        capturedHeightPoints = Int(CGFloat(stitcher.totalHeight) / scale)
        widthPoints = Int(rect.width)
        preview = stitcher.makePreview()
        frameCount = 1

        let stitcher = self.stitcher
        let scale = self.scale
        task = Task.detached(priority: .userInitiated) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) else { continue }
                let event = stitcher.add(img)
                let height = Int(CGFloat(stitcher.totalHeight) / scale)
                let newPreview = event == .extended ? stitcher.makePreview() : nil
                guard let session = self else { break }
                await MainActor.run {
                    session.capturedHeightPoints = height
                    if let newPreview { session.preview = newPreview }
                    if event == .extended { session.frameCount += 1 }
                    if event == .lost { session.lostRecently = true }
                    else if event == .extended || event == .moved { session.lostRecently = false }
                    if event == .full { session.reachedLimit = true }
                }
            }
        }
    }

    /// Stops recording and returns the stitched tall image.
    func finish() async -> CGImage? {
        task?.cancel()
        await task?.value
        task = nil
        return stitcher.finish()
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    enum CaptureError: LocalizedError {
        case noDisplay
        var errorDescription: String? { tr("Không tìm thấy màn hình để chụp.", "Could not find the display to capture.") }
    }
}

enum ImageWriter {
    static func writePNG(_ image: CGImage) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snapreply-scroll-\(UUID().uuidString).png")
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, image, nil)
        return CGImageDestinationFinalize(dst) ? url : nil
    }
}
