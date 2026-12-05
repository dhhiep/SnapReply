import AppKit
import SwiftUI

@MainActor
final class ThreadsWindowController {
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func hide() { window?.orderOut(nil) }

    func show(select thread: ChatThread? = nil) {
        if let thread { ThreadsController.shared.selectedThreadID = thread.id }
        if window == nil {
            let host = NSHostingController(rootView: ThreadsRootView().modelContainer(ThreadStore.shared.container))
            let w = NSWindow(contentViewController: host)
            w.title = tr("SnapReply — Threads", "SnapReply — Threads")
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            w.setContentSize(NSSize(width: 980, height: 680))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
