import AppKit
import SwiftUI

/// Click, then press a key combo (needs at least one modifier). Esc cancels.
struct ShortcutRecorderView: View {
    let action: HotkeyAction
    @State private var recording = false
    @State private var shortcut: Shortcut = .init(keyCode: 0, carbonModifiers: 0, display: "")
    @State private var monitor: Any?
    @State private var warning: String?
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    var body: some View {
        HStack {
            Button { toggle() } label: {
                Text(recording ? tr("Nhấn tổ hợp phím…", "Press a key combo…") : shortcut.label)
                    .lineLimit(1)
                    .frame(width: 150)
            }
            Button(tr("Mặc định", "Default")) { HotkeyService.shared.reset(action); shortcut = HotkeyService.shared.shortcut(for: action) }
                .disabled(shortcut == action.defaultShortcut)
            if let warning { Text(warning).font(.caption).foregroundStyle(.red) }
        }
        .onAppear { shortcut = HotkeyService.shared.shortcut(for: action) }
        .onReceive(NotificationCenter.default.publisher(for: .shortcutChanged)) { _ in
            shortcut = HotkeyService.shared.shortcut(for: action)
        }
        .onDisappear { stop() }
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        warning = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }          // Esc
            let mods = Shortcut.carbonFlags(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
            guard mods != 0 else { warning = tr("Cần ít nhất một phím ⌘ ⌥ ⌃ ⇧", "Needs at least one of ⌘ ⌥ ⌃ ⇧"); return nil }
            let key = KeyNames.name(keyCode: event.keyCode, fallback: event.charactersIgnoringModifiers)
            let s = Shortcut(keyCode: UInt32(event.keyCode), carbonModifiers: mods, display: key)
            if HotkeyService.shared.set(s, for: action) {
                shortcut = s
                warning = nil
            } else {
                warning = tr("Tổ hợp này đang bị app/hệ thống khác dùng", "This combo is used by another app or the system")
            }
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }
}
