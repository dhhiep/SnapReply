import AppKit
import SwiftUI

/// Pin button for a window: keeps it above other windows, including full-screen apps and every Space.
/// The choice is remembered per window under `key`.
struct AlwaysOnTopButton: View {
    @AppStorage private var pinned: Bool
    init(key: String) { _pinned = AppStorage(wrappedValue: false, key) }

    var body: some View {
        Button { pinned.toggle() } label: { Image(systemName: pinned ? "pin.fill" : "pin") }
            .help(pinned ? tr("Bỏ ghim (không luôn ở trên cùng)", "Unpin (stop keeping on top)")
                         : tr("Ghim cửa sổ luôn ở trên cùng", "Keep this window always on top"))
            .background(WindowLevelSetter(onTop: pinned))
    }
}

private struct WindowLevelSetter: NSViewRepresentable {
    let onTop: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let w = view.window else { return }
            w.level = onTop ? .floating : .normal
            w.collectionBehavior = onTop ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
            w.hidesOnDeactivate = false
        }
    }
}
