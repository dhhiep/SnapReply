import Foundation

/// OpenAI list prices in USD per 1M tokens (Standard tier), shown next to model names in the pickers.
/// Source: https://developers.openai.com/api/docs/pricing, read on 2026-12-08. Prices change and models get retired, so
/// treat this table as a convenience, not a bill: update it from that page when OpenAI changes its prices.
/// `deprecated` mirrors the flag on that page (the model will be shut down; calls may already fail with 404).
enum ModelPricing {
    struct Price: Equatable {
        var input: Double
        var output: Double
        var deprecated: Bool
    }

    static let table: [String: Price] = [
        "gpt-6.2-astra": Price(input: 8, output: 40, deprecated: false),
        "gpt-6.2-sol": Price(input: 2, output: 10, deprecated: false),
        "gpt-6-astra": Price(input: 10, output: 50, deprecated: false),
        "gpt-6.1-sol": Price(input: 2, output: 10, deprecated: false),
        "gpt-6.1-terra": Price(input: 1, output: 5, deprecated: false),
        "gpt-6-luna": Price(input: 0.1, output: 0.5, deprecated: false),
        "gpt-6-sol": Price(input: 2, output: 10, deprecated: false),
        "gpt-5.6-sol": Price(input: 5, output: 30, deprecated: false),
        "gpt-5.6-terra": Price(input: 2, output: 12, deprecated: false),
        "gpt-5.6-luna": Price(input: 0.2, output: 1.2, deprecated: false),
        "gpt-5.5": Price(input: 5, output: 30, deprecated: false),
        "gpt-5.5-pro": Price(input: 30, output: 180, deprecated: false),
        "gpt-5.4": Price(input: 2.5, output: 15, deprecated: false),
        "gpt-5.4-mini": Price(input: 0.75, output: 4.5, deprecated: false),
        "gpt-5.4-nano": Price(input: 0.2, output: 1.25, deprecated: true),
        "gpt-5.4-pro": Price(input: 30, output: 180, deprecated: false),
        "gpt-5.2": Price(input: 1.75, output: 14, deprecated: false),
        "gpt-5.2-pro": Price(input: 21, output: 168, deprecated: false),
        "gpt-5.1": Price(input: 1.25, output: 10, deprecated: true),
        "gpt-5": Price(input: 1.25, output: 10, deprecated: true),
        "gpt-5-mini": Price(input: 0.25, output: 2, deprecated: true),
        "gpt-5-nano": Price(input: 0.05, output: 0.4, deprecated: true),
        "gpt-5-pro": Price(input: 15, output: 120, deprecated: true),
        "gpt-4.1": Price(input: 2, output: 8, deprecated: true),
        "gpt-4.1-mini": Price(input: 0.4, output: 1.6, deprecated: true),
        "gpt-4o": Price(input: 2.5, output: 10, deprecated: true),
        "gpt-4o-mini": Price(input: 0.15, output: 0.6, deprecated: true),
        "o3-pro": Price(input: 20, output: 80, deprecated: true),
        "o3": Price(input: 2, output: 8, deprecated: true),
        "gpt-6.2-astra-healthcare": Price(input: 8, output: 40, deprecated: false),
        "gpt-6.2-sol-healthcare": Price(input: 2, output: 10, deprecated: false),
        "gpt-6-astra-healthcare": Price(input: 10, output: 50, deprecated: false),
        "gpt-6.1-sol-healthcare": Price(input: 2, output: 10, deprecated: false),
    ]

    /// Finds the price for a model id, ignoring a dated snapshot suffix (`gpt-4.1-2025-04-14` -> `gpt-4.1`).
    static func price(for id: String) -> Price? {
        if let p = table[id] { return p }
        if let r = id.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) { return table[String(id[..<r.lowerBound])] }
        return nil
    }

    /// "$0.75", "$10", "$0.025": two decimals, three only when needed.
    static func money(_ v: Double) -> String {
        if v == v.rounded() { return "$\(Int(v))" }
        let two = String(format: "%.2f", v)
        if abs(Double(two)! - v) < 1e-9 { return "$" + two }
        return "$" + String(format: "%.3f", v)
    }

    /// Menu label: `gpt-5.4-mini · $0.75 / $4.50`, with ⚠︎ for models OpenAI marks deprecated. Unknown models keep their plain id.
    static func label(_ id: String) -> String {
        guard let p = price(for: id) else { return id }
        return "\(id)  ·  \(money(p.input)) / \(money(p.output))" + (p.deprecated ? "  ⚠︎" : "")
    }

    static let footnote = tr("Giá USD / 1M token (input / output), bảng Standard của OpenAI, đọc ngày 2026-12-08. ⚠︎ = OpenAI đã đánh dấu deprecated (sắp ngừng).",
                             "USD per 1M tokens (input / output), OpenAI Standard tier, read 2026-12-08. ⚠︎ = marked deprecated by OpenAI (being retired).")
}
