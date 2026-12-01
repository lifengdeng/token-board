import Foundation

public struct QuotaWindow: Codable, Equatable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var remaining: Double
    public var resetsAt: Double
    public var resetDate: String?

    public init(label: String, usedPercent: Double, resetsAt: Double? = nil, resetDate: String? = nil) {
        self.label = label
        self.remaining = min(100, max(0, 100 - usedPercent))
        self.resetsAt = resetsAt ?? 0
        self.resetDate = resetDate
    }

    public init(label: String, remainingPercent: Double, resetsAt: Double? = nil, resetDate: String? = nil) {
        self.label = label
        self.remaining = min(100, max(0, remainingPercent))
        self.resetsAt = resetsAt ?? 0
        self.resetDate = resetDate
    }

    enum CodingKeys: String, CodingKey {
        case label, remaining, resetsAt, resetDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.label = (try? container.decode(String.self, forKey: .label)) ?? ""
        self.remaining = min(100, max(0, (try? container.decode(Double.self, forKey: .remaining)) ?? 0))
        self.resetsAt = (try? container.decodeIfPresent(Double.self, forKey: .resetsAt)) ?? 0
        self.resetDate = try? container.decodeIfPresent(String.self, forKey: .resetDate)
    }
}

public struct BalanceAmount: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(label)-\(unit)" }
    public var label: String
    public var value: String
    public var unit: String

    public init(label: String, value: String, unit: String) {
        self.label = label
        self.value = value
        self.unit = unit
    }
}

public struct QuotaSnapshot: Codable, Equatable, Sendable {
    public var time: Double
    public var windows: [QuotaWindow]
    public var amounts: [BalanceAmount]
    public var plan: String
    public var source: String?
    public var identity: String?
    public var userID: String?
    public var accountType: String?
    public var workspaceID: String?
    public var workspaceName: String?
    public var expiration: String?

    public init(
        time: Double = Date().timeIntervalSince1970,
        windows: [QuotaWindow] = [],
        amounts: [BalanceAmount] = [],
        plan: String = "",
        source: String? = nil,
        identity: String? = nil,
        userID: String? = nil,
        accountType: String? = nil,
        workspaceID: String? = nil,
        workspaceName: String? = nil,
        expiration: String? = nil
    ) {
        self.time = time
        self.windows = windows
        self.amounts = amounts
        self.plan = plan
        self.source = source
        self.identity = identity
        self.userID = userID
        self.accountType = accountType
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.expiration = expiration
    }

    public var hasData: Bool {
        !windows.isEmpty || !amounts.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case time, windows, amounts, plan, source
        case identity, userID, accountType, workspaceID, workspaceName, expiration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.time = (try? container.decodeIfPresent(Double.self, forKey: .time)) ?? 0
        self.windows = (try? container.decodeIfPresent([QuotaWindow].self, forKey: .windows)) ?? []
        self.amounts = (try? container.decodeIfPresent([BalanceAmount].self, forKey: .amounts)) ?? []
        self.plan = (try? container.decodeIfPresent(String.self, forKey: .plan)) ?? ""
        self.source = try? container.decodeIfPresent(String.self, forKey: .source)
        self.identity = try? container.decodeIfPresent(String.self, forKey: .identity)
        self.userID = try? container.decodeIfPresent(String.self, forKey: .userID)
        self.accountType = try? container.decodeIfPresent(String.self, forKey: .accountType)
        self.workspaceID = try? container.decodeIfPresent(String.self, forKey: .workspaceID)
        self.workspaceName = try? container.decodeIfPresent(String.self, forKey: .workspaceName)
        self.expiration = try? container.decodeIfPresent(String.self, forKey: .expiration)
    }
}
