import AppKit
import SwiftUI

/// Borderless floating panel that can take keyboard focus without a Dock icon.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the panel window: positions it near the cursor and keeps the top-left anchored while content grows.
@MainActor
final class QuickReplyPanelController: NSObject {
    private var panel: FloatingPanel?
    private var topLeft = NSPoint.zero
    private var resizeObserver: NSObjectProtocol?
    private var moveObserver: NSObjectProtocol?

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(vm: QuickReplyViewModel) {
        close()
        vm.onClose = { [weak self] in self?.close() }

        let host = NSHostingController(rootView: QuickReplyView(vm: vm))
        host.sizingOptions = [.preferredContentSize]
        let p = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 200),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true   // drag anywhere on the panel background
        p.hidesOnDeactivate = false
        p.contentViewController = host
        panel = p

        topLeft = initialTopLeft(width: 480)
        p.setFrameTopLeftPoint(topLeft)
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: p, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.panel else { return }
                p.setFrameTopLeftPoint(self.topLeft)
            }
        }
        // Remember where the user dragged the panel so growing content keeps that anchor.
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: p, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.panel else { return }
                self.topLeft = NSPoint(x: p.frame.minX, y: p.frame.maxY)
            }
        }
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        if let o = resizeObserver { NotificationCenter.default.removeObserver(o) }
        resizeObserver = nil
        if let o = moveObserver { NotificationCenter.default.removeObserver(o) }
        moveObserver = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// Just below-right of the cursor, clamped to the visible screen area.
    private func initialTopLeft(width: CGFloat) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = mouse.x + 12
        var y = mouse.y - 12
        x = min(max(x, vis.minX + 8), vis.maxX - width - 8)
        y = min(max(y, vis.minY + 420), vis.maxY - 8)   // leave room to grow downward
        return NSPoint(x: x, y: y)
    }
}
