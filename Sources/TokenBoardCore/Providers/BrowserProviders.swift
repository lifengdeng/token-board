import Foundation

enum BrowserProviderSupport {
    static let refreshErrorMessages: [String: String] = [
        "permission": "请在用量页打开 Token Board 扩展，点「授权并同步」。",
        "login": "登录状态已失效。请在已连接的 Chrome 个人资料中重新登录。",
        "usage": "用量页暂未返回可读取的额度。可以稍后刷新。",
        "identity": "未能核验当前 Chrome 中的账号。请核对网页头像中的账号。",
        "binding": "请在账号设置中重新连接此账号。",
        "browser": "请确认已连接的 Chrome 个人资料有一个打开的窗口。",
        "offline": "请打开已连接此账号的 Chrome 个人资料，并确认启用最新版 Token Board 扩展。",
        "timeout": "等待 Chrome 扩展刷新超时。请确认扩展已启用且网络正常。"
    ]

    static func fetch(
        account: Account,
        bridge: LocalBridgeServer?,
        requestBrowserRefresh: Bool
    ) async throws -> QuotaSnapshot {
        if requestBrowserRefresh, let bridge {
            guard TBValidation.isAccountID(account.browserProfile),
                  TBValidation.isAccountID(account.pairCode) else {
                throw TBError.message("请在账号设置中重新连接 \(account.provider.displayName)。")
            }
            let state = await bridge.requestBrowserRefresh(
                profile: account.browserProfile,
                source: account.provider,
                accountID: account.id
            )
            if state != "ok" {
                throw TBError.message(refreshErrorMessages[state] ?? "未收到 Chrome 扩展的刷新结果。请确认已启用最新版 Token Board 扩展。")
            }
        }

        if let snapURL = try? DataDirectory.snapshotFileURL(accountID: account.id),
           let snap = DataDirectory.readJSON(QuotaSnapshot.self, from: snapURL),
           snap.hasData {
            return snap
        }

        // Fallback for legacy Incoming directory during smooth migration
        if let legacy = readLegacyIncoming(account: account) {
            return legacy
        }
        throw TBError.message("等待 Chrome 扩展从官方用量页同步。")
    }

    private static func readLegacyIncoming(account: Account) -> QuotaSnapshot? {
        let sources: [String] = account.provider == .gemini ? ["gemini", "googleOne"] : [account.provider.rawValue]
        let expectedIdentity = TBValidation.normalizedIdentity(account.identity)
        var merged: QuotaSnapshot?
        for src in sources {
            guard let url = try? DataDirectory.legacyIncomingFileURL(accountID: account.id, source: src),
                  let snap = DataDirectory.readJSON(QuotaSnapshot.self, from: url),
                  snap.hasData else { continue }
            let snapIdentity = TBValidation.normalizedIdentity(snap.identity ?? "")
            guard expectedIdentity.isEmpty || snapIdentity == expectedIdentity else { continue }
            if account.provider == .gemini {
                merged = BrowserReadingConverter.mergeGemini(existing: merged, incoming: snap, incomingSource: src)
            } else {
                merged = snap
            }
        }
        return merged
    }
}

public struct CursorProvider: ProviderAdapter {
    public let id: ProviderID = .cursor
    public init() {}

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        try await BrowserProviderSupport.fetch(account: account, bridge: bridge, requestBrowserRefresh: requestBrowserRefresh)
    }

    public func cleanup(accountID: String) async {
        // Remove any legacy Cursor Refresh files if present
        let refreshRoot = DataDirectory.rootURL().appendingPathComponent("Cursor Refresh", isDirectory: true)
        if let profiles = try? FileManager.default.contentsOfDirectory(at: refreshRoot, includingPropertiesForKeys: nil) {
            for profileDir in profiles {
                try? FileManager.default.removeItem(at: profileDir.appendingPathComponent("\(accountID).json"))
            }
        }
    }
}

public struct GrokProvider: ProviderAdapter {
    public let id: ProviderID = .grok
    public init() {}

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        try await BrowserProviderSupport.fetch(account: account, bridge: bridge, requestBrowserRefresh: requestBrowserRefresh)
    }
}

public struct WorkBuddyProvider: ProviderAdapter {
    public let id: ProviderID = .workbuddy
    public init() {}

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        try await BrowserProviderSupport.fetch(account: account, bridge: bridge, requestBrowserRefresh: requestBrowserRefresh)
    }
}
