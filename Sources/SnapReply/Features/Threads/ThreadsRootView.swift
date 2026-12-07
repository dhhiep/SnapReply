import AppKit
import SwiftData
import SwiftUI

/// Main window: thread list on the left, conversation on the right.
struct ThreadsRootView: View {
    @Query(sort: \ChatThread.updatedAt, order: .reverse) private var threads: [ChatThread]
    @ObservedObject private var controller = ThreadsController.shared
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    @State private var showArchived = false
    @State private var search = ""
    @State private var renaming: ChatThread?
    @State private var renameText = ""
    @State private var deleting: ChatThread?

    private var visible: [ChatThread] {
        let base = showArchived ? threads : threads.filter { !$0.archived }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { t in
            t.title.lowercased().contains(q) || t.messages.contains {
                $0.explanation.lowercased().contains(q) || $0.ocrText.lowercased().contains(q)
                    || $0.content.lowercased().contains(q) || $0.idea.lowercased().contains(q)
                    || $0.options.contains { $0.textEn.lowercased().contains(q) }
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
                .searchable(text: $search, placement: .sidebar, prompt: tr("Tìm trong mọi thread…", "Search all threads…"))
        } detail: {
            if let t = controller.thread(withID: controller.selectedThreadID), t.modelContext != nil {
                ThreadDetailView(thread: t, onRename: { beginRename(t) })
                    .id(t.id)
            } else {
                Text(tr("Chọn một thread, hoặc bấm + để tạo mới.", "Pick a thread, or press + to create one."))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .alert(tr("Đổi tên thread", "Rename thread"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("Tên", "Name"), text: $renameText)
            Button(tr("Lưu", "Save")) { if let t = renaming { ThreadStore.shared.rename(t, to: renameText) }; renaming = nil }
            Button(tr("Huỷ", "Cancel"), role: .cancel) { renaming = nil }
        }
        .confirmationDialog(tr("Xoá thread này?", "Delete this thread?"),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(tr("Xoá (không hoàn tác)", "Delete (cannot be undone)"), role: .destructive) {
                if let t = deleting { controller.delete(t) }
                deleting = nil
            }
            Button(tr("Huỷ", "Cancel"), role: .cancel) { deleting = nil }
        } message: {
            Text(tr("Toàn bộ tin nhắn và ảnh của thread sẽ bị xoá.", "All messages and images in the thread will be deleted."))
        }
    }

    private var sidebar: some View {
        List(selection: $controller.selectedThreadID) {
            ForEach(visible) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).lineLimit(1)
                    Text(t.updatedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                }
                .opacity(t.archived ? 0.5 : 1)
                .tag(t.id)
                .contextMenu {
                    Button(tr("Đổi tên…", "Rename…")) { beginRename(t) }
                    Button(t.archived ? tr("Bỏ lưu trữ", "Unarchive") : tr("Lưu trữ", "Archive")) {
                        t.archived.toggle(); ThreadStore.shared.save()
                    }
                    Divider()
                    Button(tr("Xoá…", "Delete…"), role: .destructive) { deleting = t }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                AlwaysOnTopButton(key: "pin.threadsWindow")
                Button {
                    let t = ThreadStore.shared.createThread()
                    controller.selectedThreadID = t.id
                } label: { Image(systemName: "plus") }
                .help(tr("Thread mới", "New thread"))
                Toggle(isOn: $showArchived) { Image(systemName: "archivebox") }
                    .help(tr("Hiện thread đã lưu trữ", "Show archived threads"))
            }
        }
    }

    private func beginRename(_ t: ChatThread) {
        renameText = t.title
        renaming = t
    }
}
