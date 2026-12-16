import AppKit
import ImageIO
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ThreadDetailView: View {
    let thread: ChatThread
    var onRename: () -> Void

    @ObservedObject private var controller = ThreadsController.shared
    @State private var idea = ""
    @State private var slashIndex = 0
    @FocusState private var ideaFocused: Bool

    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            timeline
            Divider()
            composer
        }
        .onAppear { ideaFocused = true }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text(thread.title).font(.headline).lineLimit(1)
                .onTapGesture(count: 2, perform: onRename)
            Button(action: onRename) { Image(systemName: "pencil") }
                .buttonStyle(.borderless).help(tr("Đổi tên", "Rename"))
            Spacer()
            scoutMenu
            Button { controller.summarize(thread) } label: { Label(tr("Tóm tắt", "Summarize"), systemImage: "text.alignleft") }
                .disabled(controller.draftState[thread.id] == .loading)
                .help(tr("Tóm tắt thread: ý chính, việc cần làm, câu đang chờ trả lời", "Summarize: key points, to-dos, questions waiting for your reply"))
            Menu {
                Button(tr("Xuất ra file Markdown…", "Export to a Markdown file…")) { exportMarkdown() }
                Button(tr("Copy Markdown", "Copy Markdown")) { ClipboardService.copy(ThreadMarkdownExporter.markdown(for: thread)) }
            } label: { Image(systemName: "square.and.arrow.up") }
            .menuStyle(.borderlessButton).fixedSize()
            .help(tr("Xuất thread", "Export thread"))
            Menu {
                Button(tr("Chụp thêm", "Capture")) { controller.onCaptureRequest?(thread, false) }
                Button(tr("Chụp cuộn thêm", "Scroll capture")) { controller.onCaptureRequest?(thread, true) }
            } label: { Label(tr("Chụp thêm", "Capture"), systemImage: "camera.viewfinder") }
            .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    // MARK: Scout folders

    /// Choose which of the shared code folders this thread's /scout may read.
    private var scoutMenu: some View {
        Menu {
            let all = Array(Set(AppSettings.scoutFolders + thread.scoutFolders)).sorted()
            ForEach(all, id: \.self) { path in
                Toggle(isOn: Binding(
                    get: { thread.scoutFolders.contains(path) },
                    set: { controller.setScoutFolder(path, attached: $0, on: thread) }
                )) { Text((path as NSString).lastPathComponent + "  —  " + (path as NSString).abbreviatingWithTildeInPath) }
            }
            if !all.isEmpty { Divider() }
            Button(tr("Thêm thư mục code…", "Add a code folder…")) { addFolder() }
        } label: {
            Label(thread.scoutFolders.isEmpty ? "Scout" : "Scout (\(thread.scoutFolders.count))", systemImage: "folder.badge.gearshape")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(tr("Gắn thư mục code để hỏi AI bằng /scout (chỉ đọc)", "Attach code folders for /scout questions (read-only)"))
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = tr("Gắn thư mục", "Attach folder")
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            if !AppSettings.scoutFolders.contains(url.path) { AppSettings.scoutFolders += [url.path] }
            controller.setScoutFolder(url.path, attached: true, on: thread)
        }
    }

    // MARK: Timeline

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(thread.sortedMessages) { m in
                        Group {
                            switch m.kind {
                            case .capture: CaptureRow(message: m)
                            case .reply: ReplyRow(message: m)
                            case .chatUser, .chatAssistant: ChatBubble(message: m)
                            case .summary: SummaryRow(message: m)
                            case .polish: PolishRow(message: m)
                            case .scout: ScoutRow(message: m)
                            }
                        }
                        .modifier(PinMenu(message: m))
                    }
                    if thread.messages.isEmpty {
                        Text(tr("Chưa có gì. Bấm “Chụp thêm” hoặc dùng phím tắt Normal mode.", "Nothing yet. Press “Capture” or use the Normal mode shortcut."))
                            .foregroundStyle(.secondary)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
            }
            .onChange(of: thread.messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom") } }
            .onChange(of: controller.live.values.map(\.explanation.count).reduce(0, +)) { _, _ in proxy.scrollTo("bottom") }
            .onAppear { proxy.scrollTo("bottom") }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch controller.draftState[thread.id] ?? .idle {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(controller.scouting.contains(thread.id) ? tr("Đang đọc code…", "Reading the code…") : tr("Đang xử lý…", "Working…"))
                        .foregroundStyle(.secondary)
                    if controller.scouting.contains(thread.id) {
                        Button(tr("Dừng", "Stop")) { controller.stopScout(thread) }.controlSize(.small)
                    }
                }
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            default:
                EmptyView()
            }
            HStack(spacing: 8) {
                ProviderPickerRow()
                LanguageMenu()
                Spacer()
                Text(tr("Mặc định: soạn trả lời · gõ / để xem lệnh (/chat, /polish, /scout)", "Default: draft replies · type / for commands (/chat, /polish, /scout)"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !slashSuggestions.isEmpty { slashList }
            HStack {
                TextField(tr("Gõ ý bạn muốn nói để AI soạn trả lời… (gõ / để xem lệnh)", "Type what you want to say and the AI drafts replies… (type / for commands)"), text: $idea, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .focused($ideaFocused)
                    .onSubmit { send() }
                    .onChange(of: idea) { _, _ in slashIndex = 0 }
                    .onKeyPress(.downArrow) { moveSlash(1) }
                    .onKeyPress(.upArrow) { moveSlash(-1) }
                    .onKeyPress(.tab) { completeSlash() }
                    .onKeyPress(.return) { completeSlash() }
                    .onKeyPress(.escape) {
                        if slashSuggestions.isEmpty { return .ignored }
                        idea = ""
                        return .handled
                    }
                Button(tr("Gửi", "Send"), action: send)
                    .disabled(idea.trimmingCharacters(in: .whitespaces).isEmpty || controller.draftState[thread.id] == .loading)
            }
        }
        .padding(12)
    }

    private func exportMarkdown() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ThreadMarkdownExporter.fileName(for: thread)
        if let t = UTType(filenameExtension: "md") { panel.allowedContentTypes = [t] }
        panel.canCreateDirectories = true
        let text = ThreadMarkdownExporter.markdown(for: thread)
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Slash command suggestions

    private var slashSuggestions: [SlashCommand] { SlashCommand.suggestions(for: idea) }

    private var slashList: some View {
        SlashSuggestionList(commands: slashSuggestions, selected: slashIndex) { cmd in
            idea = cmd.name + " "
            ideaFocused = true
        }
    }

    /// Up/Down move the highlight while suggestions are showing.
    private func moveSlash(_ delta: Int) -> KeyPress.Result {
        let n = slashSuggestions.count
        guard n > 0 else { return .ignored }
        slashIndex = (min(slashIndex, n - 1) + delta + n) % n
        return .handled
    }

    /// Tab or Return completes the highlighted command instead of sending.
    private func completeSlash() -> KeyPress.Result {
        let list = slashSuggestions
        guard !list.isEmpty else { return .ignored }
        idea = list[min(slashIndex, list.count - 1)].name + " "
        return .handled
    }

    private func send() {
        let text = idea
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        controller.send(text, in: thread)
        idea = ""
    }
}

// MARK: - Rows

private struct CaptureRow: View {
    let message: ChatMessage
    @ObservedObject private var controller = ThreadsController.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Thumbnail(relativePath: message.imageFile)
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var content: some View {
        let live = controller.live[message.id]
        let text = live?.explanation ?? message.explanation
        let notes = live?.notes ?? message.notes
        if case .failed(let err)? = live?.state {
            Label(err, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            Button(tr("Thử lại", "Retry")) { controller.runExplain(message) }
        } else if text.isEmpty && live != nil {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Đang đọc…", "Reading…")).foregroundStyle(.secondary) }
        } else {
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            ForEach(notes, id: \.self) { n in
                Text("💡 " + n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ReplyRow: View {
    let message: ChatMessage
    @ObservedObject private var controller = ThreadsController.shared
    @State private var customIndex: Int?
    @State private var customText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("✍️ " + message.idea).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !message.viaLabel.isEmpty {
                Text("via " + message.viaLabel).font(.caption2).foregroundStyle(.tertiary)
            }
            ForEach(Array(message.options.enumerated()), id: \.offset) { i, opt in
                card(i, opt)
            }
        }
        .padding(.leading, 40)
        .alert(tr("Viết lại theo ý bạn", "Rewrite your way"), isPresented: Binding(get: { customIndex != nil }, set: { if !$0 { customIndex = nil } })) {
            TextField(tr("Ví dụ: nhắc deadline thứ Sáu", "e.g. mention the Friday deadline"), text: $customText)
            Button(tr("Viết lại", "Rewrite")) {
                if let i = customIndex, !customText.trimmingCharacters(in: .whitespaces).isEmpty {
                    controller.rewrite(message, index: i, instruction: customText)
                }
                customIndex = nil
            }
            Button(tr("Huỷ", "Cancel"), role: .cancel) { customIndex = nil }
        }
    }

    private func rewriteMenu(_ i: Int) -> some View {
        Menu {
            Button(tr("Ngắn hơn", "Shorter")) { controller.rewrite(message, index: i, instruction: "Make it shorter.") }
            Button(tr("Lịch sự hơn", "More polite")) { controller.rewrite(message, index: i, instruction: "Make it more polite and gentle.") }
            Button(tr("Thân mật hơn", "More casual")) { controller.rewrite(message, index: i, instruction: "Make it more casual and friendly.") }
            Button(tr("Đơn giản hơn", "Simpler")) { controller.rewrite(message, index: i, instruction: "Use simpler words and shorter sentences.") }
            Divider()
            Button(tr("Theo ý bạn…", "Custom…")) { customText = ""; customIndex = i }
        } label: { Image(systemName: "wand.and.stars") }
        .menuStyle(.borderlessButton).fixedSize()
        .help(tr("Viết lại câu này", "Rewrite this option"))
    }

    private func card(_ i: Int, _ opt: ReplyOption) -> some View {
        let chosen = message.sent && message.chosenIndex == i
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(opt.textEn).font(.body.weight(.medium)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if chosen {
                    Button(tr("✓ Đã gửi", "✓ Sent")) { controller.toggleSent(message) }
                        .controlSize(.small).help(tr("Bấm để bỏ đánh dấu đã gửi", "Click to unmark as sent"))
                        .fixedSize()
                } else {
                    Button(tr("Copy", "Copy")) { controller.copy(message, i) }.controlSize(.small).fixedSize()
                }
                rewriteMenu(i)
            }
            Text(opt.backTranslationVi).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(chosen ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ChatBubble: View {
    let message: ChatMessage

    var body: some View {
        let mine = message.kind == .chatUser
        HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 4) {
                // the AI's answers use markdown (**bold**, `code`, lists): render it; my own text stays literal
                (mine ? Text(message.content) : markdownText(message.content)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !mine && !message.viaLabel.isEmpty {
                    Text("via " + message.viaLabel).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(10)
            .background(mine ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            if !mine { Spacer(minLength: 60) }
        }
    }
}

private func markdownText(_ s: String) -> Text { Text(ChatMarkdown.attributed(s)) }

private struct SummaryRow: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(tr("Tóm tắt thread", "Thread summary"), systemImage: "text.alignleft").font(.caption).foregroundStyle(.secondary)
            markdownText(message.content).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                if !message.viaLabel.isEmpty { Text("via " + message.viaLabel).font(.caption2).foregroundStyle(.tertiary) }
                Spacer()
                Button(tr("Copy", "Copy")) { ClipboardService.copy(message.content) }.controlSize(.small)
            }
        }
        .padding(12)
        .background(Color.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.yellow.opacity(0.25)))
    }
}

private struct PolishRow: View {
    let message: ChatMessage
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(tr("Câu đã sửa", "Polished text"), systemImage: "pencil.and.outline").font(.caption).foregroundStyle(.secondary)
            Text(message.idea).font(.callout).foregroundStyle(.secondary).strikethrough(true, color: .secondary.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
            if let o = message.options.first {
                HStack(alignment: .top) {
                    Text(o.textEn).font(.body.weight(.medium)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(copied ? tr("✓ Đã copy", "✓ Copied") : tr("Copy", "Copy")) { ClipboardService.copy(o.textEn); copied = true }
                        .controlSize(.small).fixedSize()
                }
                if !o.backTranslationVi.isEmpty {
                    Text(o.backTranslationVi).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(message.notes, id: \.self) { n in
                Text("💡 " + n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !message.viaLabel.isEmpty { Text("via " + message.viaLabel).font(.caption2).foregroundStyle(.tertiary) }
        }
        .padding(12)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ScoutRow: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(tr("Scout code", "Code scout") + (message.notes.isEmpty ? "" : " · " + message.notes.joined(separator: ", ")),
                  systemImage: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
            Text("🔎 " + message.idea).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            markdownText(message.content).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                if !message.viaLabel.isEmpty { Text("via " + message.viaLabel).font(.caption2).foregroundStyle(.tertiary) }
                Text(tr("chỉ đọc", "read-only")).font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button(tr("Copy", "Copy")) { ClipboardService.copy(message.content) }.controlSize(.small)
            }
        }
        .padding(12)
        .background(Color.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.blue.opacity(0.22)))
    }
}

/// Right-click → pin a message so it always stays in the AI context.
private struct PinMenu: ViewModifier {
    let message: ChatMessage

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if message.kind != .polish {
                    Button(message.pinned ? tr("Bỏ ghim", "Unpin") : tr("Ghim vào ngữ cảnh", "Pin to context")) {
                        ThreadsController.shared.togglePin(message)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if message.pinned { Text("📌").font(.caption).padding(4) }
            }
    }
}

/// Small preview of a stored capture; click opens the full image.
private struct Thumbnail: View {
    let relativePath: String?
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .onTapGesture { if let u = ThreadStore.shared.imageURL(relativePath) { NSWorkspace.shared.open(u) } }
                    .help(tr("Mở ảnh gốc", "Open the original image"))
            } else if relativePath != nil && ThreadStore.shared.imageURL(relativePath) == nil {
                VStack { Image(systemName: "photo.badge.exclamationmark"); Text(tr("Ảnh đã xoá", "Image removed")).font(.caption2) }
                    .foregroundStyle(.secondary)
            } else if relativePath == nil {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 130, height: 110)
        .task(id: relativePath) {
            guard let url = ThreadStore.shared.imageURL(relativePath) else { return }
            image = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                          kCGImageSourceCreateThumbnailWithTransform: true,
                                          kCGImageSourceThumbnailMaxPixelSize: 360]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary)
            }.value
        }
    }
}

/// The command suggestions shown above the composer while the user types `/…`.
struct SlashSuggestionList: View {
    let commands: [SlashCommand]
    let selected: Int
    let onPick: (SlashCommand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(commands.enumerated()), id: \.element) { i, cmd in
                HStack(spacing: 8) {
                    Text(cmd.name).font(.system(.callout, design: .monospaced).bold())
                    Text(cmd.argumentHint).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text(cmd.title).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(i == min(selected, commands.count - 1) ? Color.accentColor.opacity(0.22) : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture { onPick(cmd) }
            }
        }
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
    }
}
