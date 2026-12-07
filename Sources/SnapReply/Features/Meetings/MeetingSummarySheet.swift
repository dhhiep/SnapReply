import SwiftUI

/// Popup with a session's summary: progress while it is generated, then the text with copy / regenerate.
struct MeetingSummarySheet: View {
    let session: TranscriptSession
    @ObservedObject private var controller = MeetingsController.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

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
                if !session.summaryVia.isEmpty { Text(session.summaryVia).font(.caption).foregroundStyle(.secondary) }
            }
            if !session.summary.isEmpty {
                Text(session.summaryFromOffset > 0
                     ? tr("Phạm vi: từ \(MeetingExporter.clock(session.summaryFromOffset)) trở đi", "Scope: from \(MeetingExporter.clock(session.summaryFromOffset)) on")
                     : tr("Phạm vi: toàn bộ phiên", "Scope: the whole session"))
                    .font(.caption).foregroundStyle(.secondary)
            }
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
                Button { controller.clearScreen(session) } label: { Label(tr("Xoá màn hình", "Clear screen"), systemImage: "eraser") }
                    .help(tr("Ẩn nội dung đã có (vẫn lưu). Bấm Tạo lại để tóm tắt phần mới từ đây.", "Hide what is there so far (still saved). Press Regenerate to summarize what comes next."))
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
            Text(tr("Chưa có bản tóm tắt.", "No summary yet.")).foregroundStyle(.secondary)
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
