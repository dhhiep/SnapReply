import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let panelController = QuickReplyPanelController()
    private let hud = ScrollCaptureHUDController()
    private let threadPicker = ThreadPickerController()
    private let threadsWindow = ThreadsWindowController()
    private let meetingsWindow = MeetingsWindowController()
    private let onboarding = OnboardingWindowController()
    private var settingsWindow: NSWindow?
    private var busy = false                       // a capture flow is in progress
    private var scrollFinish: (() -> Void)?        // set while a scroll capture is recording

    private var recentMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "SnapReply")
        rebuildMenus()

        HotkeyService.shared.setHandler(.quickReply) { [weak self] in self?.startQuickReply() }
        HotkeyService.shared.setHandler(.scrollCapture) { [weak self] in self?.startScrollCapture() }
        HotkeyService.shared.setHandler(.threadPicker) { [weak self] in self?.startThreadFlow() }
        ThreadsController.shared.onCaptureRequest = { [weak self] thread, scroll in self?.captureIntoThread(thread, scroll: scroll) }
        ThreadStore.shared.purgeImages(olderThanDays: AppSettings.imageRetentionDays)
        let failed = HotkeyService.shared.registerAll()
        if !failed.isEmpty {
            notify(tr("Không đăng ký được phím tắt", "Could not register shortcut"),
                   tr("Tổ hợp phím đang bị app khác dùng: ", "Another app already uses: ") + failed.map(\.title).joined(separator: ", ")
                   + tr(". Đổi trong Cài đặt.", ". Change it in Settings."))
        }

        let nc = NotificationCenter.default
        // Rebuild on the next run-loop turn: never swap menus while an event (e.g. the shortcut recorder's keyDown) is being handled.
        nc.addObserver(forName: .shortcutChanged, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.rebuildMenus() } }
        }
        nc.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.rebuildMenus()
                    self?.settingsWindow?.title = tr("SnapReply — Cài đặt", "SnapReply — Settings")
                }
            }
        }
        // First run: the guide covers the key, permission and shortcuts. Later launches without a key open Settings.
        if !OnboardingWindowController.isDone { onboarding.show() } else if APIKeyStore.readKey() == nil { openSettings() }
    }

    // MARK: Menus

    /// (Re)builds the Edit menu (needed so ⌘V/⌘C work in a menu-bar-only app) and the status item menu.
    private func rebuildMenus() {
        NSApp.mainMenu = makeMainMenu()
        statusItem.menu = makeStatusMenu()
    }

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: tr("Thoát SnapReply", "Quit SnapReply"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: tr("Sửa", "Edit"))
        edit.addItem(NSMenuItem(title: tr("Hoàn tác", "Undo"), action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: tr("Làm lại", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: tr("Cắt", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: tr("Sao chép", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: tr("Dán", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: tr("Chọn tất cả", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        return main
    }

    private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let hk = HotkeyService.shared

        let quick = NSMenuItem(title: "Quick Reply   \(hk.shortcut(for: .quickReply).label)", action: #selector(quickReplyFromMenu), keyEquivalent: "")
        quick.target = self
        menu.addItem(quick)

        let scroll = NSMenuItem(title: tr("Chụp cuộn", "Scroll capture") + "   \(hk.shortcut(for: .scrollCapture).label)",
                                action: #selector(scrollCaptureFromMenu), keyEquivalent: "")
        scroll.target = self
        menu.addItem(scroll)

        let normal = NSMenuItem(title: tr("Normal mode (thread)", "Normal mode (thread)") + "   \(hk.shortcut(for: .threadPicker).label)",
                                action: #selector(threadFlowFromMenu), keyEquivalent: "")
        normal.target = self
        menu.addItem(normal)

        let threads = NSMenuItem(title: tr("Mở Threads…", "Open Threads…"), action: #selector(openThreadsWindow), keyEquivalent: "")
        threads.target = self
        menu.addItem(threads)

        let sessions = NSMenuItem(title: tr("Phiên ghi âm & dịch…", "Audio sessions…"), action: #selector(openMeetingsWindow), keyEquivalent: "")
        sessions.target = self
        menu.addItem(sessions)

        // A fresh submenu every time: an NSMenu can belong to only one item.
        recentMenu = NSMenu()
        let recentItem = NSMenuItem(title: tr("Gần đây", "Recent"), action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)

        menu.addItem(.separator())
        let guide = NSMenuItem(title: tr("Hướng dẫn ban đầu…", "Welcome guide…"), action: #selector(showOnboarding), keyEquivalent: "")
        guide.target = self
        menu.addItem(guide)
        let settings = NSMenuItem(title: tr("Cài đặt…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: tr("Thoát SnapReply", "Quit SnapReply"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let entries = RecentStore.shared.all()
        if entries.isEmpty {
            let empty = NSMenuItem(title: tr("Chưa có", "Nothing yet"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for e in entries {
            let item = NSMenuItem(title: e.title, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = e.id
            menu.addItem(item)
        }
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let entry = RecentStore.shared.all().first(where: { $0.id == id }) else { return }
        let vm = QuickReplyViewModel()
        vm.onConverted = { [weak self] thread in self?.threadsWindow.show(select: thread) }
        vm.restore(entry)
        panelController.show(vm: vm)
    }

    // Let the menu close before the capture overlay appears.
    @objc private func quickReplyFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startQuickReply() }
    }
    @objc private func threadFlowFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startThreadFlow() }
    }
    @objc private func openThreadsWindow() { threadsWindow.show() }
    @objc private func openMeetingsWindow() { meetingsWindow.show() }
    @objc private func showOnboarding() { onboarding.show() }
    @objc private func scrollCaptureFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startScrollCapture() }
    }

    // MARK: Preconditions

    /// API key + Screen Recording permission. Shows the right prompt and returns false when missing.
    private func preflight() -> Bool {
        guard APIKeyStore.readKey() != nil else { openSettings(); return false }
        guard CaptureService.hasPermission else {
            _ = CGRequestScreenCaptureAccess()
            notify(tr("Cần quyền Screen Recording", "Screen Recording permission needed"),
                   tr("Mở Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Ghi màn hình, bật SnapReply, rồi mở lại app.",
                      "Open System Settings → Privacy & Security → Screen Recording, enable SnapReply, then reopen the app."))
            return false
        }
        return true
    }

    private func presentResult(for imageURL: URL) {
        let vm = QuickReplyViewModel()
        vm.onConverted = { [weak self] thread in self?.threadsWindow.show(select: thread) }
        panelController.show(vm: vm)
        vm.begin(imageURL: imageURL)
    }

    // MARK: Helpers shared by capture flows

    /// The Threads window would cover what the user wants to capture: hide it first.
    /// Returns true if it was visible (so a cancelled capture can bring it back).
    private func hideThreadsWindowForCapture() async -> Bool {
        guard threadsWindow.isVisible else { return false }
        threadsWindow.hide()
        try? await Task.sleep(nanoseconds: 200_000_000)   // let the window actually leave the screen
        return true
    }

    // MARK: Quick Reply (single region)

    private func startQuickReply() {
        if let f = scrollFinish { f(); return }
        guard !busy, preflight() else { return }
        busy = true
        panelController.close()
        Task {
            defer { busy = false }
            _ = await hideThreadsWindowForCapture()
            guard let url = await CaptureService.captureRegion() else { return }   // cancelled
            presentResult(for: url)
        }
    }

    private func startScrollCapture() {
        if let f = scrollFinish { f(); return }     // pressing the hotkey again = done
        guard !busy, preflight() else { return }
        busy = true
        panelController.close()
        Task {
            defer { busy = false }
            _ = await hideThreadsWindowForCapture()
            guard let url = await acquireScrollImage() else { return }
            presentResult(for: url)
        }
    }

    // MARK: Normal mode (threads)

    private func startThreadFlow() {
        if let f = scrollFinish { f(); return }
        if threadPicker.isVisible { threadPicker.close(); return }
        guard !busy, preflight() else { return }
        busy = true
        panelController.close()
        threadsWindow.hide()          // the hotkey hides the Threads window and goes straight on to the picker
        threadPicker.show { [weak self] choice in
            guard let self else { return }
            Task {
                defer { self.busy = false }
                switch choice {
                case .cancel:
                    return
                case .open(let thread):
                    self.threadsWindow.show(select: thread)
                case .capture(let thread, let scroll):
                    await self.captureAndIngest(into: thread, scroll: scroll)
                case .newThread(let scroll):
                    await self.captureAndIngest(into: nil, scroll: scroll)
                }
            }
        }
    }

    /// "Capture" button inside the thread window.
    private func captureIntoThread(_ thread: ChatThread, scroll: Bool) {
        guard !busy, preflight() else { return }
        busy = true
        Task {
            defer { busy = false }
            let wasVisible = await hideThreadsWindowForCapture()
            await captureAndIngest(into: thread, scroll: scroll, restoreWindowIfCancelled: wasVisible)
        }
    }

    /// Captures first; the thread is created only if a capture was actually taken.
    private func captureAndIngest(into thread: ChatThread?, scroll: Bool, restoreWindowIfCancelled: Bool = false) async {
        let url: URL? = scroll ? await acquireScrollImage() : await CaptureService.captureRegion()
        guard let url else {
            if restoreWindowIfCancelled { threadsWindow.show(select: thread) }   // cancelled: bring the window back
            return
        }
        let target = thread ?? ThreadStore.shared.createThread()
        ThreadsController.shared.ingest(imageURL: url, into: target)
        threadsWindow.show(select: target)
    }

    // MARK: Scroll capture (select region, scroll, stitch)

    /// Region selection → recording with live preview → stitched PNG. nil when cancelled/failed.
    private func acquireScrollImage() async -> URL? {
        guard let selection = await RegionSelector.select() else { return nil }
        let session = ScrollCaptureSession()
        do {
            try await session.start(selection: selection)
        } catch {
            notify(tr("Không bắt đầu ghi được", "Could not start recording"), error.localizedDescription)
            return nil
        }
        let image: CGImage? = await withCheckedContinuation { (cont: CheckedContinuation<CGImage?, Never>) in
            var finished = false
            let complete: (Bool) -> Void = { [weak self] done in
                guard !finished else { return }
                finished = true
                self?.scrollFinish = nil
                self?.hud.close()
                if done { Task { cont.resume(returning: await session.finish()) } }
                else { session.cancel(); cont.resume(returning: nil) }
            }
            scrollFinish = { complete(true) }
            hud.show(session: session, near: selection.rect, screen: selection.screen,
                     onDone: { complete(true) }, onCancel: { complete(false) })
        }
        guard let image, let url = ImageWriter.writePNG(image) else {
            if image == nil { return nil }
            notify(tr("Không ghép được ảnh", "Could not build the image"), "")
            return nil
        }
        return url
    }

    // MARK: Settings window

    @objc private func openSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView())
            let w = NSWindow(contentViewController: host)
            w.title = tr("SnapReply — Cài đặt", "SnapReply — Settings")
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func notify(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "OK")
        a.runModal()
    }
}
