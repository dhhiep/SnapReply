import AppKit
import SwiftUI

struct ScrollCaptureHUDView: View {
    @ObservedObject var session: ScrollCaptureSession
    var onDone: () -> Void
    var onCancel: () -> Void
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 9, height: 9)
                Text(tr("Đang ghi — hãy cuộn vùng đã chọn", "Recording — scroll the selected area")).font(.headline)
            }
            Text(tr("Đã ghép \(session.widthPoints) × \(session.capturedHeightPoints) pt", "Stitched \(session.widthPoints) × \(session.capturedHeightPoints) pt"))
                .font(.callout).foregroundStyle(.secondary)
            if session.reachedLimit {
                Text(tr("Đã đạt độ dài tối đa. Bấm Xong.", "Maximum length reached. Press Done."))
                    .font(.caption).foregroundStyle(.orange)
            } else if session.lostRecently {
                Text(tr("Cuộn chậm lại một chút để ghép khớp.", "Scroll a bit slower so frames line up."))
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(tr("Huỷ", "Cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Xong (Enter)", "Done (Enter)"), action: onDone).keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12)))
    }
}

/// Live thumbnail of everything stitched so far (the whole image scaled to fit).
struct ScrollPreviewView: View {
    @ObservedObject var session: ScrollCaptureSession
    let height: CGFloat
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    var body: some View {
        VStack(spacing: 6) {
            Text(tr("Xem trước", "Preview")).font(.caption).foregroundStyle(.secondary)
            ZStack {
                Color.primary.opacity(0.05)
                if let img = session.preview {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 210, height: height - 52)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Text("\(session.widthPoints) × \(session.capturedHeightPoints) pt")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(width: 230, height: height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12)))
    }
}

/// Small always-on-top panels shown next to the region while recording: controls (HUD) + live preview.
@MainActor
final class ScrollCaptureHUDController {
    private var panel: FloatingPanel?
    private var previewPanel: FloatingPanel?

    func show(session: ScrollCaptureSession, near rect: CGRect, screen: NSScreen,
              onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        close()
        let host = NSHostingController(rootView: ScrollCaptureHUDView(session: session, onDone: onDone, onCancel: onCancel))
        host.sizingOptions = [.preferredContentSize]
        let p = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 130),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.contentViewController = host
        panel = p

        let vis = screen.visibleFrame
        let size = host.view.fittingSize
        var x = rect.midX - size.width / 2
        var y = rect.minY - 12                       // just below the region (top-left anchored)
        if y - size.height < vis.minY + 8 { y = rect.maxY + 12 + size.height }   // else above it
        if y > vis.maxY - 8 { y = vis.maxY - 8 }
        x = min(max(x, vis.minX + 8), vis.maxX - size.width - 8)
        p.setFrameTopLeftPoint(NSPoint(x: x, y: y))
        p.makeKeyAndOrderFront(nil)
        showPreview(session: session, near: rect, screen: screen)
    }

    /// Right of the region if there is room, else left, else overlaid on its right edge (our windows are not captured).
    private func showPreview(session: ScrollCaptureSession, near rect: CGRect, screen: NSScreen) {
        let vis = screen.visibleFrame
        let height = min(max(rect.height, 300), 600, vis.height - 16)
        let host = NSHostingController(rootView: ScrollPreviewView(session: session, height: height))
        let p = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 230, height: height),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true           // never steals scroll/clicks from the area being captured
        p.contentViewController = host

        var x = rect.maxX + 12
        if x + 230 > vis.maxX - 4 { x = rect.minX - 12 - 230 }
        if x < vis.minX + 4 { x = max(vis.minX + 4, rect.maxX - 230 - 8) }
        let top = min(rect.maxY, vis.maxY - 8)
        p.setFrameTopLeftPoint(NSPoint(x: x, y: top))
        p.orderFront(nil)
        previewPanel = p
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        previewPanel?.orderOut(nil)
        previewPanel = nil
    }
}
