import SwiftUI

/// What the transcript shows for each line.
enum MeetingViewMode: String, CaseIterable {
    case both, source, translation

    static let key = "meetingViewMode"

    var title: String {
        switch self {
        case .both: return tr("Cả hai", "Both")
        case .source: return tr("Bản gốc", "Original")
        case .translation: return tr("Bản dịch", "Translation")
        }
    }
    var showsSource: Bool { self != .translation }
    var showsTranslation: Bool { self != .source }
}

/// Text colour choices for the transcript (`auto` follows the system appearance).
enum MeetingTextColor: String, CaseIterable {
    case auto, white, yellow, cyan

    static let key = "meetingTextColor"

    var color: Color {
        switch self {
        case .auto: return .primary
        case .white: return .white
        case .yellow: return Color(red: 1, green: 0.82, blue: 0.2)
        case .cyan: return Color(red: 0.35, green: 0.85, blue: 1)
        }
    }
}

enum MeetingFont {
    static let key = "meetingFontSize"
    static let range = 11...48
    static let defaultSize = 15
}

/// Popover with the font size stepper and colour dots.
struct MeetingAppearancePopover: View {
    @AppStorage(MeetingFont.key) private var size = MeetingFont.defaultSize
    @AppStorage(MeetingTextColor.key) private var colorRaw = MeetingTextColor.auto.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Hiển thị", "Display")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Button { size = max(MeetingFont.range.lowerBound, size - 1) } label: { Text("A−").frame(width: 30) }
                    Text("\(size)").monospacedDigit().frame(width: 28)
                    Button { size = min(MeetingFont.range.upperBound, size + 1) } label: { Text("A+").frame(width: 30) }
                }
                HStack(spacing: 8) {
                    ForEach(MeetingTextColor.allCases, id: \.rawValue) { c in
                        Button { colorRaw = c.rawValue } label: {
                            ZStack {
                                Circle().fill(c == .auto ? Color.gray.opacity(0.35) : c.color).frame(width: 22, height: 22)
                                if c == .auto { Text("A").font(.caption.bold()).foregroundStyle(.primary) }
                                if colorRaw == c.rawValue {
                                    Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 28, height: 28)
                                }
                            }
                            .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .help(c == .auto ? tr("Tự động", "Automatic") : c.rawValue.capitalized)
                    }
                }
            }
        }
        .padding(14)
    }
}
