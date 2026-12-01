import Foundation

private struct PersistedStorePayload: Codable {
    var version: Int
    var accounts: [Account]
    var preferences: Preferences
}

private struct RawStoreEnvelope: Decodable {
    var accounts: [LossyAccount]?
    var preferences: Preferences?
}

private struct LossyAccount: Decodable {
    let value: Account?
    init(from decoder: Decoder) {
        self.value = try? Account(from: decoder)
    }
}

@MainActor
public final class AccountStore: ObservableObject {
    public let demo: Bool
    @Published public var accounts: [Account] = []
    @Published public var snapshots: [String: QuotaSnapshot] = [:]
    @Published public var errors: [String: String] = [:]
    @Published public var preferences: Preferences = Preferences()

    public init(demo: Bool = false) {
        self.demo = demo
        if demo {
            populateDemo()
        } else {
            loadFromDisk()
        }
    }

    public func account(id: String?) -> Account? {
        guard let id else { return nil }
        return accounts.first { $0.id == id }
    }

    public func snapshot(for accountID: String) -> QuotaSnapshot? {
        guard let snapshot = snapshots[accountID], let account = account(id: accountID) else {
            return nil
        }
        let source = snapshot.source ?? ""
        if account.usesAntigravityCLI {
            return source == "antigravity-cli" ? snapshot : nil
        } else if source == "antigravity" || source == "antigravity-cli" {
            return nil
        }
        return snapshot
    }

    public var visibleAccounts: [Account] {
        let visible = accounts.filter(\.visible)
        let pinned = visible.filter(\.pinned)
        let regular = visible.filter { !$0.pinned }
        return pinned + regular
    }

    public func save() throws {
        guard !demo else { return }
        let payload = PersistedStorePayload(version: 2, accounts: accounts, preferences: preferences)
        try DataDirectory.writeJSON(payload, to: DataDirectory.accountsFileURL)
    }

    public func saveSnapshot(_ snapshot: QuotaSnapshot, accountID: String) throws {
        guard account(id: accountID) != nil else {
            throw TBError.message("找不到对应账号。")
        }
        if !demo {
            let fileURL = try DataDirectory.snapshotFileURL(accountID: accountID)
            try DataDirectory.writeJSON(snapshot, to: fileURL)
        }
        snapshots[accountID] = snapshot
    }

    public func upsertAccount(_ account: Account) throws {
        let previous = accounts
        if let idx = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[idx] = account
        } else {
            accounts.append(account)
        }
        do {
            try save()
        } catch {
            accounts = previous
            throw error
        }
    }

    public func moveAccount(id: String, offset: Int) throws {
        guard let current = accounts.firstIndex(where: { $0.id == id }) else { return }
        let provider = accounts[current].provider
        var target = current
        repeat {
            target += offset
            if target < 0 || target >= accounts.count { return }
        } while accounts[target].provider != provider

        accounts.swapAt(current, target)
        do {
            try save()
        } catch {
            accounts.swapAt(current, target)
            throw error
        }
    }

    public func removeAccount(
        id: String,
        cleanup: ((Account) -> Void)? = nil
    ) throws {
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        let removed = accounts.remove(at: idx)
        do {
            try save()
        } catch {
            accounts.insert(removed, at: idx)
            throw error
        }
        snapshots.removeValue(forKey: id)
        errors.removeValue(forKey: id)
        if !demo {
            let fm = FileManager.default
            if let snapDir = try? DataDirectory.scopedDirectory("Snapshots", accountID: id) {
                try? fm.removeItem(at: snapDir)
            }
            if let incomingDir = try? DataDirectory.scopedDirectory("Incoming", accountID: id) {
                try? fm.removeItem(at: incomingDir)
            }
            cleanup?(removed)
        }
    }

    // MARK: - Loading & Legacy Migration

    private func loadFromDisk() {
        guard let data = DataDirectory.readData(from: DataDirectory.accountsFileURL),
              let envelope = try? JSONDecoder().decode(RawStoreEnvelope.self, from: data) else {
            return
        }
        if let prefs = envelope.preferences {
            self.preferences = prefs
        }
        var seen = Set<String>()
        var loaded: [Account] = []
        for entry in envelope.accounts ?? [] {
            guard var account = entry.value,
                  TBValidation.isAccountID(account.id),
                  !seen.contains(account.id) else {
                continue
            }
            seen.insert(account.id)

            // Migrate legacy browserProfile from Incoming/<id>/browserProfile.json
            if account.browserProfile.isEmpty,
               let bindingURL = try? DataDirectory.legacyIncomingFileURL(accountID: account.id, source: "browserProfile") {
                let binding = DataDirectory.readDictionary(from: bindingURL)
                if let profile = binding["profile"] as? String, TBValidation.isAccountID(profile) {
                    account.browserProfile = profile
                }
            }

            loaded.append(account)
            if let snapURL = try? DataDirectory.snapshotFileURL(accountID: account.id),
               let snap = DataDirectory.readJSON(QuotaSnapshot.self, from: snapURL),
               snap.hasData || snap.time > 0 {
                snapshots[account.id] = snap
            }
        }
        self.accounts = loaded
    }

    private func populateDemo() {
        let now = Date().timeIntervalSince1970
        let calendar = Calendar.current
        func exampleDay(_ daysLater: Int) -> String {
            guard daysLater > 0,
                  let date = calendar.date(byAdding: .day, value: daysLater, to: Date()) else { return "" }
            return TBFormatter.shared.formatDay(date)
        }

        let entries: [(Account, QuotaSnapshot)] = [
            (
                Account(provider: .chatgpt, type: .personal, name: "ChatGPT · alex", plan: "Pro 20X",
                        renewal: exampleDay(18), autoRenew: true, visible: true, pinned: true, authenticated: true),
                QuotaSnapshot(time: now, windows: [QuotaWindow(label: "本周", usedPercent: 36, resetsAt: now + 4 * 86400)], plan: "Pro 20X")
            ),
            (
                Account(provider: .chatgpt, type: .workspace, name: "Example Studio", plan: "Business",
                        autoRenew: true, visible: true, pinned: false, authenticated: true),
                QuotaSnapshot(time: now, windows: [
                    QuotaWindow(label: "5 小时", usedPercent: 82, resetsAt: now + 11800),
                    QuotaWindow(label: "本周", usedPercent: 42, resetsAt: now + 5 * 86400)
                ], plan: "Business")
            ),
            (
                Account(provider: .gemini, type: .personal, name: "Gemini", plan: "Ultra 5X",
                        renewal: exampleDay(22), autoRenew: true, visible: true, pinned: true, authenticated: true),
                QuotaSnapshot(
                    time: now,
                    windows: [
                        QuotaWindow(label: "5 小时", usedPercent: 28, resetsAt: now + 14400),
                        QuotaWindow(label: "本周", usedPercent: 9, resetsAt: now + 6 * 86400)
                    ],
                    amounts: [BalanceAmount(label: "Google One AI 积分", value: "1240", unit: "积分")],
                    plan: "Ultra 5X"
                )
            ),
            (
                Account(provider: .cursor, type: .personal, name: "Cursor", plan: "Pro",
                        autoRenew: true, visible: true, pinned: false, authenticated: true),
                QuotaSnapshot(
                    time: now,
                    windows: [
                        QuotaWindow(label: "Cursor 模型", usedPercent: 12, resetsAt: now + 7 * 86400),
                        QuotaWindow(label: "其他模型", usedPercent: 39, resetsAt: now + 7 * 86400),
                        QuotaWindow(label: "本周", usedPercent: 19, resetsAt: nil)
                    ],
                    amounts: [BalanceAmount(label: "按量消费", value: "0", unit: "USD")],
                    plan: "Pro"
                )
            ),
            (
                Account(provider: .grok, type: .personal, name: "Grok", plan: "SuperGrok",
                        autoRenew: true, visible: true, pinned: false, authenticated: true),
                QuotaSnapshot(
                    time: now,
                    windows: [QuotaWindow(label: "本周", usedPercent: 24, resetsAt: now + 3 * 86400)],
                    amounts: [BalanceAmount(label: "预付余额", value: "20", unit: "USD")],
                    plan: "SuperGrok"
                )
            ),
            (
                Account(provider: .deepseek, type: .prepaid, name: "DeepSeek API", plan: "预付费",
                        autoRenew: false, visible: true, pinned: false, authenticated: true, currency: "CNY"),
                QuotaSnapshot(
                    time: now,
                    amounts: [
                        BalanceAmount(label: "总余额", value: "86.40", unit: "CNY"),
                        BalanceAmount(label: "充值", value: "76.40", unit: "CNY"),
                        BalanceAmount(label: "赠送", value: "10", unit: "CNY")
                    ],
                    plan: "预付费"
                )
            ),
            (
                Account(provider: .claude, type: .personal, name: "Claude", plan: "Max",
                        renewal: exampleDay(13), autoRenew: true, visible: true, pinned: false, authenticated: true),
                QuotaSnapshot(time: now, windows: [
                    QuotaWindow(label: "5 小时", usedPercent: 38, resetsAt: now + 9000),
                    QuotaWindow(label: "本周", usedPercent: 21, resetsAt: now + 2 * 86400)
                ], plan: "Max")
            ),
            (
                Account(provider: .workbuddy, type: .personal, name: "WorkBuddy", plan: "标准版",
                        renewal: exampleDay(20), autoRenew: true, visible: true, pinned: false, authenticated: true),
                QuotaSnapshot(
                    time: now,
                    amounts: [BalanceAmount(label: "剩余积分", value: "2480", unit: "积分")],
                    plan: "标准版"
                )
            ),
            (
                Account(provider: .chatgpt, type: .personal, name: "备用 ChatGPT", plan: "Plus",
                        autoRenew: true, visible: false, pinned: false, authenticated: true),
                QuotaSnapshot(time: now, windows: [QuotaWindow(label: "本周", usedPercent: 11, resetsAt: now + 3 * 86400)], plan: "Plus")
            )
        ]

        for (account, snapshot) in entries {
            accounts.append(account)
            snapshots[account.id] = snapshot
        }
    }
}
