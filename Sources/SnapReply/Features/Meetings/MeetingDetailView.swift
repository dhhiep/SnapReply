import SwiftUI
import Translation

/// One session: record controls, summary, and the live transcript (original + translation, with timestamps).
struct MeetingDetailView: View {
    let session: TranscriptSession
    @ObservedObject private var controller = MeetingsController.shared
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue
    @AppStorage(OutputLanguage.explainKey) private var explainCode = OutputLanguage.vietnamese.code   // re-render when Settings changes
    @AppStorage(MeetingViewMode.key) private var viewModeRaw = MeetingViewMode.both.rawValue
    @AppStorage(MeetingFont.key) private var fontSize = MeetingFont.defaultSize
    @AppStorage(MeetingTextColor.key) private var colorRaw = MeetingTextColor.auto.rawValue
    @State private var showAppearance = false
    @State private var showSummary = false
    @State private var scrollPosition = ScrollPosition(edge: .bottom)
    @State private var followTail = true            // false once the user scrolls away from the bottom
    @State private var lastAutoScroll = Date.distantPast
    @State private var downloadConfig: TranslationSession.Configuration?
    @AppStorage(SpeechOutput.enabledKey) private var speakOn = false
    @State private var confirmClear = false

    private var recordingHere: Bool { controller.recordingID == session.id }
    private var busyElsewhere: Bool { controller.phase != .idle && !recordingHere }
    private var viewMode: MeetingViewMode { MeetingViewMode(rawValue: viewModeRaw) ?? .both }
    private var textColor: Color { (MeetingTextColor(rawValue: colorRaw) ?? .auto).color }
    private var style: TranscriptStyle { TranscriptStyle(size: CGFloat(fontSize), color: textColor,
                        translationColor: colorRaw == MeetingTextColor.auto.rawValue ? .accentColor : textColor, mode: viewMode) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let e = controller.errorText { errorBar(e) }
            transcript
        }
        .onAppear { controller.refreshAppleStatus(for: session) }
        .sheet(isPresented: $showSummary) { MeetingSummarySheet(session: session) }
        // Downloading a language pack needs a SwiftUI translation session: the system shows its own download sheet.
        .translationTask(downloadConfig) { tsession in
            do { try await tsession.prepareTranslation() } catch { controller.errorText = error.localizedDescription }
            controller.refreshAppleStatus(for: session)
            downloadConfig = nil
        }
        .confirmationDialog(tr("Xoá vĩnh viễn nội dung phiên này?", "Permanently delete this session's conversation?"),
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("Xoá nội dung (không hoàn tác)", "Clear (cannot be undone)"), role: .destructive) { controller.clear(session) }
            Button(tr("Huỷ", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Xoá bản ghi, bản dịch và tóm tắt vĩnh viễn; phiên được giữ lại và đếm giờ lại từ 0. (Muốn chỉ ẩn trên màn hình, dùng nút Xoá màn hình.)",
                    "Removes the transcript, translations and summary; the session stays and its clock restarts at 0."))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.title).font(.headline).lineLimit(1)
                Spacer()
                screenButtons
                speakButton
                summaryButton
                exportMenu
                recordButton
            }
            HStack(spacing: 10) {
                LanguageDropdown(selection: Binding(
                    get: { session.sourceLanguage },
                    set: { controller.setSourceLanguage($0, for: session) }), includeAuto: true, disabled: controller.phase != .idle)
                    .help(tr("Ngôn ngữ đang được nói", "Spoken language"))
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                LanguageDropdown(selection: Binding(
                    get: { session.target.code },
                    set: { controller.setTargetLanguage($0, for: session) }))
                    .help(tr("Dịch sang (mặc định theo Cài đặt)", "Translate to (defaults to Settings)"))
                Spacer()
                Picker("", selection: $viewModeRaw) {
                    ForEach(MeetingViewMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden().fixedSize().controlSize(.small)
                .help(tr("Hiện bản gốc, bản dịch hoặc cả hai", "Show original, translation or both"))
                Button { showAppearance.toggle() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).help(tr("Tuỳ chọn hiển thị, giọng đọc và dịch", "Display, speech and translation options"))
                    .popover(isPresented: $showAppearance, arrowEdge: .bottom) { MeetingAppearancePopover(session: session, onDownload: requestLanguagePack) }
                if recordingHere || controller.phase == .starting {
                    ElapsedLabel()
                } else {
                    Text(MeetingExporter.clock(session.totalSeconds)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .font(.callout)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func requestLanguagePack() {
        showAppearance = false
        guard session.sourceLanguage != "auto" else { return }
        downloadConfig = TranslationSession.Configuration(source: Locale.Language(identifier: session.sourceLanguage),
                                                          target: Locale.Language(identifier: session.target.code))
    }

    private var recordButton: some View {
        Group {
            if recordingHere || controller.phase == .starting {
                Button { controller.stop() } label: { Label(tr("Dừng", "Stop"), systemImage: "stop.circle.fill") }
                    .tint(.red).disabled(controller.phase != .recording)
            } else {
                Button { controller.start(session) } label: {
                    Label(session.totalSeconds > 0 ? tr("Ghi tiếp", "Resume") : tr("Bắt đầu", "Start"), systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent).disabled(busyElsewhere || controller.phase == .stopping)
            }
        }
        .help(tr("Ghi âm thanh phát ra từ máy (video, Teams, Zoom…) rồi dịch", "Capture what the Mac plays (video, Teams, Zoom…) and translate it"))
    }

    /// Screen-only clear and "full conversation": the saved transcript is never touched.
    private var screenButtons: some View {
        let cleared = controller.viewFrom[session.id] != nil
        return HStack(spacing: 4) {
            Button { controller.clearScreen(session) } label: { Label(tr("Xoá màn hình", "Clear screen"), systemImage: "eraser") }
                .buttonStyle(.bordered)
                .help(tr("Chỉ ẩn chữ đang hiện trên màn hình. Toàn bộ phiên vẫn được lưu; Tóm tắt chỉ tính từ đây.",
                         "Only hides the text on screen. The whole session stays saved; Summary only covers what comes after."))
            Button { controller.showFull(session) } label: { Label(tr("Toàn bộ", "Full"), systemImage: "list.bullet") }
                .tint(cleared ? nil : .accentColor)
                .buttonStyle(.bordered)
                .help(tr("Hiện lại toàn bộ hội thoại; Tóm tắt tính cho cả phiên.", "Show the full conversation; Summary covers the whole session."))
                .disabled(!cleared)
        }
        .controlSize(.small)
    }

    private var speakButton: some View {
        Button {
            speakOn.toggle()
            if speakOn, !SpeechOutput.hasVoice(for: session.target.code) {
                controller.errorText = tr("Máy chưa có giọng đọc cho ngôn ngữ này. Cài thêm trong Cài đặt hệ thống → Trợ năng → Nội dung được đọc.",
                                          "No system voice for this language. Add one in System Settings → Accessibility → Spoken Content.")
            }
            if !speakOn { SpeechOutput.shared.stop() }
        } label: { Image(systemName: speakOn ? "speaker.wave.2.fill" : "speaker.slash") }
        .buttonStyle(.borderless)
        .help(tr("Đọc to bản dịch khi đang ghi (giọng hệ thống, nên dùng tai nghe)", "Read the translation aloud while recording (system voice, headphones recommended)"))
    }

    /// Opens the summary popup. With "auto summary" on (default, switch in the popup) it also generates a summary when the
    /// session has none or the screen scope changed since the stored one was made.
    private var summaryButton: some View {
        Button {
            showSummary = true
            let autoOn = UserDefaults.standard.object(forKey: MeetingsController.autoSummaryKey) as? Bool ?? true
            let scope = controller.viewFrom[session.id]?.timeIntervalSince1970 ?? 0
            let stale = session.summary.isEmpty || abs(scope - session.summaryFromAt) > 0.001
            if autoOn, stale, controller.summaryState[session.id] != .loading { controller.summarize(session) }
        } label: {
            if controller.summaryState[session.id] == .loading { ProgressView().controlSize(.small) }
            else { Label(tr("Tóm tắt", "Summary"), systemImage: "text.alignleft") }
        }
        .disabled(session.segments.isEmpty && session.summary.isEmpty)
        .help(tr("Mở tóm tắt (tự tạo nếu bật \"Tự động tóm tắt\" trong cửa sổ đó)", "Open the summary (generated automatically if \"Auto summary\" is on in that window)"))
    }

    private var exportMenu: some View {
        Menu {
            Section(tr("Xuất file Markdown", "Export Markdown file")) {
                Button(tr("Cả hai (gốc + dịch)…", "Both (original + translation)…")) { controller.export(session, mode: .both) }
                Button(tr("Chỉ ngôn ngữ gốc…", "Original only…")) { controller.export(session, mode: .original) }
                Button(tr("Chỉ bản dịch…", "Translation only…")) { controller.export(session, mode: .translation) }
            }
            Section(tr("Copy", "Copy")) {
                Button(tr("Cả hai", "Both")) { controller.copy(session, mode: .both) }
                Button(tr("Gốc", "Original")) { controller.copy(session, mode: .original) }
                Button(tr("Dịch", "Translation")) { controller.copy(session, mode: .translation) }
            }
            Divider()
            Button(tr("Xoá vĩnh viễn nội dung phiên…", "Delete conversation permanently…"), role: .destructive) { confirmClear = true }
                .disabled(recordingHere || session.segments.isEmpty)
            Divider()
            Button(tr("Dịch lại các đoạn thiếu / sai ngôn ngữ", "Translate missing / wrong-language lines")) {
                controller.translateMissing(in: session)
            }
        } label: { Image(systemName: "square.and.arrow.up") }
        .menuStyle(.borderlessButton).fixedSize()
        .help(tr("Xuất bản ghi", "Export transcript"))
    }

    private func errorBar(_ text: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout).textSelection(.enabled)
            Spacer()
            Button { controller.errorText = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }

    // MARK: Transcript

    /// While recording, keeps the newest line in view unless the user scrolled up to read. Uses the scroll position's
    /// bottom edge (cheap) instead of scrollTo(id), and at most ~3 times a second for the fast live updates.
    private func followTailIfNeeded(force: Bool = false) {
        guard recordingHere, followTail else { return }
        if !force, Date().timeIntervalSince(lastAutoScroll) < 0.3 { return }
        lastAutoScroll = Date()
        scrollPosition.scrollTo(edge: .bottom)
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if controller.viewFrom[session.id] != nil, controller.visibleSegments(session).isEmpty {
                    Text(tr("Màn hình đã được xoá. Hội thoại đầy đủ vẫn được lưu; bấm \"Toàn bộ\" để xem lại.",
                            "Screen cleared. The full conversation is still saved; press \"Full\" to see it again."))
                        .foregroundStyle(.secondary).padding(.top, 8)
                }
                if session.segments.isEmpty {
                    Text(recordingHere
                         ? tr("Đang nghe… bản ghi sẽ hiện sau vài giây khi có người nói.", "Listening… text appears a few seconds after someone speaks.")
                         : tr("Bấm Bắt đầu rồi phát video hoặc vào cuộc họp. Âm thanh của chính SnapReply không bị ghi.",
                              "Press Start, then play a video or join the call. SnapReply's own sound is not captured."))
                        .foregroundStyle(.secondary).padding(.top, 20)
                }
                ForEach(controller.visibleSegments(session)) { seg in
                    SegmentRow(segment: seg, style: style, state: controller.rowState(seg.id)).equatable().id(seg.id)
                }
                if recordingHere { LiveLineView(style: style, onGrow: { followTailIfNeeded() }) }
                Color.clear.frame(height: 64)      // breathing room under the last line
            }
            .padding(16)
        }
        .scrollPosition($scrollPosition)
        // Following stops when the user scrolls away from the bottom and resumes when they scroll back to it.
        // Only user/animated scrolling changes this, so content growing under the view does not switch following off.
        .onScrollPhaseChange { _, newPhase, context in
            guard newPhase == .idle else { return }
            let g = context.geometry
            followTail = g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 60
        }
        .onChange(of: session.segments.count) { _, _ in followTailIfNeeded(force: true) }
        .onChange(of: recordingHere) { _, now in
            if now { followTail = true; followTailIfNeeded(force: true) }
        }
    }
}

/// Look of the transcript: font size, text colour and what is shown per line.
struct TranscriptStyle: Equatable {
    var size: CGFloat
    var color: Color
    var translationColor: Color      // blue by default so it stands out from the source line; follows the chosen colour otherwise
    var mode: MeetingViewMode
}

/// Shows the sentence being spoken and its live translation; the only transcript view that redraws on every partial result.
private struct LiveLineView: View {
    let style: TranscriptStyle
    let onGrow: () -> Void
    @ObservedObject private var live = MeetingsController.shared.live

    var body: some View {
        if let text = live.partials.values.first(where: { !$0.isEmpty }) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "waveform").foregroundStyle(.red).frame(width: 48, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    if style.mode.showsSource || live.translation.isEmpty {
                        Text(text).foregroundStyle(style.color.opacity(0.6)).italic()
                    }
                    if style.mode.showsTranslation, !live.translation.isEmpty {
                        Text(live.translation).fontWeight(.semibold).foregroundStyle(style.translationColor.opacity(0.75)).italic()
                    }
                }
                .font(.system(size: style.size))
            }
            .onChange(of: text) { _, _ in onGrow() }
            .onChange(of: live.translation) { _, _ in onGrow() }
        }
    }
}

/// Recording clock; separate so the ticking timer does not redraw the whole window.
private struct ElapsedLabel: View {
    @ObservedObject private var live = MeetingsController.shared.live

    var body: some View {
        Label(MeetingExporter.clock(live.elapsed), systemImage: "record.circle")
            .foregroundStyle(.red).monospacedDigit()
    }
}

private struct SegmentRow: View, Equatable {
    let segment: TranscriptSegment
    let style: TranscriptStyle
    let state: RowState                 // observed on its own: only this row redraws while its translation streams
    private let controller = MeetingsController.shared

    /// The parent redraws often; a row only needs to when its look changes (its own data is observed separately).
    static func == (l: SegmentRow, r: SegmentRow) -> Bool { l.segment.id == r.segment.id && l.style == r.style }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(MeetingExporter.clock(segment.startOffset))
                .font(.system(size: max(10, style.size * 0.75)).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                if style.mode.showsSource {
                    Text(segment.original).foregroundStyle(style.color).textSelection(.enabled)
                }
                if style.mode.showsTranslation { translationView }
            }
            .font(.system(size: style.size))
        }
    }

    @ViewBuilder private var translationView: some View {
        if !state.streaming.isEmpty {
            Text(state.streaming).fontWeight(style.mode == .both ? .semibold : .regular).foregroundStyle(style.translationColor.opacity(0.8))
        } else if state.translating {
            ProgressView().controlSize(.mini)
        } else if segment.translateFailed {
            Button(tr("Dịch lỗi — thử lại", "Translation failed — retry")) { controller.translate(segment) }
                .buttonStyle(.link).font(.caption)
        } else if !segment.translation.isEmpty {
            Text(segment.translation).fontWeight(style.mode == .both ? .semibold : .regular)
                .foregroundStyle(style.translationColor).textSelection(.enabled)
        }
    }
}
