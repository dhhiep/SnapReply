import SwiftData
import SwiftUI

/// Sessions window: session list on the left, live transcript on the right.
struct MeetingsRootView: View {
    @Query(sort: \TranscriptSession.updatedAt, order: .reverse) private var sessions: [TranscriptSession]
    @ObservedObject private var controller = MeetingsController.shared
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    @State private var naming = false
    @State private var newTitle = ""
    @State private var renaming: TranscriptSession?
    @State private var renameText = ""
    @State private var deleting: TranscriptSession?

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            if let s = controller.session(withID: controller.selectedID), s.modelContext != nil {
                MeetingDetailView(session: s).id(s.id)
            } else {
                Text(tr("Chọn một phiên, hoặc bấm + để tạo phiên mới (ví dụ: họp 1:1 với leader).",
                        "Pick a session, or press + to create one (e.g. 1:1 with my lead)."))
                    .foregroundStyle(.secondary).padding()
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .alert(tr("Phiên mới", "New session"), isPresented: $naming) {
            TextField(tr("Tên phiên", "Session name"), text: $newTitle)
            Button(tr("Tạo", "Create")) { controller.createSession(title: newTitle); newTitle = "" }
            Button(tr("Huỷ", "Cancel"), role: .cancel) { newTitle = "" }
        }
        .alert(tr("Đổi tên phiên", "Rename session"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("Tên", "Name"), text: $renameText)
            Button(tr("Lưu", "Save")) {
                if let s = renaming, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    s.title = renameText.trimmingCharacters(in: .whitespaces); ThreadStore.shared.save()
                }
                renaming = nil
            }
            Button(tr("Huỷ", "Cancel"), role: .cancel) { renaming = nil }
        }
        .confirmationDialog(tr("Xoá phiên này?", "Delete this session?"),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(tr("Xoá (không hoàn tác)", "Delete (cannot be undone)"), role: .destructive) {
                if let s = deleting { controller.delete(s) }
                deleting = nil
            }
            Button(tr("Huỷ", "Cancel"), role: .cancel) { deleting = nil }
        } message: {
            Text(tr("Toàn bộ bản ghi và bản dịch của phiên sẽ bị xoá.", "The whole transcript and its translation will be deleted."))
        }
    }

    private var sidebar: some View {
        List(selection: $controller.selectedID) {
            ForEach(sessions) { s in
                HStack(spacing: 6) {
                    if controller.recordingID == s.id { Image(systemName: "record.circle").foregroundStyle(.red) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).lineLimit(1)
                        Text("\(MeetingExporter.clock(s.totalSeconds)) · " + s.updatedAt.formatted(.relative(presentation: .named)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tag(s.id)
                .contextMenu {
                    Button(tr("Đổi tên…", "Rename…")) { renameText = s.title; renaming = s }
                    Divider()
                    Button(tr("Xoá…", "Delete…"), role: .destructive) { deleting = s }
                        .disabled(controller.recordingID == s.id)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                AlwaysOnTopButton(key: "pin.sessionsWindow")
                Button { naming = true } label: { Image(systemName: "plus") }
                    .help(tr("Phiên mới", "New session"))
            }
        }
    }
}
