import Foundation

struct UsageTotals: Codable, Equatable {
    var calls = 0
    var inputTokens = 0
    var outputTokens = 0
    var costUSD = 0.0       // as reported by the provider (Claude Code); list-price equivalent, not what a subscription charges
}

/// Per-month usage counters per provider, kept locally (UserDefaults). Thread-safe.
final class UsageTracker: @unchecked Sendable {
    static let shared = UsageTracker()
    private static let key = "usageStats"

    private let defaults: UserDefaults
    private let now: () -> Date
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    private typealias Store = [String: [String: UsageTotals]]   // "yyyy-MM" → provider → totals

    static func monthKey(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    func record(_ provider: ProviderID, input: Int = 0, output: Int = 0, costUSD: Double = 0) {
        lock.lock(); defer { lock.unlock() }
        var store = load()
        let m = Self.monthKey(now())
        var t = store[m]?[provider.rawValue] ?? UsageTotals()
        t.calls += 1
        t.inputTokens += max(input, 0)
        t.outputTokens += max(output, 0)
        t.costUSD += max(costUSD, 0)
        store[m, default: [:]][provider.rawValue] = t
        // keep the last 12 months only
        for old in store.keys.sorted().dropLast(12) { store[old] = nil }
        save(store)
    }

    /// Reads `usage.input_tokens` / `usage.output_tokens` from a Responses API payload (or a `response` event).
    func recordOpenAI(usage: [String: Any]?) {
        guard let u = usage else { return }
        record(.openai, input: (u["input_tokens"] as? Int) ?? 0, output: (u["output_tokens"] as? Int) ?? 0)
    }

    func recordOpenAI(responseData data: Data) {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let u = j["usage"] as? [String: Any] else { return }
        recordOpenAI(usage: u)
    }

    func totals(for provider: ProviderID, month: Date? = nil) -> UsageTotals {
        lock.lock(); defer { lock.unlock() }
        return load()[Self.monthKey(month ?? now())]?[provider.rawValue] ?? UsageTotals()
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        defaults.removeObject(forKey: Self.key)
    }

    private func load() -> Store {
        guard let d = defaults.data(forKey: Self.key), let s = try? JSONDecoder().decode(Store.self, from: d) else { return [:] }
        return s
    }

    private func save(_ s: Store) {
        defaults.set(try? JSONEncoder().encode(s), forKey: Self.key)
    }

    /// "12.3K" / "1.2M" style.
    static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fK", Double(n) / 1_000)
        default: return String(format: "%.2fM", Double(n) / 1_000_000)
        }
    }
}
