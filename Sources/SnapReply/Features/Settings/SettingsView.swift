import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue
    @AppStorage(AppSettings.modelKey) private var model = AppSettings.defaultModel
    @AppStorage(AppSettings.sendImageKey) private var sendImage = true
    @AppStorage(AppSettings.explainModeKey) private var explainMode = ExplainMode.gist.rawValue
    @AppStorage(AppSettings.imageRetentionKey) private var retentionDays = 30
    @AppStorage(OutputLanguage.explainKey) private var explainCode = OutputLanguage.vietnamese.code
    @AppStorage(OutputLanguage.replyKey) private var replyCode = OutputLanguage.englishLanguage.code
    @AppStorage(ReplyStyle.optionCountKey) private var optionCount = 2
    @AppStorage(ReplyStyle.lengthKey) private var replyLength = ReplyLength.short.rawValue
    @AppStorage(ReplyStyle.toneKey) private var replyTone = ReplyTone.gentle.rawValue
    @AppStorage(ReplyStyle.noteKey) private var replyNote = ""
    @AppStorage(TranscriptionEngineID.key) private var sttEngine = TranscriptionEngineID.openai.rawValue
    @AppStorage(LiveTranslator.key) private var liveTranslator = LiveTranslator.apple.rawValue
    @AppStorage(LiveTranslator.appleOnlyKey) private var appleOnly = false
    @AppStorage(TranscriptionEngineID.modelKey) private var sttModel = TranscriptionEngineID.defaultModel

    @State private var usage: [ProviderID: UsageTotals] = [:]
    @State private var scoutFolders = AppSettings.scoutFolders
    @State private var hasKey = APIKeyStore.readKey() != nil
    @State private var models: [String] = ModelCatalog.fallback
    @State private var loadingModels = false
    @State private var status: (text: String, ok: Bool)?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            apiSection
            captureSection
            contentLanguageSection
            replyStyleSection
            meetingSection
            scoutSection
            usageSection
            generalSection
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 1120)
        .onAppear {
            refreshUsage()
            hasKey = APIKeyStore.readKey() != nil
            if hasKey { loadModels() }
        }
    }

    // MARK: Sections

    private var meetingSection: some View {
        Section(tr("Ghi âm & dịch (âm thanh hệ thống)", "Audio sessions (system audio)")) {
            Picker(tr("Nhận dạng giọng nói", "Speech recognition"), selection: $sttEngine) {
                ForEach(TranscriptionEngineID.allCases, id: \.rawValue) { e in
                    Text(e.title).tag(e.rawValue)
                        .disabled(e == .apple && !TranscriptionEngineID.appleAvailable)
                }
            }
            if sttEngine != TranscriptionEngineID.apple.rawValue {
                TextField(tr("Model nhận dạng OpenAI", "OpenAI transcription model"), text: $sttModel)
                    .textFieldStyle(.roundedBorder)
                Text(tr("Âm thanh được cắt theo quãng nghỉ và gửi lên OpenAI (gpt-4o-transcribe hoặc gpt-4o-mini-transcribe). Có tính phí theo phút.",
                        "Audio is cut at pauses and sent to OpenAI (gpt-4o-transcribe or gpt-4o-mini-transcribe). Billed per minute."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("Chạy trên máy, không gửi âm thanh đi. Phải chọn ngôn ngữ nói cụ thể cho từng phiên; lần đầu mỗi ngôn ngữ sẽ tải model.",
                        "Runs on this Mac; audio never leaves it. Pick a fixed spoken language per session; each language downloads a model once."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(tr("Chỉ dùng Apple (không gọi OpenAI)", "Apple only (no OpenAI calls)"), isOn: $appleOnly)
            Text(tr("Nhận dạng giọng nói, dịch hiển thị và giọng đọc đều trên máy; không cần API key cho phần này. Cần macOS 26, chọn ngôn ngữ nói cụ thể và tải gói ngôn ngữ (nút bánh răng trong phiên). Tóm tắt vẫn dùng provider bạn chọn khi bấm.",
                    "Speech recognition, displayed translation and speech all run on this Mac; no API key needed for this part. Needs macOS 26, a fixed spoken language and the downloaded language pack (gear button in a session). Summaries still use the provider you pick when you press Summarize."))
                .font(.caption).foregroundStyle(.secondary)
            Picker(tr("Dịch dòng live & giọng đọc", "Live line & speech translation"), selection: $liveTranslator) {
                ForEach(LiveTranslator.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            TranslateModelPicker(label: tr("Model dịch (OpenAI)", "Translation model (OpenAI)"))
            Text(tr("Bản dịch dùng ngôn ngữ giải thích ở mục Content languages; dịch streaming ngay cả khi người ta còn đang nói.",
                    "Translation uses the explain language from Content languages and streams even while people are still speaking."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var apiSection: some View {
        Section("OpenAI API key") {
            APIKeyEditor { saved in
                hasKey = saved
                if saved { loadModels() }
            }
            HStack {
                Picker("Model", selection: $model) {
                    ForEach(modelChoices, id: \.self) { Text(ModelPricing.label($0)).tag($0) }
                }
                Button { loadModels() } label: {
                    if loadingModels { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                }
                .buttonStyle(.borderless)
                .disabled(!hasKey || loadingModels)
                .help(tr("Tải danh sách model từ OpenAI", "Load the model list from OpenAI"))
            }
            Text(tr("Mặc định \(AppSettings.defaultModel). Model cần hỗ trợ ảnh. Bấm ⟳ để lấy danh sách theo key của bạn.",
                    "Default \(AppSettings.defaultModel). The model must support images. Press ⟳ to list the models your key can use."))
                .font(.caption).foregroundStyle(.secondary)
            Text(ModelPricing.footnote).font(.caption).foregroundStyle(.secondary)
            if let status { Text(status.text).font(.caption).foregroundStyle(status.ok ? .green : .red) }
        }
    }

    private var captureSection: some View {
        Section("Quick Reply") {
            ForEach(HotkeyAction.allCases, id: \.self) { action in
                LabeledContent(action.title) { ShortcutRecorderView(action: action) }
            }
            Picker(tr("Hiển thị", "Display"), selection: $explainMode) {
                Text(tr("Ý chính (ngắn)", "Gist (short)")).tag(ExplainMode.gist.rawValue)
                Text(tr("Dịch đầy đủ", "Full translation")).tag(ExplainMode.full.rawValue)
            }
            .pickerStyle(.segmented)
            Toggle(tr("Gửi ảnh chụp lên AI để đọc", "Send the screenshot to the AI to read"), isOn: $sendImage)
            Text(sendImage
                 ? tr("Hiểu bố cục và người nói tốt hơn. Ảnh được gửi tới OpenAI.",
                      "Understands layout and speakers better. The image is sent to OpenAI.")
                 : tr("Chỉ gửi chữ đọc bằng Apple Vision. Ảnh không rời khỏi máy.",
                      "Only text read by Apple Vision is sent. The image never leaves this Mac."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var contentLanguageSection: some View {
        Section(tr("Ngôn ngữ nội dung", "Content languages")) {
            Picker(tr("Giải thích / dịch bằng", "Explain / translate in"), selection: $explainCode) {
                ForEach(OutputLanguage.all) { Text($0.display).tag($0.code) }
            }
            Picker(tr("Viết câu trả lời bằng", "Write replies in"), selection: $replyCode) {
                ForEach(OutputLanguage.all) { Text($0.display).tag($0.code) }
            }
            Text(tr("Ví dụ: chọn Giải thích = 日本語 và Trả lời = English thì phần Ý chính, bản dịch, chat, tóm tắt hiện bằng tiếng Nhật; câu trả lời viết bằng tiếng Anh để bạn copy, kèm dòng nhỏ tiếng Nhật giải thích câu đó nói gì. Ý bạn muốn trả lời có thể gõ bằng bất kỳ ngôn ngữ nào. Đây khác với ngôn ngữ giao diện app (mục Chung).",
                    "Example: set Explain = 日本語 and Replies = English: the gist, translation, chat and summaries appear in Japanese; replies are written in English for you to copy, with a small Japanese line explaining what each says. Your own idea can be typed in any language. This is separate from the app's interface language (General)."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var replyStyleSection: some View {
        Section(tr("Kiểu trả lời", "Reply style")) {
            Picker(tr("Số câu gợi ý", "Options per draft"), selection: $optionCount) {
                Text("1").tag(1); Text("2").tag(2); Text("3").tag(3)
            }
            .pickerStyle(.segmented)
            Picker(tr("Độ dài", "Length"), selection: $replyLength) {
                Text(tr("Ngắn (1–3 câu)", "Short (1–3 sentences)")).tag(ReplyLength.short.rawValue)
                Text(tr("Vừa (3–5 câu)", "Medium (3–5 sentences)")).tag(ReplyLength.medium.rawValue)
            }
            Picker(tr("Giọng", "Tone"), selection: $replyTone) {
                Text(tr("Lịch sự, nhẹ nhàng", "Polite and gentle")).tag(ReplyTone.gentle.rawValue)
                Text(tr("Thân mật", "Friendly and casual")).tag(ReplyTone.casual.rawValue)
                Text(tr("Trang trọng", "Formal")).tag(ReplyTone.formal.rawValue)
            }
            TextField(tr("Ghi chú về giọng văn của bạn (tuỳ chọn)", "Notes about your own writing style (optional)"),
                      text: $replyNote, axis: .vertical)
                .lineLimit(1...3)
            Text(tr("Ví dụ: “Tôi hay kết thúc bằng Thanks!”, “Không dùng dấu chấm than”. Áp dụng cho các lần soạn trả lời tiếp theo.",
                    "e.g. “I often end with Thanks!”, “No exclamation marks”. Applies to the next drafts."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var scoutSection: some View {
        Section("Scout (/scout)") {
            if scoutFolders.isEmpty {
                Text(tr("Chưa có thư mục. Thêm thư mục code, rồi gắn vào từng thread bằng nút Scout.", "No folders yet. Add code folders, then attach them to threads with the Scout button."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(scoutFolders, id: \.self) { path in
                HStack {
                    Image(systemName: "folder")
                    Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { scoutFolders.removeAll { $0 == path }; AppSettings.scoutFolders = scoutFolders } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help(tr("Bỏ khỏi danh sách", "Remove from the list"))
                }
            }
            Button(tr("Thêm thư mục…", "Add folder…")) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = true
                panel.begin { resp in
                    guard resp == .OK else { return }
                    for u in panel.urls where !scoutFolders.contains(u.path) { scoutFolders.append(u.path) }
                    AppSettings.scoutFolders = scoutFolders
                }
            }
            Text(tr("Chỉ đọc: AI không sửa file, không chạy lệnh. Với Claude Code, file bí mật (.env, *.pem, *.key, credentials, ~/.ssh…) bị chặn bằng luật; với Codex chỉ có sandbox chỉ-đọc và lời dặn, nên đừng gắn thư mục chứa bí mật.",
                    "Read-only: the AI cannot edit files or run commands. With Claude Code, secret files (.env, *.pem, *.key, credentials, ~/.ssh…) are blocked by rule; with Codex there is only the read-only sandbox plus an instruction, so avoid attaching folders that hold secrets."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var usageSection: some View {
        Section(tr("Mức dùng tháng này", "Usage this month")) {
            ForEach(ProviderID.allCases, id: \.rawValue) { p in
                let u = usage[p] ?? UsageTotals()
                LabeledContent(p.title) {
                    Text(usageText(p, u)).font(.callout.monospacedDigit()).foregroundStyle(u.calls == 0 ? .secondary : .primary)
                }
            }
            Text(tr("Chỉ tính các lần gọi từ app này. OpenAI API là tiền thật theo token (xem đơn giá model của bạn). Claude Code hiện số quy đổi theo giá niêm yết, không phải số tiền bạn trả với gói. Codex chỉ đếm số lần.",
                    "Counts calls made by this app only. OpenAI API is billed per token (see your model's pricing). Claude Code shows a list-price equivalent, not what your plan charges. Codex counts calls only."))
                .font(.caption).foregroundStyle(.secondary)
            Button(tr("Đặt lại số liệu", "Reset counters")) { UsageTracker.shared.reset(); refreshUsage() }
        }
    }

    private func usageText(_ p: ProviderID, _ u: UsageTotals) -> String {
        guard u.calls > 0 else { return tr("chưa dùng", "not used") }
        let calls = tr("\(u.calls) lần", "\(u.calls) calls")
        switch p {
        case .codex: return calls
        case .openai: return "\(calls) · \(UsageTracker.compact(u.inputTokens)) in / \(UsageTracker.compact(u.outputTokens)) out"
        case .claude: return "\(calls) · \(UsageTracker.compact(u.inputTokens)) in / \(UsageTracker.compact(u.outputTokens)) out · ≈ $" + String(format: "%.2f", u.costUSD)
        }
    }

    private func refreshUsage() {
        usage = Dictionary(uniqueKeysWithValues: ProviderID.allCases.map { ($0, UsageTracker.shared.totals(for: $0)) })
    }

    private var generalSection: some View {
        Section(tr("Chung", "General")) {
            Picker(tr("Ngôn ngữ / Language", "Language / Ngôn ngữ"), selection: $language) {
                ForEach(AppLanguage.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
            }
            .onChange(of: language) { _, _ in NotificationCenter.default.post(name: .languageChanged, object: nil) }
            Toggle(tr("Mở khi đăng nhập máy", "Open at login"), isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
            Picker(tr("Giữ ảnh trong thread", "Keep thread images"), selection: $retentionDays) {
                Text(tr("7 ngày", "7 days")).tag(7)
                Text(tr("30 ngày", "30 days")).tag(30)
                Text(tr("90 ngày", "90 days")).tag(90)
                Text(tr("Mãi mãi", "Forever")).tag(0)
            }
            Text(tr("Hết hạn chỉ xoá ảnh, chữ vẫn được giữ.", "Expiry only deletes images; text is kept."))
                .font(.caption).foregroundStyle(.secondary)
            Button(tr("Xoá lịch sử gần đây (10 bản)", "Clear recent history (10 items)")) { RecentStore.shared.clear() }
        }
    }

    // MARK: Actions

    /// Always contains the currently selected model so the Picker never shows blank.
    private var modelChoices: [String] { models.contains(model) ? models : [model] + models }

    private func loadModels() {
        loadingModels = true
        Task {
            if let list = try? await OpenAIClient().listModels(), !list.isEmpty { models = list; AppSettings.openAIModelList = list }
            else { status = (tr("Không tải được danh sách model, dùng danh sách mặc định",
                                "Could not load the model list, using the default list"), false) }
            loadingModels = false
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            status = (tr("Không đổi được: ", "Could not change: ") + error.localizedDescription, false)
        }
    }
}
