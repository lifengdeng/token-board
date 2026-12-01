import Foundation

public protocol ProviderAdapter: Sendable {
    var id: ProviderID { get }
    func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot
    func cleanup(accountID: String) async
}

public extension ProviderAdapter {
    func cleanup(accountID: String) async {}
}

public final class ProviderRegistry: Sendable {
    public static let shared = ProviderRegistry()

    private let adapters: [ProviderID: any ProviderAdapter]

    public init() {
        let list: [any ProviderAdapter] = [
            ChatGPTProvider(),
            GeminiProvider(),
            DeepSeekProvider(),
            ClaudeProvider(),
            WorkBuddyProvider(),
            CursorProvider(),
            GrokProvider()
        ]
        self.adapters = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    public func adapter(for provider: ProviderID) -> any ProviderAdapter {
        adapters[provider]!
    }

    public func fetchQuota(
        for account: Account,
        bridge: LocalBridgeServer?,
        requestBrowserRefresh: Bool = false
    ) async throws -> QuotaSnapshot {
        try await adapter(for: account.provider).fetchQuota(
            for: account,
            bridge: bridge,
            requestBrowserRefresh: requestBrowserRefresh
        )
    }

    public func cleanup(account: Account) async {
        await adapter(for: account.provider).cleanup(accountID: account.id)
    }
}
