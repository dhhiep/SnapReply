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
    var session: TranscriptSession? = nil
    var onDownload: () -> Void = {}
    @ObservedObject private var controller = MeetingsController.shared
    @AppStorage(LiveTranslator.key) private var liveTranslator = LiveTranslator.apple.rawValue
    @AppStorage(LiveTranslator.appleOnlyKey) private var appleOnly = false
    @AppStorage(MeetingFont.key) private var size = MeetingFont.defaultSize
    @AppStorage(MeetingTextColor.key) private var colorRaw = MeetingTextColor.auto.rawValue
    @AppStorage(SpeechQueue.rateKey) private var speakRate = Double(SpeechQueue.defaultRate)
    @AppStorage(SpeechOutput.earlyKey) private var speakEarly = true
    @AppStorage(SpeechQueue.volumeKey) private var speakVolume = 1.0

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
            Divider()
            Text(tr("Tốc độ đọc", "Reading speed")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Image(systemName: "tortoise").foregroundStyle(.secondary)
                Slider(value: $speakRate, in: Double(SpeechQueue.rateRange.lowerBound)...Double(SpeechQueue.rateRange.upperBound))
                    .frame(width: 150)
                Image(systemName: "hare").foregroundStyle(.secondary)
                Text(String(format: "%.1f×", speakRate / 0.5)).monospacedDigit().frame(width: 36)
            }
            Divider()
            Toggle(tr("Chỉ dùng Apple (không gọi OpenAI)", "Apple only (no OpenAI calls)"), isOn: $appleOnly)
                .toggleStyle(.checkbox)
                .help(tr("Nhận dạng, dịch hiển thị và giọng đọc đều chạy trên máy. Cần macOS 26, ngôn ngữ nói cụ thể và gói ngôn ngữ đã tải.",
                         "Recognition, displayed translation and speech all run on this Mac. Needs macOS 26, a fixed spoken language and the downloaded language pack."))
            if appleOnly { appleStatusRow }
            // Apple only never calls OpenAI, so its engine and model pickers would only add clutter
            if !appleOnly {
                Text(tr("Dịch dòng live & giọng đọc bằng", "Live line & speech translated by")).font(.caption).foregroundStyle(.secondary)
                Picker("", selection: $liveTranslator) {
                    ForEach(LiveTranslator.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden().fixedSize()
                if !appleOnly, liveTranslator == LiveTranslator.apple.rawValue { appleStatusRow }
                Text(tr("Model dịch (OpenAI)", "Translation model (OpenAI)")).font(.caption).foregroundStyle(.secondary)
                TranslateModelPicker().fixedSize()
            }
            Text(tr("Âm lượng đọc", "Reading volume")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $speakVolume, in: 0...1).frame(width: 150)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                Text("\(Int((speakVolume * 100).rounded()))%").monospacedDigit().frame(width: 40)
            }
            Toggle(tr("Đọc sớm theo cụm (nhanh hơn)", "Speak early, phrase by phrase (faster)"), isOn: $speakEarly)
                .toggleStyle(.checkbox)
                .help(tr("Dịch và đọc từng cụm khi người ta còn đang nói, như phiên dịch đồng thời. Bản dịch đọc có thể khác chút so với bản dịch hiển thị.",
                         "Translate and read each phrase while the speaker is still talking, like a simultaneous interpreter. The spoken wording can differ slightly from the displayed translation."))
        }
        .padding(14)
    }

    @ViewBuilder private var appleStatusRow: some View {
        switch controller.appleStatus {
        case .ready:
            Label(tr("Gói ngôn ngữ Apple đã cài: dịch trên máy", "Apple language pack installed: translating on this Mac"), systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .needsDownload:
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Chưa có gói ngôn ngữ cho cặp này, đang dùng OpenAI.", "No language pack for this pair yet; using OpenAI.")).font(.caption).foregroundStyle(.orange)
                Button(tr("Tải gói ngôn ngữ…", "Download language pack…"), action: onDownload).controlSize(.small)
            }
        case .unsupported:
            Text(tr("Apple không dịch cặp ngôn ngữ này; dùng OpenAI.", "Apple cannot translate this pair; using OpenAI.")).font(.caption).foregroundStyle(.orange)
        case .notApplicable:
            Text(tr("Cần chọn ngôn ngữ nói cụ thể (không Tự nhận diện) và macOS 26; hiện dùng OpenAI.",
                    "Needs a fixed spoken language (not Auto) and macOS 26; using OpenAI for now."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Compact language menu: shows only the language name, the full list opens on click.
struct LanguageDropdown: View {
    @Binding var selection: String
    var includeAuto = false
    var disabled = false

    private var label: String {
        if selection == "auto" { return tr("Tự nhận diện", "Auto") }
        return OutputLanguage.all.first { $0.code == selection }?.native ?? selection
    }

    var body: some View {
        Menu {
            Picker("", selection: $selection) {
                if includeAuto { Text(tr("Tự nhận diện", "Auto-detect")).tag("auto") }
                ForEach(OutputLanguage.all) { Text($0.display).tag($0.code) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            Text(label).font(.callout)
        }
        .menuStyle(.button).controlSize(.small).fixedSize()
        .disabled(disabled)
    }
}

/// Dropdown for the model that translates live lines and phrases (smaller = faster, usually a little less natural).
struct TranslateModelPicker: View {
    @AppStorage(MeetingsController.translateModelKey) private var model = MeetingsController.defaultTranslateModel
    var label: String = ""

    /// Fast, cheap and not deprecated first (gpt-5.6-luna: first word ~0.6 s in a measurement on 2026-12-08).
    static let suggested = ["gpt-5.6-luna", "gpt-5.4-mini", "gpt-6-luna", "gpt-5.2", "gpt-4.1-mini"]

    private var choices: [String] {
        var list = Self.suggested
        for m in AppSettings.openAIModelList where !list.contains(m) { list.append(m) }
        if !list.contains(model) { list.insert(model, at: 0) }
        return list
    }

    var body: some View {
        Picker(label, selection: $model) {
            ForEach(choices, id: \.self) { m in
                Text(ModelPricing.label(m) + (m == "gpt-5.6-luna" ? "  ·  " + tr("nhanh, rẻ", "fast, cheap") : "")).tag(m)
            }
        }
        .labelsHidden(label.isEmpty)
    }
}

private extension View {
    @ViewBuilder func labelsHidden(_ hide: Bool) -> some View { if hide { self.labelsHidden() } else { self } }
}
