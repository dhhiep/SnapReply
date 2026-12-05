import AppKit
import SwiftUI

/// First-run guide: welcome → API key → Screen Recording → optional CLIs → shortcuts → try it.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case welcome, key, permission, providers, shortcuts, tryIt }

    var onFinish: () -> Void

    init(initialStep: Step = .welcome, onFinish: @escaping () -> Void) {
        _step = State(initialValue: initialStep)
        self.onFinish = onFinish
    }

    @State private var step: Step
    @State private var hasKey = APIKeyStore.readKey() != nil
    @State private var screenAllowed = CaptureService.hasPermission
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            progress
            Group {
                switch step {
                case .welcome: welcome
                case .key: key
                case .permission: permission
                case .providers: providers
                case .shortcuts: shortcuts
                case .tryIt: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(24)
        .frame(width: 560, height: 520)
        .onReceive(poll) { _ in
            screenAllowed = CaptureService.hasPermission
            hasKey = APIKeyStore.readKey() != nil
        }
    }

    // MARK: Chrome

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.rawValue) { s in
                Capsule().fill(s.rawValue <= step.rawValue ? Color.accentColor : Color.primary.opacity(0.15)).frame(height: 4)
            }
        }
    }

    private var footer: some View {
        HStack {
            if step != .welcome {
                Button(tr("Quay lại", "Back")) { go(-1) }
            }
            Spacer()
            if step == .tryIt {
                Button(tr("Xong", "Done")) { onFinish() }.keyboardShortcut(.defaultAction)
            } else {
                if step == .key && !hasKey || step == .permission && !screenAllowed {
                    Button(tr("Bỏ qua", "Skip")) { go(1) }
                }
                Button(step == .welcome ? tr("Bắt đầu", "Get started") : tr("Tiếp", "Next")) { go(1) }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func go(_ d: Int) {
        if let n = Step(rawValue: step.rawValue + d) { step = n }
    }

    private func title(_ vi: String, _ en: String) -> some View {
        Text(tr(vi, en)).font(.title2.weight(.semibold))
    }

    /// Inline-Markdown text (**bold**, `code`) from a translated string.
    private func md(_ s: String) -> Text {
        Text((try? AttributedString(markdown: s)) ?? AttributedString(s))
    }

    private func check(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
            .foregroundStyle(ok ? Color.green : Color.orange)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Chào mừng đến SnapReply", "Welcome to SnapReply")
            Text(tr("Chụp một đoạn tin nhắn → hiểu ý (bằng ngôn ngữ bạn chọn) → nhập ý của bạn → nhận câu trả lời ngắn, tự nhiên, lịch sự bằng ngôn ngữ cần dùng (tự copy). Mặc định: giải thích tiếng Việt, trả lời tiếng Anh; đổi trong Cài đặt → Ngôn ngữ nội dung.",
                    "Capture a message → get the gist (in the language you choose) → type your idea → receive a short, natural, polite reply in the language you need (auto-copied). Default: explain in Vietnamese, reply in English; change it in Settings → Content languages."))
            VStack(alignment: .leading, spacing: 8) {
                Label { md(tr("**Quick Reply** — chụp, thảo luận thêm, soạn trả lời ngay, không lưu.", "**Quick Reply** — capture, discuss, draft right away, nothing stored.")) } icon: { Image(systemName: "bolt") }
                Label { md(tr("**Normal mode** — theo từng thread: lịch sử, chat, tóm tắt, `/draft`, `/polish`, `/scout`.", "**Normal mode** — per-thread history, chat, summary, `/draft`, `/polish`, `/scout`.")) } icon: { Image(systemName: "bubble.left.and.bubble.right") }
                Label { md(tr("**Chụp cuộn** — ghép cả đoạn chat dài thành một ảnh.", "**Scroll capture** — stitch a long chat into one image.")) } icon: { Image(systemName: "arrow.up.and.down.text.horizontal") }
            }
            Picker(tr("Ngôn ngữ / Language", "Language / Ngôn ngữ"), selection: $language) {
                ForEach(AppLanguage.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
            }
            .onChange(of: language) { _, _ in NotificationCenter.default.post(name: .languageChanged, object: nil) }
            .fixedSize()
        }
    }

    private var key: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("OpenAI API key", "OpenAI API key")
            Text(tr("Quick Reply dùng OpenAI API để nhanh. Dán key vào ô dưới, app tự lưu. Key nằm trong cài đặt của app trên máy này.",
                    "Quick Reply uses the OpenAI API for speed. Paste your key below; it saves automatically and stays in this app's settings on this Mac."))
            APIKeyEditor { hasKey = $0 }
            check(hasKey, hasKey ? tr("Đã có key", "Key saved") : tr("Chưa có key — bạn vẫn có thể dùng Claude Code/Codex cho thread và chat.", "No key yet — you can still use Claude Code/Codex for threads and chat."))
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Quyền Ghi màn hình", "Screen Recording permission")
            Text(tr("macOS cần bạn cho phép SnapReply ghi màn hình thì mới chụp được vùng bạn chọn. App chỉ chụp khi bạn bấm phím tắt.",
                    "macOS needs your permission before SnapReply can capture the region you select. It only captures when you press a shortcut."))
            check(screenAllowed, screenAllowed ? tr("Đã được cấp quyền", "Permission granted") : tr("Chưa được cấp quyền", "Not granted yet"))
            HStack {
                Button(tr("Yêu cầu quyền", "Request permission")) { _ = CGRequestScreenCaptureAccess() }
                Button(tr("Mở Cài đặt hệ thống", "Open System Settings")) {
                    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
                }
            }
            if !screenAllowed {
                Text(tr("Bật SnapReply trong Quyền riêng tư & Bảo mật → Ghi màn hình. Sau khi bật, có thể cần thoát và mở lại app.",
                        "Turn SnapReply on under Privacy & Security → Screen Recording. After enabling, you may need to quit and reopen the app."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var providers: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Nguồn AI khác (tuỳ chọn)", "Other AI sources (optional)")
            md(tr("Trong thread và Quick Reply bạn có thể chọn Claude Code hoặc Codex (dùng gói đăng ký sẵn có, không tốn API). `/scout` đọc code cũng cần một trong hai.",
                  "In threads and Quick Reply you can pick Claude Code or Codex (uses your existing subscription, no API cost). `/scout` code reading needs one of them."))
            ForEach(ProviderID.allCases.filter { $0 != .openai }, id: \.rawValue) { p in
                check(ProviderAvailability.isAvailable(p),
                      p.title + " — " + (ProviderAvailability.isAvailable(p) ? tr("đã cài", "installed") : tr("chưa cài (bỏ qua nếu không cần)", "not installed (skip if you don't need it)")))
            }
            md(tr("Cài rồi thì đăng nhập trong terminal một lần (`claude` hoặc `codex`).", "Once installed, sign in once in a terminal (`claude` or `codex`)."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Phím tắt", "Shortcuts")
            Text(tr("Bấm vào phím để đổi (cần ít nhất một phím ⌘ ⌥ ⌃ ⇧).", "Click a shortcut to change it (needs at least one of ⌘ ⌥ ⌃ ⇧)."))
            ForEach(HotkeyAction.allCases, id: \.self) { a in
                HStack(spacing: 12) {
                    Text(a.title).frame(width: 210, alignment: .leading)   // same label width → recorders line up
                    ShortcutRecorderView(action: a)
                    Spacer(minLength: 0)
                }
            }
            Text(tr("Bạn đổi lại được bất cứ lúc nào trong Cài đặt.", "You can change these any time in Settings."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Thử ngay", "Try it now")
            Text(tr("Mở một đoạn tin nhắn tiếng Anh bất kỳ, rồi bấm \(HotkeyService.shared.shortcut(for: .quickReply).label) và kéo chọn vùng đó.",
                    "Open any English message, press \(HotkeyService.shared.shortcut(for: .quickReply).label) and drag over it."))
            VStack(alignment: .leading, spacing: 6) {
                md(tr("• Ý chính hiện ngay; tab **Thảo luận** để nói rõ thêm.", "• The gist appears right away; use the **Discuss** tab to explain more."))
                md(tr("• Gõ ý bằng tiếng Việt rồi Enter ở tab **Soạn trả lời**; câu 1 tự copy.", "• Type your idea in Vietnamese and press Enter in **Reply**; option 1 is auto-copied."))
                md(tr("• **Chuyển thành thread** nếu muốn giữ lại cuộc trao đổi.", "• **Convert to thread** to keep the conversation."))
            }
            .font(.callout)
            Text(tr("SnapReply nằm trên thanh menu (biểu tượng bong bóng chat). Mở lại hướng dẫn này từ menu đó.", "SnapReply lives in the menu bar (chat bubble icon). Reopen this guide from there."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

@MainActor
final class OnboardingWindowController {
    static let doneKey = "onboardingDone"
    private var window: NSWindow?

    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: OnboardingView { [weak self] in
                UserDefaults.standard.set(true, forKey: Self.doneKey)
                self?.window?.orderOut(nil)
            })
            let w = NSWindow(contentViewController: host)
            w.title = tr("SnapReply — Hướng dẫn", "SnapReply — Welcome")
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
