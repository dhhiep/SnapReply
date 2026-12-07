import SwiftUI

/// Popup with a session's summary: progress while it is generated, then the text with copy / regenerate.
struct MeetingSummarySheet: View {
    let session: TranscriptSession
    @ObservedObject private var controller = MeetingsController.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue
    @AppStorage(MeetingsController.autoSummaryKey) private var autoSummary = true

    private var scopeChanged: Bool {
        !session.summary.isEmpty && abs((controller.viewFrom[session.id]?.timeIntervalSince1970 ?? 0) - session.summaryFromAt) > 0.001
    }

    private var state: MeetingsController.SummaryState { controller.summaryState[session.id] ?? .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("Tóm tắt", "Summary"), systemImage: "text.alignleft").font(.headline)
                Text(session.title).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Toggle(tr("Tự động tóm tắt", "Auto summary"), isOn: $autoSummary)
                    .toggleStyle(.checkbox)
                    .help(tr("Bật: bấm nút Tóm tắt là tự tạo bản tóm tắt. Tắt: chỉ mở cửa sổ này, bạn bấm Tóm tắt/Tạo lại khi cần. Lựa chọn được nhớ.",
                             "On: pressing the Summary button generates a summary. Off: only this window opens and you press Summarize/Regenerate when needed. Remembered."))
                if !session.summaryVia.isEmpty { Text(session.summaryVia).font(.caption).foregroundStyle(.secondary) }
            }
            if !session.summary.isEmpty {
                Text(session.summaryFromOffset > 0
                     ? tr("Phạm vi: từ \(MeetingExporter.clock(session.summaryFromOffset)) trở đi", "Scope: from \(MeetingExporter.clock(session.summaryFromOffset)) on")
                     : tr("Phạm vi: toàn bộ phiên", "Scope: the whole session"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            SummaryModelMenu()
            if scopeChanged {
                Label(tr("Phạm vi đã đổi so với bản tóm tắt này. Bấm Tạo lại để tóm tắt phần đang hiện.",
                         "The scope changed since this summary was made. Press Regenerate to summarize what is shown now."),
                      systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
            content
            Divider()
            HStack {
                Button { ClipboardService.copy(session.summary) } label: { Label(tr("Copy", "Copy"), systemImage: "doc.on.doc") }
                    .disabled(session.summary.isEmpty)
                Button { controller.summarize(session) } label: {
                    Label(session.summary.isEmpty ? tr("Tóm tắt", "Summarize") : tr("Tạo lại", "Regenerate"), systemImage: "arrow.clockwise")
                }
                .disabled(state == .loading || session.segments.isEmpty)
                Divider().frame(height: 16)
                Button { controller.clearScreen(session); controller.clearSummary(session) } label: { Label(tr("Xoá màn hình", "Clear screen"), systemImage: "eraser") }
                    .help(tr("Ẩn nội dung đã có trên màn hình (vẫn lưu) và xoá bản tóm tắt này để bắt đầu chủ đề mới. Copy trước nếu cần giữ.",
                             "Hide what is on screen so far (still saved) and clear this summary to start a new topic. Copy it first if you want to keep it."))
                Button { controller.showFull(session) } label: { Label(tr("Toàn bộ", "Full"), systemImage: "list.bullet") }
                    .disabled(controller.viewFrom[session.id] == nil)
                    .help(tr("Hiện lại toàn bộ phiên. Bấm Tạo lại để tóm tắt cả phiên.", "Show the whole session again. Press Regenerate to summarize all of it."))
                Spacer()
                Button(tr("Đóng", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 600, height: 520)
    }

    @ViewBuilder private var content: some View {
        if state == .loading {
            VStack(spacing: 10) {
                ProgressView()
                Text(tr("Đang tóm tắt…", "Summarizing…")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if case .failed(let msg) = state {
            VStack(alignment: .leading, spacing: 8) {
                Text(msg).foregroundStyle(.red).textSelection(.enabled)
                if !session.summary.isEmpty { Text(tr("Bản tóm tắt trước đó:", "Previous summary:")).font(.caption).foregroundStyle(.secondary) }
                summaryText
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if session.summary.isEmpty {
            VStack(spacing: 8) {
                Text(tr("Chưa có bản tóm tắt.", "No summary yet.")).foregroundStyle(.secondary)
                Text(controller.viewFrom[session.id] != nil
                     ? tr("Bấm Tóm tắt để tóm tắt phần đang hiện (từ lúc xoá màn hình).", "Press Summarize to summarize what is on screen (since the screen was cleared).")
                     : tr("Bấm Tóm tắt để tóm tắt toàn bộ phiên.", "Press Summarize to summarize the whole session."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            summaryText
        }
    }

    private var summaryText: some View {
        ScrollView {
            Text(.init(session.summary))
                .font(.system(size: 14))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
