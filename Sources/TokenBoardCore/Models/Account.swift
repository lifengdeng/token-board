import Foundation

public struct Account: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var provider: ProviderID
    public var type: AccountType
    public var name: String
    public var plan: String
    public var detectedPlan: String
    public var identity: String
    public var userID: String
    public var workspaceID: String
    public var workspaceName: String
    public var pairCode: String
    public var renewal: String
    public var autoRenew: Bool
    public var visible: Bool
    public var pinned: Bool
    public var authenticated: Bool
    public var connectionRevision: String
    public var lowBalance: String
    public var currency: String
    public var usageSource: UsageSource?
    public var browserProfile: String

    public init(
        id: String = UUID().uuidString,
        provider: ProviderID,
        type: AccountType = .unclassified,
        name: String = "",
        plan: String = "",
        detectedPlan: String = "",
        identity: String = "",
        userID: String = "",
        workspaceID: String = "",
        workspaceName: String = "",
        pairCode: String = "",
        renewal: String = "",
        autoRenew: Bool = false,
        visible: Bool = true,
        pinned: Bool = false,
        authenticated: Bool = false,
        connectionRevision: String = "",
        lowBalance: String = "",
        currency: String = "CNY",
        usageSource: UsageSource? = nil,
        browserProfile: String = ""
    ) {
        self.id = id
        self.provider = provider
        self.type = type
        self.name = name
        self.plan = plan
        self.detectedPlan = detectedPlan
        self.identity = identity
        self.userID = userID
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.pairCode = pairCode
        self.renewal = renewal
        self.autoRenew = autoRenew
        self.visible = visible
        self.pinned = pinned
        self.authenticated = authenticated
        self.connectionRevision = connectionRevision
        self.lowBalance = lowBalance
        self.currency = currency
        self.usageSource = usageSource
        self.browserProfile = browserProfile
    }

    public var usesAntigravityCLI: Bool {
        provider == .gemini && usageSource == .antigravityCLI
    }

    public var effectiveGeminiSource: UsageSource {
        usesAntigravityCLI ? .antigravityCLI : .geminiWeb
    }

    public var defaultDisplayName: String {
        if !identity.isEmpty { return identity }
        if !workspaceName.isEmpty { return workspaceName }
        return provider.displayName
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultDisplayName : trimmed
    }

    public func resolvedPlanName(snapshot: QuotaSnapshot?) -> String {
        if !plan.isEmpty { return plan }
        if let remote = snapshot?.plan, !remote.isEmpty { return remote }
        if !detectedPlan.isEmpty { return detectedPlan }
        return provider == .deepseek ? "预付费" : "套餐待识别"
    }

    public var sourceDescription: String {
        if usesAntigravityCLI {
            return "Antigravity CLI · Gemini 模型"
        }
        return provider.defaultSourceTitle
    }

    // MARK: - Backward-Compatible Codable + Legacy Migration

    enum CodingKeys: String, CodingKey {
        case id, provider, type, name, plan, detectedPlan, identity
        case userID, workspaceID, workspaceName, pairCode
        case renewal, autoRenew, visible, pinned, authenticated
        case connectionRevision, lowBalance, currency, usageSource
        case browserProfile
        case dashboard // Legacy key from v1 Cursor/X combined provider
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        let rawProvider = try container.decodeIfPresent(String.self, forKey: .provider) ?? ""
        let legacyDashboard = try container.decodeIfPresent(String.self, forKey: .dashboard) ?? ""

        let resolvedProvider: ProviderID
        if rawProvider == "cursor" && legacyDashboard == "x" {
            resolvedProvider = .grok
        } else if let parsed = ProviderID(rawValue: rawProvider) {
            resolvedProvider = parsed
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .provider,
                in: container,
                debugDescription: "Unknown provider: \(rawProvider)"
            )
        }

        self.id = rawID
        self.provider = resolvedProvider
        self.type = (try? container.decodeIfPresent(AccountType.self, forKey: .type)) ?? .unclassified
        self.name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.plan = (try? container.decodeIfPresent(String.self, forKey: .plan)) ?? ""
        self.detectedPlan = (try? container.decodeIfPresent(String.self, forKey: .detectedPlan)) ?? ""
        self.identity = (try? container.decodeIfPresent(String.self, forKey: .identity)) ?? ""
        self.userID = (try? container.decodeIfPresent(String.self, forKey: .userID)) ?? ""
        self.workspaceID = (try? container.decodeIfPresent(String.self, forKey: .workspaceID)) ?? ""
        self.workspaceName = (try? container.decodeIfPresent(String.self, forKey: .workspaceName)) ?? ""
        self.pairCode = (try? container.decodeIfPresent(String.self, forKey: .pairCode)) ?? ""
        self.renewal = (try? container.decodeIfPresent(String.self, forKey: .renewal)) ?? ""
        self.autoRenew = Self.decodeBool(container, key: .autoRenew, defaultValue: false)
        self.visible = Self.decodeBool(container, key: .visible, defaultValue: true)
        self.pinned = Self.decodeBool(container, key: .pinned, defaultValue: false)
        self.authenticated = Self.decodeBool(container, key: .authenticated, defaultValue: false)
        self.connectionRevision = (try? container.decodeIfPresent(String.self, forKey: .connectionRevision)) ?? ""
        self.lowBalance = (try? container.decodeIfPresent(String.self, forKey: .lowBalance)) ?? ""
        let decodedCurrency = (try? container.decodeIfPresent(String.self, forKey: .currency)) ?? ""
        self.currency = decodedCurrency.isEmpty ? "CNY" : decodedCurrency
        self.browserProfile = (try? container.decodeIfPresent(String.self, forKey: .browserProfile)) ?? ""

        // Migrate legacy "antigravity" (AXUIElement) usageSource to antigravity-cli
        if let rawSource = try? container.decodeIfPresent(String.self, forKey: .usageSource) {
            if rawSource == "antigravity" || rawSource == "antigravity-cli" {
                self.usageSource = .antigravityCLI
            } else if rawSource == "gemini" {
                self.usageSource = .geminiWeb
            } else {
                self.usageSource = nil
            }
        } else {
            self.usageSource = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(provider, forKey: .provider)
        try container.encode(type, forKey: .type)
        if !name.isEmpty { try container.encode(name, forKey: .name) }
        if !plan.isEmpty { try container.encode(plan, forKey: .plan) }
        if !detectedPlan.isEmpty { try container.encode(detectedPlan, forKey: .detectedPlan) }
        if !identity.isEmpty { try container.encode(identity, forKey: .identity) }
        if !userID.isEmpty { try container.encode(userID, forKey: .userID) }
        if !workspaceID.isEmpty { try container.encode(workspaceID, forKey: .workspaceID) }
        if !workspaceName.isEmpty { try container.encode(workspaceName, forKey: .workspaceName) }
        if !pairCode.isEmpty { try container.encode(pairCode, forKey: .pairCode) }
        if !renewal.isEmpty { try container.encode(renewal, forKey: .renewal) }
        try container.encode(autoRenew, forKey: .autoRenew)
        try container.encode(visible, forKey: .visible)
        try container.encode(pinned, forKey: .pinned)
        try container.encode(authenticated, forKey: .authenticated)
        if !connectionRevision.isEmpty { try container.encode(connectionRevision, forKey: .connectionRevision) }
        if !lowBalance.isEmpty { try container.encode(lowBalance, forKey: .lowBalance) }
        if provider == .deepseek { try container.encode(currency, forKey: .currency) }
        if let usageSource, provider == .gemini { try container.encode(usageSource, forKey: .usageSource) }
        if !browserProfile.isEmpty { try container.encode(browserProfile, forKey: .browserProfile) }
    }

    private static func decodeBool(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys,
        defaultValue: Bool
    ) -> Bool {
        if let value = try? container.decodeIfPresent(Bool.self, forKey: key) {
            return value
        }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key) {
            return intValue != 0
        }
        return defaultValue
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    public var refreshMinutes: Int
    public var refreshOnWake: Bool
    public var lowPercent: Double
    public var renewalDays: Int
    public var notify: Bool

    public init(
        refreshMinutes: Int = 15,
        refreshOnWake: Bool = true,
        lowPercent: Double = 20,
        renewalDays: Int = 3,
        notify: Bool = false
    ) {
        self.refreshMinutes = refreshMinutes
        self.refreshOnWake = refreshOnWake
        self.lowPercent = lowPercent
        self.renewalDays = renewalDays
        self.notify = notify
    }

    enum CodingKeys: String, CodingKey {
        case refreshMinutes, refreshOnWake, lowPercent, renewalDays, notify
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.refreshMinutes = max(5, min(120, (try? container.decodeIfPresent(Int.self, forKey: .refreshMinutes)) ?? 15))
        self.refreshOnWake = Self.decodeBool(container, key: .refreshOnWake, defaultValue: true)
        self.lowPercent = (try? container.decodeIfPresent(Double.self, forKey: .lowPercent)) ?? 20
        self.renewalDays = max(0, (try? container.decodeIfPresent(Int.self, forKey: .renewalDays)) ?? 3)
        self.notify = Self.decodeBool(container, key: .notify, defaultValue: false)
    }

    private static func decodeBool(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys,
        defaultValue: Bool
    ) -> Bool {
        if let value = try? container.decodeIfPresent(Bool.self, forKey: key) { return value }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key) { return intValue != 0 }
        return defaultValue
    }
}
