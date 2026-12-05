import SwiftUI

/// Compact "VI → EN" menu: which language the AI explains in, and which language replies are written in.
struct LanguageMenu: View {
    /// Called after a change; `explainChanged` is true when the explain language was the one changed.
    var onChange: (_ explainChanged: Bool) -> Void = { _ in }

    @AppStorage(OutputLanguage.explainKey) private var explainCode = OutputLanguage.vietnamese.code
    @AppStorage(OutputLanguage.replyKey) private var replyCode = OutputLanguage.englishLanguage.code
    @AppStorage(AppSettings.languageKey) private var uiLanguage = AppLanguage.vi.rawValue

    private var explain: OutputLanguage { .named(explainCode, fallback: .vietnamese) }
    private var reply: OutputLanguage { .named(replyCode, fallback: .englishLanguage) }

    var body: some View {
        Menu {
            Picker(tr("Giải thích / dịch bằng", "Explain / translate in"), selection: Binding(
                get: { explainCode },
                set: { if $0 != explainCode { explainCode = $0; onChange(true) } }
            )) {
                ForEach(OutputLanguage.all) { Text($0.display).tag($0.code) }
            }
            .pickerStyle(.menu)
            Picker(tr("Trả lời bằng", "Write replies in"), selection: Binding(
                get: { replyCode },
                set: { if $0 != replyCode { replyCode = $0; onChange(false) } }
            )) {
                ForEach(OutputLanguage.all) { Text($0.display).tag($0.code) }
            }
            .pickerStyle(.menu)
        } label: {
            Label("\(explain.short) → \(reply.short)", systemImage: "globe")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(tr("Ngôn ngữ giải thích → ngôn ngữ trả lời", "Explain language → reply language"))
    }
}
