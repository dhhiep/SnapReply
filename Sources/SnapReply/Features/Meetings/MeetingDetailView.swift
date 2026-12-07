import SwiftUI

/// One session: record controls, summary, and the live transcript (original + translation, with timestamps).
struct MeetingDetailView: View {
    let session: TranscriptSession
    @ObservedObject private var controller = MeetingsController.shared
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue
    @AppStorage(OutputLanguage.explainKey) private var explainCode = OutputLanguage.vietnamese.code
    @State private var showTranslation = true
    @State private var confirmClear = false

    private var recordingHere: Bool { controller.recordingID == session.id }
    private var busyElsewhere: Bool { controller.phase != .idle && !recordingHere }
    private var target: OutputLanguage { OutputLanguage.named(explainCode, fallback: .vietnamese) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let e = controller.errorText { errorBar(e) }
            transcript
        }
        .confirmationDialog(tr("Xoá toàn bộ nội dung phiên này?", "Clear this session's conversation?"),
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("Xoá nội dung (không hoàn tác)", "Clear (cannot be undone)"), role: .destructive) { controller.clear(session) }
            Button(tr("Huỷ", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Xoá bản ghi, bản dịch và tóm tắt; phiên được giữ lại và đếm giờ lại từ 0.",
                    "Removes the transcript, translations and summary; the session stays and its clock restarts at 0."))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.title).font(.headline).lineLimit(1)
                Spacer()
                summaryButton
                exportMenu
                recordButton
            }
            HStack(spacing: 10) {
                Picker(tr("Ngôn ngữ nói", "Spoken language"), selection: Binding(
                    get: { session.sourceLanguage },
                    set: { controller.setSourceLanguage($0, for: session) })) {
                    Text(tr("Tự nhận diện", "Auto-detect")).tag("auto")
                    ForEach(OutputLanguage.all) { Text($0.display).tag($0.code) }
                }
                .fixedSize().disabled(controller.phase != .idle)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(tr("Dịch sang ", "Translate to ") + target.display).foregroundStyle(.secondary)
                Spacer()
                Toggle(tr("Hiện bản dịch", "Show translation"), isOn: $showTranslation).toggleStyle(.checkbox)
                if recordingHere || controller.phase == .starting {
                    Label(MeetingExporter.clock(controller.elapsed), systemImage: "record.circle")
                        .foregroundStyle(.red).monospacedDigit()
                } else {
                    Text(MeetingExporter.clock(session.totalSeconds)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .font(.callout)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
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

    private var summaryButton: some View {
        Button { controller.summarize(session) } label: {
            if controller.summaryState[session.id] == .loading { ProgressView().controlSize(.small) }
            else { Label(tr("Tóm tắt", "Summarize"), systemImage: "text.alignleft") }
        }
        .disabled(session.segments.isEmpty || controller.summaryState[session.id] == .loading)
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
            Button(tr("Xoá toàn bộ nội dung phiên…", "Clear conversation…"), role: .destructive) { confirmClear = true }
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

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    summaryCard
                    if session.segments.isEmpty {
                        Text(recordingHere
                             ? tr("Đang nghe… bản ghi sẽ hiện sau vài giây khi có người nói.", "Listening… text appears a few seconds after someone speaks.")
                             : tr("Bấm Bắt đầu rồi phát video hoặc vào cuộc họp. Âm thanh của chính SnapReply không bị ghi.",
                                  "Press Start, then play a video or join the call. SnapReply's own sound is not captured."))
                            .foregroundStyle(.secondary).padding(.top, 20)
                    }
                    ForEach(session.sortedSegments) { seg in
                        SegmentRow(segment: seg, showTranslation: showTranslation).id(seg.id)
                    }
                    if recordingHere, let live = controller.livePartials.values.first(where: { !$0.isEmpty }) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "waveform").foregroundStyle(.red).frame(width: 48, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(live).foregroundStyle(.secondary).italic()
                                if showTranslation, !controller.liveTranslation.isEmpty {
                                    Text(controller.liveTranslation).foregroundStyle(Color.accentColor.opacity(0.7)).italic()
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16)
            }
            .onChange(of: controller.liveTranslation) { _, _ in
                if recordingHere { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: controller.livePartials) { _, _ in
                if recordingHere { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: session.segments.count) { _, _ in
                if recordingHere { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
        }
    }

    @ViewBuilder private var summaryCard: some View {
        if case .failed(let msg) = controller.summaryState[session.id] {
            Text(msg).font(.callout).foregroundStyle(.red)
        }
        if !session.summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(tr("Tóm tắt", "Summary"), systemImage: "text.alignleft").font(.subheadline.bold())
                    if !session.summaryVia.isEmpty { Text(session.summaryVia).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button { ClipboardService.copy(session.summary) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless).help(tr("Copy tóm tắt", "Copy summary"))
                }
                Text(.init(session.summary)).textSelection(.enabled)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
        }
    }
}

private struct SegmentRow: View {
    let segment: TranscriptSegment
    let showTranslation: Bool
    @ObservedObject private var controller = MeetingsController.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(MeetingExporter.clock(segment.startOffset))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(segment.original).textSelection(.enabled)
                if showTranslation {
                    if let live = controller.streaming[segment.id], !live.isEmpty {
                        Text(live).foregroundStyle(Color.accentColor.opacity(0.7))
                    } else if controller.translating.contains(segment.id) {
                        ProgressView().controlSize(.mini)
                    } else if segment.translateFailed {
                        Button(tr("Dịch lỗi — thử lại", "Translation failed — retry")) { controller.translate(segment) }
                            .buttonStyle(.link).font(.caption)
                    } else if !segment.translation.isEmpty {
                        Text(segment.translation).foregroundStyle(Color.accentColor).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
