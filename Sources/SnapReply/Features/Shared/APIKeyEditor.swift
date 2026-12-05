import SwiftUI

/// OpenAI API key field: eye to show/hide, ✕ to clear, auto-saves a moment after typing/pasting, plus a connection test.
/// Used by Settings and the first-run guide.
struct APIKeyEditor: View {
    /// Called with `true` when a key is saved and `false` when it is removed.
    var onChange: (Bool) -> Void = { _ in }

    @State private var keyText = ""
    @State private var lastSaved = ""
    @State private var showKey = false
    @State private var saveTask: Task<Void, Never>?
    @State private var status: (text: String, ok: Bool)?
    @State private var testing = false
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    private var hasKey: Bool { !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Group {
                    if showKey { TextField("sk-…", text: $keyText) } else { SecureField("sk-…", text: $keyText) }
                }
                .textContentType(.password)
                .autocorrectionDisabled()
                if !keyText.isEmpty {
                    Button { keyText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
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
        }
        .onAppear {
            keyText = APIKeyStore.readKey() ?? ""
            lastSaved = keyText
        }
        .onChange(of: keyText) { _, _ in scheduleSave() }
        .onDisappear { saveTask?.cancel(); persist() }
    }

    /// Auto-save shortly after typing/pasting stops; an emptied field removes the key.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { persist() }
        }
    }

    private func persist() {
        let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastSaved else { return }
        if trimmed.isEmpty {
            APIKeyStore.deleteKey()
            lastSaved = ""
            status = (tr("Đã xoá key", "Key removed"), true)
            onChange(false)
        } else if APIKeyStore.saveKey(trimmed) {
            lastSaved = trimmed
            status = (tr("Đã lưu", "Saved"), true)
            onChange(true)
        } else {
            status = (tr("Không lưu được key", "Could not save the key"), false)
        }
    }

    private func test() {
        saveTask?.cancel()
        persist()
        testing = true
        status = nil
        Task {
            do {
                try await OpenAIClient().ping()
                status = (tr("Kết nối OK", "Connection OK"), true)
            } catch {
                status = (error.localizedDescription, false)
            }
            testing = false
        }
    }
}
