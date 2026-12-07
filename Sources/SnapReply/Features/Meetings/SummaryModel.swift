import SwiftUI

/// Provider + model used only for session summaries; "same as chat" (the default) follows the composer's choice.
enum SummaryModel {
    static let providerKey = "meetingSummaryProvider"      // "" = same as chat
    static let modelKey = "meetingSummaryModel"

    /// nil = follow the chat selection.
    static var selection: ProviderSelection? {
        let d = UserDefaults.standard
        guard let raw = d.string(forKey: providerKey), let p = ProviderID(rawValue: raw) else { return nil }
        let m = d.string(forKey: modelKey) ?? ""
        return ProviderSelection(provider: p, model: m.isEmpty ? (p == .openai ? AppSettings.model : ProviderID.defaultModel) : m)
    }

    /// What a summary will actually use.
    static var effective: ProviderSelection { selection ?? ProviderSelection.current }

    static func set(_ sel: ProviderSelection?) {
        let d = UserDefaults.standard
        if let sel {
            d.set(sel.provider.rawValue, forKey: providerKey)
            d.set(sel.model, forKey: modelKey)
        } else {
            d.removeObject(forKey: providerKey)
            d.removeObject(forKey: modelKey)
        }
    }
}

/// Menu in the summary popup to pick the summary model (providers and models, OpenAI ones with prices).
struct SummaryModelMenu: View {
    @AppStorage(SummaryModel.providerKey) private var providerRaw = ""
    @AppStorage(SummaryModel.modelKey) private var modelRaw = ""

    private var current: ProviderSelection { SummaryModel.effective }
    private var followsChat: Bool { providerRaw.isEmpty }

    private func title(_ p: ProviderID, _ m: String) -> String {
        if p == .openai { return ModelPricing.label(m) }
        return m == ProviderID.defaultModel ? tr("Mặc định", "Default") : m
    }

    var body: some View {
        Menu {
            Button { SummaryModel.set(nil) } label: {
                if followsChat { Label(tr("Giống chat (mặc định)", "Same as chat (default)"), systemImage: "checkmark") }
                else { Text(tr("Giống chat (mặc định)", "Same as chat (default)")) }
            }
            ForEach(ProviderID.allCases, id: \.rawValue) { p in
                Section(p.title + ProviderAvailability.statusText(p)) {
                    ForEach(ProviderSelection.models(for: p), id: \.self) { m in
                        Button { SummaryModel.set(ProviderSelection(provider: p, model: m)) } label: {
                            if !followsChat, current.provider == p, current.model == m { Label(title(p, m), systemImage: "checkmark") }
                            else { Text(title(p, m)) }
                        }
                        .disabled(!ProviderAvailability.isAvailable(p))
                    }
                }
            }
        } label: {
            Label(tr("Model tóm tắt: ", "Summary model: ") + (followsChat ? tr("giống chat · ", "same as chat · ") : "") + current.label,
                  systemImage: "cpu")
                .font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help(tr("Chọn model riêng cho tóm tắt (ví dụ model mạnh hơn). Không ảnh hưởng chat hay dịch.",
                 "Pick a separate model for summaries (e.g. a stronger one). Does not affect chat or translation."))
    }
}
