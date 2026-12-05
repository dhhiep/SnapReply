import AppKit
import Carbon.HIToolbox

/// A user-configurable global shortcut (stored as Carbon key code + modifiers).
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String   // key character shown in UI, e.g. "R"

    var label: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + display
    }

    static func carbonFlags(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }
}

/// The global actions that can have a user-configurable shortcut.
enum HotkeyAction: UInt32, CaseIterable {
    case quickReply = 1
    case scrollCapture = 2
    case threadPicker = 3

    var defaultShortcut: Shortcut {
        switch self {
        case .quickReply:
            return Shortcut(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: UInt32(optionKey | shiftKey), display: "R")
        case .scrollCapture:
            return Shortcut(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(optionKey | shiftKey), display: "S")
        case .threadPicker:
            return Shortcut(keyCode: UInt32(kVK_ANSI_T), carbonModifiers: UInt32(optionKey | shiftKey), display: "T")
        }
    }

    var defaultsKey: String {
        switch self {
        case .quickReply: return "shortcut.quickReply"
        case .scrollCapture: return "shortcut.scrollCapture"
        case .threadPicker: return "shortcut.threadPicker"
        }
    }

    var title: String {
        switch self {
        case .quickReply: return "Quick Reply"
        case .scrollCapture: return tr("Chụp cuộn", "Scroll capture")
        case .threadPicker: return tr("Normal mode (chọn thread)", "Normal mode (pick thread)")
        }
    }
}

/// Registers the global hotkeys via Carbon (no Accessibility permission needed).
final class HotkeyService {
    static let shared = HotkeyService()

    private var handlers: [HotkeyAction: () -> Void] = [:]
    private var refs: [HotkeyAction: EventHotKeyRef] = [:]
    private var handlerInstalled = false

    func setHandler(_ action: HotkeyAction, _ handler: @escaping () -> Void) { handlers[action] = handler }

    func shortcut(for action: HotkeyAction) -> Shortcut {
        if let d = UserDefaults.standard.data(forKey: action.defaultsKey),
           let s = try? JSONDecoder().decode(Shortcut.self, from: d) { return s }
        return action.defaultShortcut
    }

    /// Persist + register. Returns false (and restores the previous one) if the combo is taken.
    @discardableResult
    func set(_ shortcut: Shortcut, for action: HotkeyAction) -> Bool {
        let old = self.shortcut(for: action)
        if register(action, shortcut) {
            UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: action.defaultsKey)
            NotificationCenter.default.post(name: .shortcutChanged, object: nil)
            return true
        }
        _ = register(action, old)
        return false
    }

    func reset(_ action: HotkeyAction) {
        UserDefaults.standard.removeObject(forKey: action.defaultsKey)
        _ = register(action, action.defaultShortcut)
        NotificationCenter.default.post(name: .shortcutChanged, object: nil)
    }

    func registerAll() -> [HotkeyAction] {
        HotkeyAction.allCases.filter { !register($0, shortcut(for: $0)) }   // returns the ones that failed
    }

    @discardableResult
    private func register(_ action: HotkeyAction, _ shortcut: Shortcut) -> Bool {
        if let ref = refs[action] { UnregisterEventHotKey(ref); refs[action] = nil }
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x53505259), id: action.rawValue)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[action] = ref; return true }
        return false
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async {
                if let action = HotkeyAction(rawValue: hk.id) { HotkeyService.shared.handlers[action]?() }
            }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }
}

/// Readable key names by virtual key code (control-modified keys report control characters otherwise).
enum KeyNames {
    private static let table: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space",
        50: "`", 51: "⌫", 53: "⎋", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    static func name(keyCode: UInt16, fallback: String?) -> String {
        if let n = table[keyCode] { return n }
        if let f = fallback?.uppercased(), let c = f.unicodeScalars.first, c.value >= 32 { return f }
        return "Key\(keyCode)"
    }
}

extension Notification.Name {
    static let shortcutChanged = Notification.Name("SnapReplyShortcutChanged")
}
