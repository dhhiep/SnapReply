import AppKit
import SwiftUI

@MainActor
final class MeetingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: MeetingsRootView().modelContainer(ThreadStore.shared.container))
            let w = NSWindow(contentViewController: host)
            w.title = tr("SnapReply — Phiên ghi âm", "SnapReply — Sessions")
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
