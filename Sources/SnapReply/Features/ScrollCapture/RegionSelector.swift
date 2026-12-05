import AppKit

/// Full-screen dim overlay on every display; the user drags a rectangle. Esc cancels.
/// Returns the rectangle in global (Cocoa, bottom-left origin) coordinates plus the display it is on.
@MainActor
final class RegionSelector {
    struct Selection { let rect: CGRect; let screen: NSScreen }

    private var windows: [NSWindow] = []
    private var continuation: CheckedContinuation<Selection?, Never>?

    static func select() async -> Selection? {
        let selector = RegionSelector()
        return await selector.run()
    }

    private func run() async -> Selection? {
        await withCheckedContinuation { (cont: CheckedContinuation<Selection?, Never>) in
            continuation = cont
            for screen in NSScreen.screens {
                let w = SelectionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
                w.level = .screenSaver
                w.isOpaque = false
                w.backgroundColor = .clear
                w.hasShadow = false
                w.isReleasedWhenClosed = false
                let v = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
                v.onFinish = { [weak self, weak w] localRect in
                    guard let self, let w else { return }
                    if let localRect, let screen = w.screen {
                        self.finish(Selection(rect: w.convertToScreen(localRect), screen: screen))
                    } else {
                        self.finish(nil)
                    }
                }
                w.contentView = v
                w.makeKeyAndOrderFront(nil)
                w.makeFirstResponder(v)
                windows.append(w)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func finish(_ selection: Selection?) {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        continuation?.resume(returning: selection)
        continuation = nil
    }
}

private final class SelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: NSRect? {
        guard let s = start, let c = current else { return nil }
        return NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()
        guard let r = selection else { return }
        NSColor.clear.setFill()
        r.fill(using: .copy)
        NSColor.white.setStroke()
        let path = NSBezierPath(rect: r)
        path.lineWidth = 1.5
        path.stroke()
        drawSizeBadge(for: r)
    }

    /// "884 × 641 pt" label above the top-left corner (inside if there is no room above).
    private func drawSizeBadge(for r: NSRect) {
        let text = "\(Int(r.width)) × \(Int(r.height)) pt" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let pad: CGFloat = 6
        var box = NSRect(x: r.minX, y: r.maxY + 4, width: size.width + pad * 2, height: size.height + 4)
        if box.maxY > bounds.maxY { box.origin.y = r.maxY - box.height - 4; box.origin.x = r.minX + 4 }
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        text.draw(at: NSPoint(x: box.minX + pad, y: box.minY + 2), withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        if let r = selection, r.width >= 24, r.height >= 24 { onFinish?(r) } else { onFinish?(nil) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }   // Esc
    }
}
