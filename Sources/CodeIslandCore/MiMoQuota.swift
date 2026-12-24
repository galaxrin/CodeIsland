import Foundation

/// One snapshot of the MiMo platform quota: cash balance plus Token Plan
/// usage. Mirrors what MiMoBal shows (balance / plan / month percent).
public struct MiMoQuotaSnapshot: Equatable, Sendable {
    /// Account balance in `currency` units (string from the API, parsed).
    public let balance: Double
    public let cashBalance: Double
    public let giftBalance: Double
    public let frozenBalance: Double
    /// ISO 4217 code from the API ("CNY").
    public let currency: String

    /// 0…100. Month window and plan-total window from `tokenPlan/usage`.
    public let monthPercent: Double
    public let planPercent: Double
    public let monthUsed: Double
    public let monthLimit: Double
    public let planUsed: Double
    public let planLimit: Double

    public let planName: String?
    public let planPeriodEnd: Date?
    public let fetchedAt: Date

    public init(
        balance: Double,
        cashBalance: Double = 0,
        giftBalance: Double = 0,
        frozenBalance: Double = 0,
        currency: String = "CNY",
        monthPercent: Double,
        planPercent: Double,
        monthUsed: Double = 0,
        monthLimit: Double = 0,
        planUsed: Double = 0,
        planLimit: Double = 0,
        planName: String? = nil,
        planPeriodEnd: Date? = nil,
        fetchedAt: Date = Date()
    ) {
        self.balance = balance
        self.cashBalance = cashBalance
        self.giftBalance = giftBalance
        self.frozenBalance = frozenBalance
        self.currency = currency
        self.monthPercent = monthPercent
        self.planPercent = planPercent
        self.monthUsed = monthUsed
        self.monthLimit = monthLimit
        self.planUsed = planUsed
        self.planLimit = planLimit
        self.planName = planName
        self.planPeriodEnd = planPeriodEnd
        self.fetchedAt = fetchedAt
    }

    public enum ParseError: Error, Equatable {
        case malformed
    }

    /// Parse the three platform payloads MiMoBal uses. `detail` may be null
    /// when only balance+usage are on hand.
    public static func parse(
        balance: Data,
        usage: Data,
        detail: Data?,
        fetchedAt: Date = Date()
    ) throws -> MiMoQuotaSnapshot {
        guard let b = try? JSONSerialization.jsonObject(with: balance) as? [String: Any],
              let u = try? JSONSerialization.jsonObject(with: usage) as? [String: Any]
        else { throw ParseError.malformed }

        // Platform envelope: {"code":0,"data":{…}} — fall back to the body
        // itself when the caller already unwrapped `data`.
        let bData = (b["data"] as? [String: Any]) ?? b
        let uData = (u["data"] as? [String: Any]) ?? u

        let monthItem = firstItem(uData["monthUsage"])
        let planItem = firstItem(uData["usage"])

        let currency = (bData["currency"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "CNY"
        let planName = (detailJSON(detail)?["planName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let periodEnd = parseDateTime(detailJSON(detail)?["currentPeriodEnd"])

        return MiMoQuotaSnapshot(
            balance: number(bData["balance"]) ?? 0,
            cashBalance: number(bData["cashBalance"]) ?? 0,
            giftBalance: number(bData["giftBalance"]) ?? 0,
            frozenBalance: number(bData["frozenBalance"]) ?? 0,
            currency: currency,
            monthPercent: usagePercent(monthItem),
            planPercent: usagePercent(planItem),
            monthUsed: number(monthItem["used"]) ?? 0,
            monthLimit: number(monthItem["limit"]) ?? 0,
            planUsed: number(planItem["used"]) ?? 0,
            planLimit: number(planItem["limit"]) ?? 0,
            planName: planName,
            planPeriodEnd: periodEnd,
            fetchedAt: fetchedAt
        )
    }

    /// The hero number the collapsed chip shows: plan-total usage.
    public var chipPercent: Double { planPercent }

    /// Token Plan percents keep two decimals ("8.57%") — the platform reports
    /// 0…1 fractions where the third digit is real usage, not noise.
    public static func percentText(_ value: Double) -> String {
        String(format: "%.2f%%", value)
    }

    /// "¥0.19" / "USD 12.00".
    public func moneyText(_ value: Double? = nil) -> String {
        let v = value ?? balance
        let prefix = currency == "CNY" ? "¥" : "\(currency) "
        return prefix + Self.formatMoney(v)
    }

    /// Footer: "¥0.19 · Standard 8.57% · 本月 7.86%".
    public func summaryLine(l10nMonth: String) -> String {
        var parts = [moneyText()]
        if let planName, !planName.isEmpty {
            parts.append("\(planName) \(Self.percentText(planPercent))")
        } else {
            parts.append(Self.percentText(planPercent))
        }
        parts.append("\(l10nMonth) \(Self.percentText(monthPercent))")
        return parts.joined(separator: " · ")
    }

    /// Full tooltip: every number MiMoBal lists on the hero + plan rows.
    public func detailText(currencyHint: String? = nil) -> String {
        let cur = currencyHint ?? (currency == "CNY" ? "¥" : currency + " ")
        var lines = [
            "MiMo",
            "  \(cur)\(Self.formatMoney(balance))  cash \(cur)\(Self.formatMoney(cashBalance))  gift \(cur)\(Self.formatMoney(giftBalance))",
            "  plan \(Self.percentText(planPercent))  \(Self.formatTokens(planUsed)) / \(Self.formatTokens(planLimit))",
            "  month \(Self.percentText(monthPercent))  \(Self.formatTokens(monthUsed)) / \(Self.formatTokens(monthLimit))",
        ]
        if let planName, !planName.isEmpty {
            lines.insert("  \(planName)", at: 1)
        }
        if let planPeriodEnd {
            let day = planPeriodEnd.formatted(date: .numeric, time: .omitted)
            lines.append("  ends \(day)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - field helpers

    private static func detailJSON(_ data: Data?) -> [String: Any]? {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (obj["data"] as? [String: Any]) ?? obj
    }

    /// `usage.monthUsage` / `usage.usage` are `{percent, items:[…]}` — take
    /// the first item (MiMoBal does the same).
    private static func firstItem(_ any: Any?) -> [String: Any] {
        guard let obj = any as? [String: Any] else { return [:] }
        if let items = obj["items"] as? [[String: Any]], let first = items.first { return first.merging(obj) { a, _ in a } }
        return obj
    }

    /// API returns 0…1 fractions; accept 0…100 too (MiMoBal `pct100`).
    private static func percent100(_ any: Any?) -> Double? {
        guard let x = number(any), x.isFinite, x >= 0 else { return nil }
        return x <= 1 ? x * 100 : x
    }

    /// Prefer `used / limit`: the API's `percent` field is rounded to a whole
    /// percent (0.08 for 7.86%), so it is only a fallback when there is no
    /// usable ratio.
    private static func usagePercent(_ item: [String: Any]) -> Double {
        let used = number(item["used"]) ?? 0
        let limit = number(item["limit"]) ?? 0
        if limit > 0 { return min(100, 100 * used / limit) }
        return percent100(item["percent"]) ?? 0
    }

    private static func number(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber: return n.doubleValue
        case let s as String:
            return s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces).isEmpty
                ? nil
                : Double(s.replacingOccurrences(of: ",", with: ""))
        default: return nil
        }
    }

    /// "2027-01-22 23:59:59" (platform detail) or epoch seconds/millis.
    private static func parseDateTime(_ any: Any?) -> Date? {
        if let n = number(any) {
            // 0 / null means no end date.
            if n == 0 { return nil }
            let ms = n > 1e12 ? n : n * 1000
            return Date(timeIntervalSince1970: ms / 1000)
        }
        guard let s = any as? String, !s.isEmpty, s != "—" else { return nil }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone.current
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            fmt.dateFormat = format
            if let d = fmt.date(from: s) { return d }
        }
        // ISO 8601 fallback.
        return ISO8601DateFormatter().date(from: s)
    }

    /// "12.34" — two decimals, trailing zeros kept for money.
    private static func formatMoney(_ v: Double) -> String {
        String(format: "%.2f", v)
    }

    /// 864326008 → "864.33M".
    private static func formatTokens(_ v: Double) -> String {
        for (unit, div) in [("B", 1e9), ("M", 1e6), ("K", 1e3)] {
            if v >= div { return String(format: "%.2f%@", v / div, unit) }
        }
        return String(format: "%.0f", v)
    }
}
