import Foundation

public struct PairingCompletion: Sendable {
    public var accountID: String
    public var provider: ProviderID
    public var pairCode: String
    public var profile: String
    public var snapshot: QuotaSnapshot

    public init(accountID: String, provider: ProviderID, pairCode: String, profile: String, snapshot: QuotaSnapshot) {
        self.accountID = accountID
        self.provider = provider
        self.pairCode = pairCode
        self.profile = profile
        self.snapshot = snapshot
    }
}

/// Coordinates real-time browser and Claude statusline messages delivered via LocalBridgeServer.
@MainActor
public final class BridgeCoordinator {
    public let store: AccountStore
    public var activeFlow: ActivePairingFlow?
    public var onPairingStateChanged: ((_ flowID: String, _ state: String) -> Void)?
    public var onPairingCompleted: ((PairingCompletion) -> Void)?
    public var onAccountSnapshotUpdated: ((_ accountID: String, _ snapshot: QuotaSnapshot) -> Void)?

    public init(store: AccountStore) {
        self.store = store
    }

    public func makeHandlers() -> BridgeHandlers {
        BridgeHandlers(
            onBrowserMessage: { [weak self] payload in
                guard let self else { return .failure("Token Board 正在关闭。") }
                return await self.handleBrowserMessage(payload)
            },
            onClaudeStatusLine: { [weak self] accountID, snapshot in
                guard let self else { return .failure("Token Board 正在关闭。") }
                return await self.handleClaudeStatusLine(accountID: accountID, snapshot: snapshot)
            }
        )
    }

    public func handleClaudeStatusLine(accountID: String, snapshot: QuotaSnapshot) async -> BridgeReply {
        guard let account = store.account(id: accountID), account.provider == .claude else {
            return .failure("找不到对应的 Claude 账号。")
        }
        do {
            try store.saveSnapshot(snapshot, accountID: accountID)
            store.errors.removeValue(forKey: accountID)
            onAccountSnapshotUpdated?(accountID, snapshot)
            return .success()
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    public func handleBrowserMessage(_ message: BrowserMessagePayload) async -> BridgeReply {
        let source = message.source ?? ""
        guard let provider = BrowserReadingConverter.provider(forSource: source) else {
            return .failure("该配对已失效。")
        }

        let isWorkBuddy = source == "workbuddy"
        let isGoogleOne = source == "googleOne"
        let identity = TBValidation.normalizedIdentity(message.identity ?? "")
        let profile = message.profile ?? ""

        // Active pairing flow check (not applicable to Google One credits)
        let currentFlow: ActivePairingFlow? = {
            guard !isGoogleOne, let flow = activeFlow, !flow.isExpired, flow.provider == provider else {
                return nil
            }
            return flow
        }()

        // State-only progress report during browser pairing
        if let flowID = message.flowID, !flowID.isEmpty {
            guard TBValidation.isAccountID(flowID), currentFlow?.flowID == flowID else {
                return .inactiveFlow
            }
            if let state = message.state, !state.isEmpty {
                guard ["ready", "login", "usage", "identity", "invalid"].contains(state) else {
                    return .failure("无法识别此连接状态。")
                }
                onPairingStateChanged?(flowID, state)
                return .success()
            }
        }

        var accountID = message.accountID ?? ""
        var pairCode = message.pairCode ?? ""
        let automatic = message.autoPair == true

        if automatic {
            guard TBValidation.isAccountID(profile),
                  TBValidation.isValidBrowserIdentity(identity, allowPhone: isWorkBuddy) else {
                return .failure("请在用量页展开头像菜单，再同步当前登录的账号。")
            }
            if let flow = currentFlow {
                accountID = flow.accountID
                pairCode = flow.pairCode
            } else if let matched = matchExistingAccount(provider: provider, identity: identity, profile: profile) {
                accountID = matched.id
                pairCode = matched.pairCode
            } else {
                return .failure("请先在 Token Board 中连接这个账号。")
            }
        }

        guard TBValidation.isAccountID(accountID),
              TBValidation.isAccountID(pairCode),
              TBValidation.isAccountID(profile) else {
            return .failure("配对码无效。")
        }

        let existing = store.account(id: accountID)
        let pending = currentFlow?.accountID == accountID
            && currentFlow?.pairCode == pairCode
            && (existing == nil || existing?.provider == provider)

        if pending && existing == nil && matchExistingAccount(provider: provider, identity: identity, profile: profile) != nil {
            return .failure("此账号已添加。要重新同步，请从账号列表点「连接」。")
        }

        if !pending {
            guard let existing, existing.provider == provider, existing.pairCode == pairCode else {
                return .failure("该配对已失效。")
            }
            if existing.usesAntigravityCLI {
                return automatic
                    ? .failure("此 Gemini 账号当前使用 Antigravity CLI 读取额度，无需浏览器同步。")
                    : .failure("该配对已失效。")
            }
        }

        let expectedIdentity = TBValidation.normalizedIdentity(existing?.identity ?? "")
        if (expectedIdentity.isEmpty && (!pending || !TBValidation.isValidBrowserIdentity(identity, allowPhone: isWorkBuddy)))
            || (!expectedIdentity.isEmpty && expectedIdentity != identity) {
            return .failure("网页当前账号未通过核验。请打开用量页的头像菜单并核对账号标识。")
        }

        if let boundProfile = existing?.browserProfile, !boundProfile.isEmpty, boundProfile != profile {
            return .failure("此账号已绑定另一个 Chrome 个人资料。")
        }

        let snapshot: QuotaSnapshot
        do {
            snapshot = try BrowserReadingConverter.buildSnapshot(from: message, identity: identity)
        } catch {
            return .failure(error.localizedDescription)
        }

        if pending {
            let merged: QuotaSnapshot = (provider == .gemini)
                ? BrowserReadingConverter.mergeGemini(existing: store.snapshots[accountID], incoming: snapshot, incomingSource: source)
                : snapshot
            let completion = PairingCompletion(
                accountID: accountID,
                provider: provider,
                pairCode: pairCode,
                profile: profile,
                snapshot: merged
            )
            activeFlow = nil
            onPairingCompleted?(completion)
            return automatic ? .success(accountID: accountID, pairCode: pairCode) : .success()
        }

        // Update existing paired account immediately in memory + disk
        guard var account = existing else {
            return .failure("该配对已失效。")
        }
        var accountChanged = false
        if account.browserProfile != profile {
            account.browserProfile = profile
            accountChanged = true
        }
        if !snapshot.plan.isEmpty && account.detectedPlan != snapshot.plan {
            account.detectedPlan = snapshot.plan
            accountChanged = true
        }
        if let rawType = snapshot.accountType, let parsed = AccountType(rawValue: rawType),
           parsed != .unclassified, account.type != parsed {
            account.type = parsed
            accountChanged = true
        }

        let finalSnapshot: QuotaSnapshot = (provider == .gemini)
            ? BrowserReadingConverter.mergeGemini(existing: store.snapshots[accountID], incoming: snapshot, incomingSource: source)
            : snapshot

        do {
            if accountChanged { try store.upsertAccount(account) }
            try store.saveSnapshot(finalSnapshot, accountID: accountID)
            store.errors.removeValue(forKey: accountID)
            onAccountSnapshotUpdated?(accountID, finalSnapshot)
            return automatic ? .success(accountID: accountID, pairCode: pairCode) : .success()
        } catch {
            return .failure("Token Board 无法保存用量。")
        }
    }

    private func matchExistingAccount(provider: ProviderID, identity: String, profile: String) -> Account? {
        let sameIdentity = store.accounts.filter {
            $0.provider == provider && TBValidation.normalizedIdentity($0.identity) == identity
        }
        if sameIdentity.count == 1 { return sameIdentity.first }
        let sameProfile = sameIdentity.filter { $0.browserProfile == profile }
        return sameProfile.count == 1 ? sameProfile.first : nil
    }
}
