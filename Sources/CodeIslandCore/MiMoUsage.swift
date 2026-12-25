import Foundation

/// One store session's assistant-token totals, read from MiMo Code's
/// `mimocode.db` — the session-list footer's per-session usage line
/// (Claude's footer shows the same kind of numbers from its transcripts).
public struct MiMoUsage: Equatable, Sendable {
    /// Card key (`mimo-<store id>`) or the store row id the totals are for.
    public let sessionId: String
    /// Billed input tokens (`$.tokens.input` summed over assistant messages).
    public let input: Double
    /// Output tokens (`$.tokens.output`).
    public let output: Double
    /// Cost in CNY (`$.cost` summed).
    public let cost: Double
    /// Input tokens per `modelID` (the footer tooltip's split).
    public let byModel: [String: Double]
    public let scannedAt: Date

    public init(
        sessionId: String,
        input: Double,
        output: Double,
        cost: Double,
        byModel: [String: Double] = [:],
        scannedAt: Date = Date()
    ) {
        self.sessionId = sessionId
        self.input = input
        self.output = output
        self.cost = cost
        self.byModel = byModel
        self.scannedAt = scannedAt
    }

    /// Nothing worth a footer line yet.
    public var isEmpty: Bool { input <= 0 && output <= 0 && cost <= 0 }

    /// Compact token count in the footer's words: 950, 32.5K, 1.4M.
    public static func tokens(_ value: Double) -> String {
        ClaudeUsageScanner.formatTokens(Int(value.rounded()))
    }

    /// "¥0.01"; a real but sub-cent cost keeps four decimals instead of
    /// rounding away to "¥0.00".
    public static func costText(_ value: Double) -> String {
        if value > 0, value < 0.01 { return String(format: "¥%.4f", value) }
        return String(format: "¥%.2f", value)
    }

    /// The line's numbers: "1.2M in · 34K out · ¥0.01" (cost only when there
    /// is any — most sessions read 0). `l10nInOut` is `usage_in_out`.
    public func numbersLine(l10nInOut: String) -> String {
        var parts = [String(format: l10nInOut, Self.tokens(input), Self.tokens(output))]
        if cost > 0 { parts.append(Self.costText(cost)) }
        return parts.joined(separator: " · ")
    }

    /// Tooltip body: the session id the totals are for, then the numbers,
    /// then the per-model input split when there is more than one.
    public func detailText(l10nInOut: String) -> String {
        var lines = ["MiMo · \(sessionId)", numbersLine(l10nInOut: l10nInOut)]
        let split = byModel.filter { $0.value > 0 }
        if split.count > 1 {
            let parts = split.sorted { $0.value > $1.value }
                .map { "\($0.key) \(Self.tokens($0.value))" }
            lines.append(parts.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }
}
