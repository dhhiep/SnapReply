import SwiftUI

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct QuickReplyView: View {
    @ObservedObject var vm: QuickReplyViewModel
    private enum Field { case idea, chat }
    @FocusState private var focus: Field?
    @State private var explainHeight: CGFloat = 24
    @State private var chatHeight: CGFloat = 24
    @State private var customIndex: Int?
    @State private var customText = ""
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            translationSection
            Divider()
            tabBar
            switch vm.tab {
            case .discuss: discussContent
            case .reply: replyContent
            }
            footer
        }
        .padding(14)
        .frame(width: 480)
        .clipped()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.12)))
        .onAppear { focus = .idea }
        .onChange(of: vm.tab) { _, tab in focus = (tab == .discuss) ? .chat : .idea }
        .background(hiddenShortcuts)
    }

    // MARK: Top: gist / translation

    private var header: some View {
        HStack {
            Picker("", selection: Binding(get: { vm.mode }, set: { vm.setMode($0) })) {
                Text(tr("Ý chính", "Gist")).tag(ExplainMode.gist)
                Text(tr("Bản dịch", "Translation")).tag(ExplainMode.full)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(tr("Chuyển giữa ý chính ngắn và bản dịch đầy đủ", "Switch between the short gist and the full translation"))
            Spacer()
            LanguageMenu { vm.languageChanged(explainChanged: $0) }
            convertMenu
            Button { vm.close() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(tr("Đóng (Esc)", "Close (Esc)"))
        }
    }

    /// "Convert to thread": a new thread, or append to one of the recent threads.
    private var convertMenu: some View {
        Menu {
            Button(tr("Thread mới", "New thread")) { vm.convertToThread(nil) }
            let recents = ThreadStore.shared.recentThreads(limit: 8)
            if !recents.isEmpty {
                Divider()
                Section(tr("Thêm vào thread có sẵn", "Add to an existing thread")) {
                    ForEach(recents, id: \.id) { t in
                        Button(t.title) { vm.convertToThread(t) }
                    }
                }
            }
        } label: {
            Label(tr("Thành thread", "To thread"), systemImage: "arrow.up.right.square")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(!vm.canConvert)
        .help(tr("Giữ cuộc trao đổi này trong một thread để xem lại và tiếp tục", "Keep this conversation in a thread to revisit and continue"))
    }

    @ViewBuilder private var translationSection: some View {
        switch vm.translateState {
        case .idle:
            EmptyView()
        case .failed(let msg):
            VStack(alignment: .leading, spacing: 6) {
                Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                Button(tr("Thử lại", "Retry")) { vm.startTranslate() }
            }
        case .loading, .done:
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if vm.translation.isEmpty && vm.translateState == .loading {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Đang đọc…", "Reading…")).foregroundStyle(.secondary) }
                    } else {
                        Text(vm.translation).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(vm.notes, id: \.self) { n in
                        Text("💡 " + n).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear.preference(key: ContentHeightKey.self, value: g.size.height)
                })
            }
            .frame(height: min(max(explainHeight, 24), 260))
            .onPreferenceChange(ContentHeightKey.self) { explainHeight = $0 }
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $vm.tab) {
                Text(tr("Thảo luận", "Discuss")).tag(QuickTab.discuss)
                Text(tr("Soạn trả lời", "Reply")).tag(QuickTab.reply)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()                     // intrinsic width, so the tabs sit flush left (a fixed frame centred them)
            Spacer(minLength: 8)
            ProviderMenu()
        }
    }

    // MARK: Discuss tab

    private var discussContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !vm.chat.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(vm.chat) { turn in bubble(turn).id(turn.id) }
                        }
                        .padding(.bottom, 14)                    // space below the last message when scrolled to the end
                        .fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: ContentHeightKey.self, value: g.size.height)
                        })
                    }
                    .frame(height: min(max(chatHeight, 24), 240))
                    .onPreferenceChange(ContentHeightKey.self) { chatHeight = $0 }
                    .onChange(of: vm.chat.count) { _, _ in
                        if let last = vm.chat.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
            }
            switch vm.chatState {
            case .loading:
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Đang trả lời…", "Answering…")).foregroundStyle(.secondary) }
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            default:
                EmptyView()
            }
            TextField(tr("Nói rõ thêm, bổ sung ngữ cảnh, hỏi lại… (Enter gửi)", "Explain more, add context, ask back… (Enter to send)"),
                      text: $vm.chatInput, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($focus, equals: .chat)
                .onSubmit { vm.sendChat() }
            if vm.hasDiscussion {
                HStack {
                    Button(tr("↻ Đọc lại với ngữ cảnh này", "↻ Re-read with this context")) { vm.retranslateWithContext() }
                        .controlSize(.small)
                        .disabled(vm.translateState == .loading)
                    Text(tr("Ngữ cảnh cũng được dùng khi soạn trả lời", "The context is also used when drafting a reply"))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func bubble(_ turn: DiscussTurn) -> some View {
        let mine = turn.role == .me
        return HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 2) {
                Text(turn.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !mine && !turn.via.isEmpty {
                    Text("via " + turn.via).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(8)
            .background(mine ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            if !mine { Spacer(minLength: 40) }
        }
    }

    // MARK: Reply tab

    private var replyContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(tr("Ý bạn muốn trả lời… · /polish <câu> để sửa câu", "What do you want to say? · /polish <text> to improve it"), text: $vm.idea, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($focus, equals: .idea)
                .onSubmit { vm.submitIdea() }
            draftSection
        }
    }

    @ViewBuilder private var draftSection: some View {
        switch vm.draftState {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Đang soạn…", "Drafting…")).foregroundStyle(.secondary) }
        case .failed(let msg):
            VStack(alignment: .leading, spacing: 6) {
                Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                Button(tr("Thử lại", "Retry")) { vm.submitIdea() }
            }
        case .done:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(vm.options.enumerated()), id: \.offset) { i, opt in
                    optionCard(i, opt)
                }
                ForEach(vm.polishNotes, id: \.self) { n in
                    Text("💡 " + n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                switch vm.rewriteState {
                case .loading:
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Đang viết lại…", "Rewriting…")).foregroundStyle(.secondary) }
                case .failed(let msg):
                    Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
                default:
                    EmptyView()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .alert(tr("Viết lại theo ý bạn", "Rewrite your way"), isPresented: Binding(get: { customIndex != nil }, set: { if !$0 { customIndex = nil } })) {
                TextField(tr("Ví dụ: nhắc deadline thứ Sáu", "e.g. mention the Friday deadline"), text: $customText)
                Button(tr("Viết lại", "Rewrite")) {
                    if let i = customIndex, !customText.trimmingCharacters(in: .whitespaces).isEmpty { vm.rewrite(i, instruction: customText) }
                    customIndex = nil
                }
                Button(tr("Huỷ", "Cancel"), role: .cancel) { customIndex = nil }
            }
        }
    }

    private func rewriteMenu(_ i: Int) -> some View {
        Menu {
            Button(tr("Ngắn hơn", "Shorter")) { vm.rewrite(i, instruction: "Make it shorter.") }
            Button(tr("Lịch sự hơn", "More polite")) { vm.rewrite(i, instruction: "Make it more polite and gentle.") }
            Button(tr("Thân mật hơn", "More casual")) { vm.rewrite(i, instruction: "Make it more casual and friendly.") }
            Button(tr("Đơn giản hơn", "Simpler")) { vm.rewrite(i, instruction: "Use simpler words and shorter sentences.") }
            Divider()
            Button(tr("Theo ý bạn…", "Custom…")) { customText = ""; customIndex = i }
        } label: { Image(systemName: "wand.and.stars") }
        .menuStyle(.borderlessButton).fixedSize()
        .disabled(vm.rewriteState == .loading)
        .help(tr("Viết lại câu này", "Rewrite this option"))
    }

    private func optionCard(_ i: Int, _ opt: ReplyOption) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(opt.textEn).font(.body.weight(.medium)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(vm.copiedIndex == i ? tr("✓ Đã copy", "✓ Copied") : "Copy ⌘\(i + 1)") { vm.copy(i) }
                    .controlSize(.small)
                    .fixedSize()
                rewriteMenu(i)
            }
            Text(opt.backTranslationVi).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(vm.copiedIndex == i ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Footer + shortcuts

    private var footer: some View {
        Text(tr("Esc đóng · ⌘D thảo luận · ⌘R soạn trả lời · ⌘1–⌘3 copy", "Esc close · ⌘D discuss · ⌘R reply · ⌘1–⌘3 copy")
             + (vm.draftState == .done ? tr(" · câu 1 đã tự copy", " · option 1 auto-copied") : ""))
            .font(.caption2).foregroundStyle(.tertiary)
    }

    /// Invisible buttons that carry the keyboard shortcuts.
    private var hiddenShortcuts: some View {
        ZStack {
            Button("") { vm.close() }.keyboardShortcut(.cancelAction)
            Button("") { vm.tab = .discuss }.keyboardShortcut("d", modifiers: .command)
            Button("") { vm.tab = .reply }.keyboardShortcut("r", modifiers: .command)
            Button("") { vm.copy(0) }.keyboardShortcut("1", modifiers: .command)
            Button("") { vm.copy(1) }.keyboardShortcut("2", modifiers: .command)
            Button("") { vm.copy(2) }.keyboardShortcut("3", modifiers: .command)
        }
        .opacity(0).allowsHitTesting(false)
    }
}
