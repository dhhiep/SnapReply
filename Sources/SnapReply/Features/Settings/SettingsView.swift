import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue
    @AppStorage(AppSettings.modelKey) private var model = AppSettings.defaultModel
    @AppStorage(AppSettings.sendImageKey) private var sendImage = true
    @AppStorage(AppSettings.explainModeKey) private var explainMode = ExplainMode.gist.rawValue
    @AppStorage(AppSettings.imageRetentionKey) private var retentionDays = 30
    @AppStorage(ReplyStyle.optionCountKey) private var optionCount = 2
    @AppStorage(ReplyStyle.lengthKey) private var replyLength = ReplyLength.short.rawValue
    @AppStorage(ReplyStyle.toneKey) private var replyTone = ReplyTone.gentle.rawValue
    @AppStorage(ReplyStyle.noteKey) private var replyNote = ""

    @State private var scoutFolders = AppSettings.scoutFolders
    @State private var keyText = ""            // mirrors the saved key; edits auto-save
    @State private var lastSavedKey = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var showKey = false
    @State private var models: [String] = ModelCatalog.fallback
    @State private var loadingModels = false
    @State private var status: (text: String, ok: Bool)?
    @State private var testing = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            apiSection
            captureSection
            replyStyleSection
            scoutSection
            generalSection
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 860)
        .onAppear {
            keyText = APIKeyStore.readKey() ?? ""
            lastSavedKey = keyText
            if hasKey { loadModels() }
        }
        .onChange(of: keyText) { _, _ in scheduleSave() }
        .onDisappear { flushSave() }
    }

    // MARK: Sections

    private var apiSection: some View {
        Section("OpenAI API key") {
            HStack {
                Group {
                    if showKey { TextField("sk-…", text: $keyText) }
                    else { SecureField("sk-…", text: $keyText) }
                }
                .textContentType(.password)
                .autocorrectionDisabled()
                if !keyText.isEmpty {
                    Button { keyText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(tr("Xoá key", "Clear key"))
                }
                Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }
                    .buttonStyle(.borderless)
                    .help(showKey ? tr("Ẩn key", "Hide key") : tr("Hiện key", "Show key"))
            }
            HStack {
                Button(testing ? tr("Đang thử…", "Testing…") : tr("Thử kết nối", "Test connection")) { test() }
                    .disabled(!hasKey || testing)
                if let status { Text(status.text).font(.caption).foregroundStyle(status.ok ? .green : .red) }
            }
            HStack {
                Picker("Model", selection: $model) {
                    ForEach(modelChoices, id: \.self) { Text($0).tag($0) }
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

    private var hasKey: Bool { !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func loadModels() {
        loadingModels = true
        Task {
            if let list = try? await OpenAIClient().listModels(), !list.isEmpty { models = list; AppSettings.openAIModelList = list }
            else { status = (tr("Không tải được danh sách model, dùng danh sách mặc định",
                                "Could not load the model list, using the default list"), false) }
            loadingModels = false
        }
    }

    /// Auto-save shortly after typing/pasting stops; an emptied field removes the key.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { persistKey(reloadModels: true) }
        }
    }

    private func flushSave() {
        saveTask?.cancel()
        persistKey(reloadModels: false)
    }

    private func persistKey(reloadModels: Bool) {
        let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastSavedKey else { return }
        if trimmed.isEmpty {
            APIKeyStore.deleteKey()
            lastSavedKey = ""
            status = (tr("Đã xoá key", "Key removed"), true)
        } else if APIKeyStore.saveKey(trimmed) {
            lastSavedKey = trimmed
            status = (tr("Đã lưu", "Saved"), true)
            if reloadModels { loadModels() }
        } else {
            status = (tr("Không lưu được key", "Could not save the key"), false)
        }
    }

    private func test() {
        flushSave()
        testing = true
        status = nil
        let m = model
        Task {
            do {
                try await OpenAIClient(model: m.trimmingCharacters(in: .whitespaces).isEmpty ? AppSettings.defaultModel : m).ping()
                status = (tr("Kết nối OK", "Connection OK"), true)
            } catch {
                status = (error.localizedDescription, false)
            }
            testing = false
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
