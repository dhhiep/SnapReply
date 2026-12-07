import SwiftUI

/// Provider + model dropdowns (Claude Code / Codex / OpenAI API). The choice is global and remembered.
struct ProviderPickerRow: View {
    @AppStorage(ProviderSelection.providerKey) private var providerRaw = ProviderID.openai.rawValue
    @AppStorage(ProviderSelection.modelKey(.openai)) private var openaiModel = ""
    @AppStorage(ProviderSelection.modelKey(.claude)) private var claudeModel = ""
    @AppStorage(ProviderSelection.modelKey(.codex)) private var codexModel = ""
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    private var provider: ProviderID { ProviderID(rawValue: providerRaw) ?? .openai }

    private var modelBinding: Binding<String> {
        switch provider {
        case .openai: return Binding(get: { openaiModel.isEmpty ? AppSettings.model : openaiModel }, set: { openaiModel = $0 })
        case .claude: return Binding(get: { claudeModel.isEmpty ? ProviderID.defaultModel : claudeModel }, set: { claudeModel = $0 })
        case .codex: return Binding(get: { ProviderSelection.storedModel(.codex) }, set: { codexModel = $0 })
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Picker("", selection: $providerRaw) {
                ForEach(ProviderID.allCases, id: \.rawValue) { p in
                    Text(p.title + ProviderAvailability.statusText(p)).tag(p.rawValue)
                        .disabled(!ProviderAvailability.isAvailable(p))
                }
            }
            .labelsHidden().fixedSize()
            Picker("", selection: modelBinding) {
                ForEach(ProviderSelection.models(for: provider), id: \.self) { m in
                    Text(m == ProviderID.defaultModel ? tr("Mặc định", "Default") : (provider == .openai ? ModelPricing.label(m) : m)).tag(m)
                }
            }
            .labelsHidden().fixedSize()
        }
    }
}

/// Compact single-button version for tight layouts: one menu listing every provider with its models.
struct ProviderMenu: View {
    @AppStorage(ProviderSelection.providerKey) private var providerRaw = ProviderID.openai.rawValue
    @AppStorage(ProviderSelection.modelKey(.openai)) private var openaiModel = ""
    @AppStorage(ProviderSelection.modelKey(.claude)) private var claudeModel = ""
    @AppStorage(ProviderSelection.modelKey(.codex)) private var codexModel = ""
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.vi.rawValue

    private func model(of p: ProviderID) -> String {
        switch p {
        case .openai: return openaiModel.isEmpty ? AppSettings.model : openaiModel
        case .claude: return claudeModel.isEmpty ? ProviderID.defaultModel : claudeModel
        case .codex: return ProviderSelection.storedModel(.codex)
        }
    }

    private var current: ProviderSelection {
        let p = ProviderID(rawValue: providerRaw) ?? .openai
        return ProviderSelection(provider: p, model: model(of: p))
    }

    private func choose(_ p: ProviderID, _ m: String) {
        providerRaw = p.rawValue
        switch p {
        case .openai: openaiModel = m
        case .claude: claudeModel = m
        case .codex: codexModel = m
        }
    }

    private func name(_ m: String) -> String { m == ProviderID.defaultModel ? tr("Mặc định", "Default") : m }

    var body: some View {
        Menu {
            ForEach(ProviderID.allCases, id: \.rawValue) { p in
                Section(p.title + ProviderAvailability.statusText(p)) {
                    ForEach(ProviderSelection.models(for: p), id: \.self) { m in
                        Button { choose(p, m) } label: {
                            let title = p == .openai ? ModelPricing.label(m) : name(m)
                            if current.provider == p && current.model == m { Label(title, systemImage: "checkmark") }
                            else { Text(title) }
                        }
                        .disabled(!ProviderAvailability.isAvailable(p))
                    }
                }
            }
        } label: {
            Text(current.model == ProviderID.defaultModel ? current.provider.title : "\(current.provider.title) · \(current.model)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .menuIndicator(.visible)
        .frame(maxWidth: 210)
        .fixedSize(horizontal: true, vertical: false)
        .help(tr("Chọn provider và model", "Choose provider and model"))
    }
}
