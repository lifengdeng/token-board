import Foundation

public enum TBError: LocalizedError, Sendable, Equatable {
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

public enum TBValidation {
    public static func isAccountID(_ value: String?) -> Bool {
        guard let value, value.count == 36 else { return false }
        return UUID(uuidString: value) != nil
    }

    public static func normalizedIdentity(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func parseFiniteDouble(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    public static func isValidBrowserIdentity(_ identity: String, allowPhone: Bool) -> Bool {
        guard !identity.isEmpty, identity.count <= 254 else { return false }
        let pattern = allowPhone
            ? #"^(?:[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}|1[3-9][0-9](?:[0-9]{4}|[*]{4})[0-9]{4})$"#
            : #"^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$"#
        return identity.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Thread-safe cached formatters to avoid repeated allocation on UI/timer ticks.
public final class TBFormatter: @unchecked Sendable {
    public static let shared = TBFormatter()

    private let lock = NSLock()
    private let decimalFormatter: NumberFormatter
    private let monetaryFormatter: NumberFormatter
    private let dayFormatter: DateFormatter
    private let monthDayFormatter: DateFormatter
    private let clockFormatters: [String: DateFormatter]
    private var dynamicClockFormatters: [String: DateFormatter] = [:]

    private init() {
        let decimal = NumberFormatter()
        decimal.numberStyle = .decimal
        decimal.maximumFractionDigits = 4
        self.decimalFormatter = decimal

        let monetary = NumberFormatter()
        monetary.numberStyle = .decimal
        monetary.minimumFractionDigits = 2
        monetary.maximumFractionDigits = 4
        self.monetaryFormatter = monetary

        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        day.isLenient = false
        self.dayFormatter = day

        let md = DateFormatter()
        md.locale = Locale(identifier: "en_US_POSIX")
        md.dateFormat = "M 月 d 日"
        self.monthDayFormatter = md

        let detailClock = DateFormatter()
        detailClock.locale = Locale(identifier: "zh_CN")
        detailClock.dateFormat = "M 月 d 日 HH:mm"

        let compactClock = DateFormatter()
        compactClock.locale = Locale(identifier: "zh_CN")
        compactClock.dateFormat = "M/d HH:mm"

        self.clockFormatters = [
            "M 月 d 日 HH:mm": detailClock,
            "M/d HH:mm": compactClock
        ]
    }

    public func formatAmount(_ amount: BalanceAmount) -> String {
        lock.lock()
        defer { lock.unlock() }
        let monetary = amount.unit == "CNY" || amount.unit == "USD"
        let display: String
        if let parsed = TBValidation.parseFiniteDouble(amount.value) {
            let formatter = monetary ? monetaryFormatter : decimalFormatter
            display = formatter.string(from: NSNumber(value: parsed)) ?? amount.value
        } else {
            display = amount.value
        }
        if amount.unit == "CNY" { return "¥" + display }
        if amount.unit == "USD" { return "US$" + display }
        return display
    }

    public func formatPercent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    public func formatClock(epoch: Double, format: String = "M 月 d 日 HH:mm") -> String {
        guard epoch > 0 else { return "" }
        lock.lock()
        defer { lock.unlock() }
        let formatter: DateFormatter
        if let cached = clockFormatters[format] ?? dynamicClockFormatters[format] {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.locale = Locale(identifier: "zh_CN")
            created.dateFormat = format
            dynamicClockFormatters[format] = created
            formatter = created
        }
        return formatter.string(from: Date(timeIntervalSince1970: epoch))
    }

    public func parseDay(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return dayFormatter.date(from: text)
    }

    public func formatDay(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dayFormatter.string(from: date)
    }

    public func weeklyResetText(snapshot: QuotaSnapshot?, now: TimeInterval = Date().timeIntervalSince1970) -> String {
        guard let snapshot else { return "" }
        for window in snapshot.windows where window.label == "本周" {
            let reset = window.resetsAt
            guard reset > 0 else { return "" }
            let remaining = reset - now
            if remaining <= 0 { return "周额度待更新" }
            if remaining < 60 { return "周重置 <1分钟" }
            let minutes = Int(remaining / 60)
            if minutes >= 1440 {
                return "周重置 \(minutes / 1440)天\((minutes / 60) % 24)小时"
            }
            if minutes >= 60 {
                return "周重置 \(minutes / 60)小时\(minutes % 60)分钟"
            }
            return "周重置 \(minutes)分钟"
        }
        return ""
    }

    public func renewalText(account: Account, snapshot: QuotaSnapshot?, countdown: Bool, today: Date = Date()) -> String {
        var day = account.renewal
        var automatic = account.autoRenew
        if day.isEmpty, let expiration = snapshot?.expiration, !expiration.isEmpty {
            day = expiration
            automatic = false
        }
        guard let date = parseDay(day) else { return "" }
        lock.lock()
        let formattedDate = monthDayFormatter.string(from: date)
        lock.unlock()
        let prefix = automatic ? "续费" : "有效至"
        let display = "\(prefix) \(formattedDate)"
        guard countdown else { return display }
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: today)
        let days = calendar.dateComponents([.day], from: startOfToday, to: date).day ?? 0
        if days < 0 { return display + " · 待核对" }
        if days == 0 { return display + " · 今天" }
        return "\(display) · \(days) 天后"
    }

    public func parseISO8601(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        let standard = ISO8601DateFormatter()
        if let date = standard.date(from: value) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value)
    }
}
