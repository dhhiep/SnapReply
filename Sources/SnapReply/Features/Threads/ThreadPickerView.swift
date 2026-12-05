import AppKit
import SwiftData
import SwiftUI

enum ThreadPickerChoice {
    case capture(ChatThread, scroll: Bool)   // continue this thread: capture, then add
    case newThread(scroll: Bool)             // capture first, create the thread after
    case open(ChatThread)                    // just open it
    case cancel
}

/// Hotkey picker: most recent thread is pre-selected, so "hotkey → Enter → drag a region" is the fast path.
struct ThreadPickerView: View {
    @Query(filter: #Predicate<ChatThread> { !$0.archived }, sort: \ChatThread.updatedAt, order: .reverse)
    private var threads: [ChatThread]

    var onChoose: (ThreadPickerChoice) -> Void

    @State private var query = ""
    @State private var selection = 0
    @State private var scrollMode = false
    @FocusState private var focused: Bool
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    private var filtered: [ChatThread] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return threads }
        return threads.filter { t in
            t.title.lowercased().contains(q) || t.messages.contains { $0.explanation.lowercased().contains(q) || $0.ocrText.lowercased().contains(q) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Tìm thread…", "Search threads…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.tab) { scrollMode.toggle(); return .handled }
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        if press.modifiers.contains(.command) { openSelected() } else { captureSelected() }
                        return .handled
                    }
                    .onKeyPress(.escape) { onChoose(.cancel); return .handled }
            }
            Divider()
            list
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 540)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.12)))
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selection = 0 }
        .background(hiddenShortcuts)
    }

    @ViewBuilder private var list: some View {
        let items = filtered
        if items.isEmpty {
            Text(threads.isEmpty
                 ? tr("Chưa có thread nào. Bấm Enter để chụp và tạo thread mới.", "No threads yet. Press Enter to capture and start one.")
                 : tr("Không có thread khớp.", "No matching threads."))
                .foregroundStyle(.secondary).font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                            row(t, selected: i == selection)
                                .id(t.id)
                                .onTapGesture { selection = i; captureSelected() }
                        }
                    }
                }
                .frame(maxHeight: 300)
                .onChange(of: selection) { _, new in
                    if items.indices.contains(new) { proxy.scrollTo(items[new].id) }
                }
            }
        }
    }

    private func row(_ t: ChatThread, selected: Bool) -> some View {
        HStack {
            Image(systemName: selected ? "arrowtriangle.right.fill" : "bubble.left").foregroundStyle(selected ? Color.accentColor : .secondary)
                .frame(width: 18)
            Text(t.title).lineLimit(1)
            Spacer()
            Text(t.updatedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { onChoose(.newThread(scroll: scrollMode)) } label: {
                Label(tr("Thread mới", "New thread") + "  ⌘N", systemImage: "plus")
            }
            .buttonStyle(.plain)
            HStack {
                Label(scrollMode ? tr("Chế độ chụp: cuộn", "Capture: scroll") : tr("Chế độ chụp: thường", "Capture: normal"),
                      systemImage: scrollMode ? "arrow.up.and.down.text.horizontal" : "viewfinder")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(tr("Enter chụp · ⌘Enter mở · Tab đổi chế độ · Esc đóng", "Enter capture · ⌘Enter open · Tab switch mode · Esc close"))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private var hiddenShortcuts: some View {
        Button("") { onChoose(.newThread(scroll: scrollMode)) }
            .keyboardShortcut("n", modifiers: .command)
            .opacity(0).allowsHitTesting(false)
    }

    // MARK: Actions

    private func move(_ d: Int) {
        let n = filtered.count
        guard n > 0 else { return }
        selection = min(max(selection + d, 0), n - 1)
    }

    private func captureSelected() {
        let items = filtered
        if items.indices.contains(selection) { onChoose(.capture(items[selection], scroll: scrollMode)) }
        else { onChoose(.newThread(scroll: scrollMode)) }
    }

    private func openSelected() {
        let items = filtered
        if items.indices.contains(selection) { onChoose(.open(items[selection])) }
    }
}

/// Floating panel hosting the picker, centred in the upper part of the screen under the cursor.
@MainActor
final class ThreadPickerController {
    private var panel: FloatingPanel?

    func show(onChoose: @escaping (ThreadPickerChoice) -> Void) {
        close()
        let view = ThreadPickerView { [weak self] choice in
            self?.close()
            onChoose(choice)
        }
        .modelContainer(ThreadStore.shared.container)

        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        let p = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 200),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.contentViewController = host
        panel = p

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        p.setFrameTopLeftPoint(NSPoint(x: vis.midX - 270, y: vis.maxY - vis.height * 0.18))
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    var isVisible: Bool { panel?.isVisible ?? false }
}
