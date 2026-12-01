import AppKit
import Foundation
import SwiftUI
import TokenBoardCore

public enum EditorMode: Equatable, Identifiable {
    case add(initialProvider: ProviderID)
    case reconnect(accountID: String, provider: ProviderID)
    case edit(accountID: String)

    public var id: String {
        switch self {
        case .add(let p): return "add-\(p.rawValue)"
        case .reconnect(let id, _): return "reconnect-\(id)"
        case .edit(let id): return "edit-\(id)"
        }
    }
}

@MainActor
public final class AppModel: ObservableObject {
    @Published public var store: AccountStore
    @Published public var overviewAccountID: String?
    @Published public var showPreferences = false
    @Published public var refreshingIDs: Set<String> = []
    @Published public var loginPendingIDs: Set<String> = []
    @Published public var editorMode: EditorMode?
    @Published public var showExtensionGuide = false

    // Active connection state inside the add/reconnect sheet
    @Published public var connectionMessage: String = ""
    @Published public var connectionIsError: Bool = false
    @Published public var connectionBusy: Bool = false
    @Published public var activeBrowserFlowID: String?
    @Published public var activeBrowserProvider: ProviderID?

    // Notice alert banner
    @Published public var noticeTitle: String?
    @Published public var noticeBody: String = ""

    public private(set) var coordinator: BridgeCoordinator
    public private(set) var bridgeServer: LocalBridgeServer?
    private let registry = ProviderRegistry.shared

    private var refreshTimer: Timer?
    private var pendingLoginProcess: Process?
    private var pendingLoginAccountID: String?
    private var pendingLoginProvider: ProviderID?
    private var pendingBrowserExpiry: Date?
    private var pairingTimeoutTask: Task<Void, Never>?

    public var onOpenSettings: (() -> Void)?
    public var onCloseBoard: (() -> Void)?

    public init(demo: Bool = false) {
        let initialStore = AccountStore(demo: demo)
        self.store = initialStore
        self.coordinator = BridgeCoordinator(store: initialStore)
        configureCoordinatorCallbacks()
        if !demo {
            startBridgeServer()
        }
    }

    public func startLifecycle() {
        scheduleRefreshTimer()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.store.preferences.refreshOnWake else { return }
                self.refreshAll()
            }
        }
        refreshAll()
    }

    public func shutdown() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        cancelActiveConnection()
        bridgeServer?.stop()
        bridgeServer = nil
    }

    private func startBridgeServer() {
        bridgeServer?.stop()
        let server = LocalBridgeServer(handlers: coordinator.makeHandlers())
        do {
            try server.start()
            self.bridgeServer = server
        } catch {
            // Keep running even if socket setup fails; direct CLI/API providers still work.
        }
    }

    private func configureCoordinatorCallbacks() {
        coordinator.onPairingStateChanged = { [weak self] flowID, state in
            guard let self, self.activeBrowserFlowID == flowID else { return }
            let provider = self.activeBrowserProvider
            let messages: [String: String] = [
                "ready": "Chrome 扩展已连接，正在等待用量页加载…",
                "login": "Chrome 扩展已连接。请在打开的标签页完成登录。",
                "identity": (provider == .cursor || provider == .grok)
                    ? "已读取用量。若账号核验未完成，请展开网页的用户菜单，再点扩展里的「同步当前用量」。"
                    : "已找到用量页。请展开网页的头像菜单，方便识别当前账号。",
                "invalid": "当前网页账号无法绑定。请确认它是要连接的账号，或从列表重新连接。",
                "usage": provider == .workbuddy
                    ? "扩展已连接。请打开 WorkBuddy「个人中心 → 套餐与用量」。"
                    : (provider == .cursor || provider == .grok)
                        ? "扩展已连接。请在仪表盘打开「Spending」或「Usage」用量页。"
                        : "Chrome 扩展已连接。请确认 Gemini 打开的是「使用量限制」页。"
            ]
            if let text = messages[state] {
                self.connectionMessage = text
                self.connectionIsError = (state == "invalid")
            }
        }

        coordinator.onPairingCompleted = { [weak self] completion in
            guard let self else { return }
            self.finishBrowserConnection(completion)
        }

        coordinator.onAccountSnapshotUpdated = { [weak self] accountID, snapshot in
            guard let self, let account = self.store.account(id: accountID) else { return }
            self.objectWillChange.send()
            self.triggerReminderCheck(account: account, snapshot: snapshot)
        }
    }

    // MARK: - Status & Freshness

    public func statusText(for account: Account) -> String {
        if store.demo && account.name.hasPrefix("备用") { return "需要重新连接" }
        if loginPendingIDs.contains(account.id) { return "等待登录" }
        let snapshot = store.snapshot(for: account.id)
        if refreshingIDs.contains(account.id) && snapshot == nil { return "读取中" }
        if store.errors[account.id] != nil {
            if snapshot != nil { return "已显示上次读数" }
            return account.authenticated ? "用量待更新" : "待连接"
        }
        guard let snapshot else {
            return account.authenticated ? "已登录" : "待连接"
        }
        let age = Date().timeIntervalSince1970 - snapshot.time
        let limit = max(30.0, Double(store.preferences.refreshMinutes) * 2.0) * 60.0
        if !store.demo && account.provider.hasExternalFreshness && !account.usesAntigravityCLI && age > limit {
            return "已显示上次读数"
        }
        return "已连接"
    }

    public func statusNeedsAttention(for account: Account) -> Bool {
        statusText(for: account) != "已连接"
    }

    // MARK: - Refresh Scheduling

    public func scheduleRefreshTimer() {
        refreshTimer?.invalidate()
        let cadence = max(5, min(120, store.preferences.refreshMinutes))
        let timer = Timer.scheduledTimer(withTimeInterval: Double(cadence) * 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAll()
            }
        }
        timer.tolerance = 20
        self.refreshTimer = timer
    }

    public func refreshAll() {
        guard !store.demo else {
            objectWillChange.send()
            return
        }
        for account in store.accounts {
            let pushBrowser = account.provider == .cursor || account.provider == .grok
            refreshAccount(id: account.id, requestBrowserRefresh: pushBrowser)
        }
    }

    public func refreshAccount(id: String, requestBrowserRefresh: Bool = false) {
        guard !store.demo,
              let account = store.account(id: id),
              !refreshingIDs.contains(id),
              !loginPendingIDs.contains(id) else { return }

        let requestStore = store
        let revision = account.connectionRevision
        refreshingIDs.insert(id)

        Task {
            do {
                let snapshot = try await registry.fetchQuota(
                    for: account,
                    bridge: bridgeServer,
                    requestBrowserRefresh: requestBrowserRefresh
                )
                await MainActor.run {
                    self.refreshingIDs.remove(id)
                    guard self.store === requestStore,
                          var current = self.store.account(id: id) else { return }
                    if current.connectionRevision != revision {
                        self.refreshAccount(id: id, requestBrowserRefresh: requestBrowserRefresh)
                        return
                    }
                    let previous = self.store.snapshot(for: id)
                    if previous != snapshot {
                        do {
                            try self.store.saveSnapshot(snapshot, accountID: id)
                            if current.provider == .chatgpt {
                                self.rememberCodexProfile(snapshot: snapshot, account: &current)
                            }
                            self.triggerReminderCheck(account: current, snapshot: snapshot)
                        } catch {
                            self.store.errors[id] = error.localizedDescription
                            return
                        }
                    }
                    self.store.errors.removeValue(forKey: id)
                    self.objectWillChange.send()
                }
            } catch {
                await MainActor.run {
                    self.refreshingIDs.remove(id)
                    guard self.store === requestStore,
                          self.store.account(id: id) != nil else { return }
                    self.store.errors[id] = error.localizedDescription
                    self.objectWillChange.send()
                }
            }
        }
    }

    private func rememberCodexProfile(snapshot: QuotaSnapshot, account: inout Account) {
        var changed = !account.authenticated
        account.authenticated = true
        if let v = snapshot.identity, !v.isEmpty, v != account.identity { account.identity = v; changed = true }
        if let v = snapshot.userID, !v.isEmpty, v != account.userID { account.userID = v; changed = true }
        if let v = snapshot.workspaceID, !v.isEmpty, v != account.workspaceID { account.workspaceID = v; changed = true }
        if let v = snapshot.workspaceName, !v.isEmpty, v != account.workspaceName { account.workspaceName = v; changed = true }
        if !snapshot.plan.isEmpty, snapshot.plan != account.detectedPlan { account.detectedPlan = snapshot.plan; changed = true }
        if let rawType = snapshot.accountType, let parsed = AccountType(rawValue: rawType), parsed != account.type {
            account.type = parsed
            changed = true
        }
        if changed {
            try? store.upsertAccount(account)
        }
    }

    private func triggerReminderCheck(account: Account, snapshot: QuotaSnapshot?) {
        let prefs = store.preferences
        guard prefs.notify, !store.demo else { return }
        Task {
            await NotificationService.shared.checkReminders(
                account: account,
                snapshot: snapshot,
                preferences: prefs
            ) { key, title, body in
                await NotificationService.deliverSystemNotification(key: key, title: title, body: body)
            }
        }
    }

    // MARK: - Demo Switch & Preferences

    public func switchToDemo(_ demo: Bool) {
        guard editorMode == nil, loginPendingIDs.isEmpty else { return }
        cancelActiveConnection()
        if demo {
            bridgeServer?.stop()
            bridgeServer = nil
        }
        let next = AccountStore(demo: demo)
        self.store = next
        self.coordinator = BridgeCoordinator(store: next)
        configureCoordinatorCallbacks()
        if !demo { startBridgeServer() }
        self.overviewAccountID = nil
        self.showPreferences = false
        scheduleRefreshTimer()
        refreshAll()
    }

    public func updatePreferences(_ mutate: (inout Preferences) -> Void) {
        let previous = store.preferences
        var updated = previous
        mutate(&updated)
        store.preferences = updated
        do {
            try store.save()
            if previous.refreshMinutes != updated.refreshMinutes {
                scheduleRefreshTimer()
            }
            objectWillChange.send()
        } catch {
            store.preferences = previous
            showNotice(title: "未能保存设置", body: error.localizedDescription)
        }
    }

    public func setNotificationsEnabled(_ enabled: Bool) {
        if !enabled || store.demo {
            updatePreferences { $0.notify = false }
            return
        }
        Task {
            let granted = await NotificationService.requestAuthorization()
            await MainActor.run {
                self.updatePreferences { $0.notify = granted }
                if !granted {
                    self.showNotice(title: "通知未开启", body: "可以在 macOS 系统设置中为 Token Board 打开通知。")
                }
            }
        }
    }

    // MARK: - Account Actions (Settings / Editor)

    public func openAddSheet(provider: ProviderID = .chatgpt) {
        resetConnectionState()
        onCloseBoard?()
        onOpenSettings?()
        editorMode = .add(initialProvider: provider)
    }

    public func openEditSheet(accountID: String) {
        resetConnectionState()
        onCloseBoard?()
        onOpenSettings?()
        editorMode = .edit(accountID: accountID)
    }

    public func connectOrAction(accountID: String) {
        guard let account = store.account(id: accountID) else { return }
        if store.demo {
            showNotice(title: "演示模式", body: "这里使用示例读数。退出演示后可以连接自己的账号。")
            return
        }
        if account.usesAntigravityCLI {
            refreshAccount(id: accountID)
            return
        }
        switch account.provider {
        case .deepseek:
            if KeychainStore.read(accountID: accountID).isEmpty {
                openEditSheet(accountID: accountID)
            } else {
                refreshAccount(id: accountID)
            }
        case .chatgpt:
            reconnectChatGPTInBackground(account: account)
        case .claude:
            if account.authenticated || store.snapshot(for: accountID) != nil {
                launchClaudeCode(account: account)
            } else {
                openReconnectSheet(account: account)
            }
        case .cursor, .grok:
            if TBValidation.isAccountID(account.pairCode) && TBValidation.isAccountID(account.browserProfile) {
                refreshAccount(id: accountID, requestBrowserRefresh: true)
            } else {
                openReconnectSheet(account: account)
            }
        case .gemini, .workbuddy:
            openReconnectSheet(account: account)
        }
    }

    public func openReconnectSheet(account: Account) {
        resetConnectionState()
        onCloseBoard?()
        onOpenSettings?()
        editorMode = .reconnect(accountID: account.id, provider: account.provider)
    }

    public func moveAccount(id: String, offset: Int) {
        do {
            try store.moveAccount(id: id, offset: offset)
            objectWillChange.send()
        } catch {
            showNotice(title: "未能保存排序", body: error.localizedDescription)
        }
    }

    public func removeAccount(id: String) -> String? {
        do {
            try store.removeAccount(id: id) { removed in
                Task {
                    await ProviderRegistry.shared.cleanup(account: removed)
                }
            }
            if overviewAccountID == id { overviewAccountID = nil }
            closeEditor()
            objectWillChange.send()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func saveEditedAccount(
        id: String,
        plan: String,
        visible: Bool,
        pinned: Bool,
        hasRenewalDate: Bool,
        renewalDate: Date,
        autoRenew: Bool,
        geminiSource: UsageSource,
        apiKeyInput: String,
        lowBalance: String,
        currency: String
    ) -> String? {
        guard var account = store.account(id: id) else { return "找不到该账号。" }
        account.plan = plan.trimmingCharacters(in: .whitespacesAndNewlines)
        account.visible = visible
        account.pinned = pinned
        let renewalStr = (hasRenewalDate && account.provider != .deepseek) ? TBFormatter.shared.formatDay(renewalDate) : ""
        account.renewal = renewalStr
        account.autoRenew = autoRenew && !renewalStr.isEmpty

        if account.provider == .gemini {
            if geminiSource == .antigravityCLI {
                let conflict = store.accounts.contains { $0.id != id && $0.usesAntigravityCLI }
                if conflict {
                    return "本机 Antigravity CLI 登录已用于另一条账号记录。"
                }
            }
            if account.effectiveGeminiSource != geminiSource {
                account.usageSource = geminiSource
                account.connectionRevision = UUID().uuidString
            }
        }

        let trimmedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        var previousSecret = ""
        if account.provider == .deepseek {
            let trimmedThreshold = lowBalance.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedThreshold.isEmpty {
                guard let parsed = TBValidation.parseFiniteDouble(trimmedThreshold), parsed >= 0 else {
                    return "请输入有效的非负余额阈值。"
                }
            }
            if trimmedKey.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
                return "API Key 中不能包含空格或换行。"
            }
            account.lowBalance = trimmedThreshold
            account.currency = currency
            if !trimmedKey.isEmpty && !store.demo {
                previousSecret = KeychainStore.read(accountID: id)
                do {
                    try KeychainStore.save(accountID: id, secret: trimmedKey)
                } catch {
                    return error.localizedDescription
                }
                account.connectionRevision = UUID().uuidString
            }
        }

        do {
            try store.upsertAccount(account)
        } catch {
            if !trimmedKey.isEmpty && !store.demo {
                if !previousSecret.isEmpty { try? KeychainStore.save(accountID: id, secret: previousSecret) }
                else { KeychainStore.remove(accountID: id) }
            }
            return error.localizedDescription
        }

        if !store.demo && !trimmedKey.isEmpty {
            store.snapshots.removeValue(forKey: id)
            if let snapDir = try? DataDirectory.scopedDirectory("Snapshots", accountID: id) {
                try? FileManager.default.removeItem(at: snapDir)
            }
        }
        showPreferences = false
        closeEditor()
        refreshAccount(id: id)
        return nil
    }

    // MARK: - Connection Flows

    public func closeEditor() {
        cancelActiveConnection()
        showExtensionGuide = false
        editorMode = nil
    }

    public func resetConnectionState() {
        cancelActiveConnection()
        connectionMessage = ""
        connectionIsError = false
        connectionBusy = false
    }

    public func cancelActiveConnection() {
        pairingTimeoutTask?.cancel()
        pairingTimeoutTask = nil
        coordinator.activeFlow = nil
        activeBrowserFlowID = nil
        activeBrowserProvider = nil
        pendingBrowserExpiry = nil

        if let task = pendingLoginProcess, task.isRunning {
            task.terminate()
        }
        pendingLoginProcess = nil
        if let abandonedID = pendingLoginAccountID, let provider = pendingLoginProvider {
            loginPendingIDs.remove(abandonedID)
            if store.account(id: abandonedID) == nil && !store.demo {
                let adapter = registry.adapter(for: provider)
                Task { await adapter.cleanup(accountID: abandonedID) }
            }
        }
        pendingLoginAccountID = nil
        pendingLoginProvider = nil
        connectionBusy = false
    }

    // 1) ChatGPT (Codex) Login
    public func startCodexLogin() {
        guard loginPendingIDs.isEmpty else {
            setConnectionStatus("请先完成或关闭正在进行的登录。", isError: true)
            return
        }
        let identifier = UUID().uuidString
        pendingLoginAccountID = identifier
        pendingLoginProvider = .chatgpt
        loginPendingIDs.insert(identifier)
        connectionBusy = true

        if store.demo {
            let demoProfile = CodexIdentity(type: .personal, identity: "new-demo@example.com", detectedPlan: "Plus", userID: "", workspaceName: "")
            finishCodexLogin(identifier: identifier, profile: demoProfile, error: nil)
            return
        }

        setConnectionStatus("请在浏览器完成 OpenAI 登录…", isError: false)
        do {
            pendingLoginProcess = try ChatGPTProvider.launchLogin(accountID: identifier) { [weak self] failure in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let failure {
                        self.finishCodexLogin(identifier: identifier, profile: nil, error: failure)
                        return
                    }
                    guard self.pendingLoginAccountID == identifier else {
                        self.finishCodexLogin(identifier: identifier, profile: nil, error: nil)
                        return
                    }
                    self.pendingLoginProcess = nil
                    self.setConnectionStatus("正在识别账号和套餐…", isError: false)
                    let draft = Account(id: identifier, provider: .chatgpt)
                    Task.detached(priority: .utility) {
                        do {
                            let identity = try ChatGPTProvider.readIdentity(account: draft)
                            await MainActor.run {
                                self.finishCodexLogin(identifier: identifier, profile: identity, error: nil)
                            }
                        } catch {
                            await MainActor.run {
                                self.finishCodexLogin(identifier: identifier, profile: nil, error: error)
                            }
                        }
                    }
                }
            }
        } catch {
            finishCodexLogin(identifier: identifier, profile: nil, error: error)
        }
    }

    private func finishCodexLogin(identifier: String, profile: CodexIdentity?, error: Error?) {
        loginPendingIDs.remove(identifier)
        guard pendingLoginAccountID == identifier else {
            if !store.demo { Task { await ChatGPTProvider().cleanup(accountID: identifier) } }
            return
        }
        pendingLoginAccountID = nil
        pendingLoginProvider = nil
        pendingLoginProcess = nil
        connectionBusy = false

        if let profile {
            let account = Account(
                id: identifier,
                provider: .chatgpt,
                type: profile.type,
                detectedPlan: profile.detectedPlan,
                identity: profile.identity,
                userID: profile.userID,
                workspaceName: profile.workspaceName,
                visible: true,
                pinned: false,
                authenticated: true,
                connectionRevision: UUID().uuidString
            )
            do {
                try store.upsertAccount(account)
                showPreferences = false
                closeEditor()
                refreshAccount(id: identifier)
                return
            } catch {
                setConnectionStatus(error.localizedDescription, isError: true)
            }
        } else {
            setConnectionStatus(error?.localizedDescription ?? "登录未完成，请重试。", isError: true)
        }
        if !store.demo { Task { await ChatGPTProvider().cleanup(accountID: identifier) } }
    }

    private func reconnectChatGPTInBackground(account: Account) {
        guard loginPendingIDs.isEmpty else {
            showNotice(title: "正在等待一个登录流程", body: "请完成或关闭当前授权后，再连接下一个账号。")
            return
        }
        let id = account.id
        let requestStore = store
        loginPendingIDs.insert(id)
        do {
            _ = try ChatGPTProvider.launchLogin(accountID: id) { [weak self] failure in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.loginPendingIDs.remove(id)
                    guard self.store === requestStore, self.store.account(id: id) != nil else { return }
                    if let failure {
                        self.store.errors[id] = failure.localizedDescription
                    } else {
                        self.refreshAccount(id: id)
                    }
                    self.objectWillChange.send()
                }
            }
        } catch {
            loginPendingIDs.remove(id)
            showNotice(title: "无法启动 Codex 登录", body: error.localizedDescription)
        }
    }

    // 2) Claude Login & Launcher
    public func startClaudeLogin(reconnectingID: String? = nil) {
        guard !connectionBusy else { return }
        let identifier = reconnectingID ?? UUID().uuidString
        let isNew = (reconnectingID == nil)
        pendingLoginAccountID = identifier
        pendingLoginProvider = .claude
        loginPendingIDs.insert(identifier)
        connectionBusy = true

        if store.demo {
            let demo = ClaudeIdentity(identity: "claude-demo@example.com", type: .personal, detectedPlan: "Max", workspaceID: "", workspaceName: "")
            finishClaudeLogin(identifier: identifier, isNew: isNew, profile: demo, error: nil)
            return
        }

        setConnectionStatus("请在浏览器完成 Claude 登录…", isError: false)
        do {
            pendingLoginProcess = try ClaudeProvider.launchLogin(accountID: identifier) { [weak self] failure in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let failure {
                        self.finishClaudeLogin(identifier: identifier, isNew: isNew, profile: nil, error: failure)
                        return
                    }
                    guard self.pendingLoginAccountID == identifier else {
                        self.finishClaudeLogin(identifier: identifier, isNew: isNew, profile: nil, error: nil)
                        return
                    }
                    self.pendingLoginProcess = nil
                    self.setConnectionStatus("正在识别 Claude 账号和套餐…", isError: false)
                    Task {
                        do {
                            let profile = try await ClaudeProvider.readIdentity(accountID: identifier)
                            await MainActor.run {
                                self.finishClaudeLogin(identifier: identifier, isNew: isNew, profile: profile, error: nil)
                            }
                        } catch {
                            await MainActor.run {
                                self.finishClaudeLogin(identifier: identifier, isNew: isNew, profile: nil, error: error)
                            }
                        }
                    }
                }
            }
        } catch {
            finishClaudeLogin(identifier: identifier, isNew: isNew, profile: nil, error: error)
        }
    }

    private func finishClaudeLogin(identifier: String, isNew: Bool, profile: ClaudeIdentity?, error: Error?) {
        loginPendingIDs.remove(identifier)
        let active = (pendingLoginAccountID == identifier)
        if active {
            pendingLoginAccountID = nil
            pendingLoginProvider = nil
            pendingLoginProcess = nil
            connectionBusy = false
        }
        guard active, let profile else {
            if isNew && !store.demo { Task { await ClaudeProvider().cleanup(accountID: identifier) } }
            if active, let error { setConnectionStatus(error.localizedDescription, isError: true) }
            return
        }

        let duplicate = store.accounts.contains {
            $0.id != identifier && $0.provider == .claude
                && $0.identity == profile.identity && $0.workspaceID == profile.workspaceID
        }
        if duplicate {
            if isNew && !store.demo { Task { await ClaudeProvider().cleanup(accountID: identifier) } }
            setConnectionStatus("此 Claude 账号已添加。可以从账号列表打开 Claude Code。", isError: true)
            return
        }

        var account = store.account(id: identifier) ?? Account(id: identifier, provider: .claude)
        account.identity = profile.identity
        account.type = profile.type
        account.detectedPlan = profile.detectedPlan
        account.workspaceID = profile.workspaceID
        account.workspaceName = profile.workspaceName
        account.authenticated = true
        account.connectionRevision = UUID().uuidString

        if !store.demo {
            do {
                _ = try ClaudeProvider.prepareLauncherCommand(account: account)
            } catch {
                if isNew { Task { await ClaudeProvider().cleanup(accountID: identifier) } }
                setConnectionStatus(error.localizedDescription, isError: true)
                return
            }
        }

        do {
            try store.upsertAccount(account)
            store.errors.removeValue(forKey: identifier)
            showPreferences = false
            closeEditor()
            objectWillChange.send()
        } catch {
            if isNew && !store.demo { Task { await ClaudeProvider().cleanup(accountID: identifier) } }
            setConnectionStatus(error.localizedDescription, isError: true)
        }
    }

    public func launchClaudeCode(account: Account) {
        do {
            let command = try ClaudeProvider.prepareLauncherCommand(account: account)
            let dir = try DataDirectory.scopedDirectory("Claude", accountID: account.id)
            let launcher = dir.appendingPathComponent("打开 Claude Code.command")
            let script = "#!/bin/sh\nexec \(command)\n"
            try script.write(to: launcher, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
            if !NSWorkspace.shared.open(launcher) {
                copyToPasteboard(command)
                showNotice(title: "已复制 Claude Code 启动命令", body: "请在终端粘贴并运行。")
            }
        } catch {
            showNotice(title: "无法打开 Claude Code", body: error.localizedDescription)
        }
    }

    // 3) DeepSeek API Key Connection
    public func startDeepSeekConnection(apiKey rawKey: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            setConnectionStatus("请输入有效的 DeepSeek API Key。", isError: true)
            return
        }
        let identifier = UUID().uuidString
        connectionBusy = true
        setConnectionStatus("正在验证 API Key 并读取余额…", isError: false)

        if store.demo {
            let demoSnap = QuotaSnapshot(
                amounts: [BalanceAmount(label: "总余额", value: "86.40", unit: "CNY")],
                plan: "预付费"
            )
            finishDeepSeekConnection(identifier: identifier, key: key, snapshot: demoSnap, error: nil)
            return
        }

        Task {
            do {
                let snap = try await DeepSeekProvider.fetchBalance(apiKey: key)
                await MainActor.run {
                    self.finishDeepSeekConnection(identifier: identifier, key: key, snapshot: snap, error: nil)
                }
            } catch {
                await MainActor.run {
                    self.finishDeepSeekConnection(identifier: identifier, key: key, snapshot: nil, error: error)
                }
            }
        }
    }

    private func finishDeepSeekConnection(identifier: String, key: String, snapshot: QuotaSnapshot?, error: Error?) {
        connectionBusy = false
        guard let snapshot else {
            setConnectionStatus(error?.localizedDescription ?? "无法读取余额，请重试。", isError: true)
            return
        }
        if !store.demo {
            do {
                try KeychainStore.save(accountID: identifier, secret: key)
            } catch {
                setConnectionStatus(error.localizedDescription, isError: true)
                return
            }
        }
        let currency = snapshot.amounts.first?.unit ?? "CNY"
        let account = Account(
            id: identifier,
            provider: .deepseek,
            type: .prepaid,
            visible: true,
            pinned: false,
            authenticated: true,
            connectionRevision: UUID().uuidString,
            currency: currency.isEmpty ? "CNY" : currency
        )
        do {
            try store.upsertAccount(account)
            try? store.saveSnapshot(snapshot, accountID: identifier)
            store.errors.removeValue(forKey: identifier)
            showPreferences = false
            closeEditor()
            objectWillChange.send()
        } catch {
            if !store.demo { KeychainStore.remove(accountID: identifier) }
            setConnectionStatus(error.localizedDescription, isError: true)
        }
    }

    // 4) Browser Extension Connection (Gemini / WorkBuddy / Cursor / Grok)
    public func startBrowserPairing(provider: ProviderID, reconnectingID: String? = nil) {
        guard let baseURL = provider.defaultUsageURL else { return }
        let flowID = activeBrowserFlowID ?? UUID().uuidString
        let targetURL = "\(baseURL)#token-board=\(flowID)"

        if activeBrowserFlowID != nil && activeBrowserProvider == provider {
            openInChrome(targetURL)
            return
        }

        let existing = store.account(id: reconnectingID)
        let identifier = existing?.id ?? UUID().uuidString
        let code = (existing != nil && TBValidation.isAccountID(existing?.pairCode)) ? existing!.pairCode : UUID().uuidString

        if !store.demo {
            do {
                try BridgeClient.installBrowserHostManifest()
            } catch {
                setConnectionStatus(error.localizedDescription, isError: true)
                return
            }
            let flow = ActivePairingFlow(provider: provider, accountID: identifier, pairCode: code, flowID: flowID)
            coordinator.activeFlow = flow
        }

        activeBrowserFlowID = flowID
        activeBrowserProvider = provider
        pendingBrowserExpiry = Date().addingTimeInterval(20 * 60)

        if store.demo {
            let demoSnapshot: QuotaSnapshot
            switch provider {
            case .workbuddy:
                demoSnapshot = QuotaSnapshot(amounts: [BalanceAmount(label: "剩余积分", value: "2480", unit: "积分")], plan: "标准版", identity: "139****7890", accountType: "personal")
            case .cursor:
                demoSnapshot = QuotaSnapshot(windows: [QuotaWindow(label: "Cursor 模型", usedPercent: 24, resetsAt: Date().timeIntervalSince1970 + 86400)], plan: "Pro", identity: "cursor-demo@example.com", accountType: "personal")
            case .grok:
                demoSnapshot = QuotaSnapshot(windows: [QuotaWindow(label: "本周", usedPercent: 18, resetsAt: Date().timeIntervalSince1970 + 86400)], amounts: [BalanceAmount(label: "预付余额", value: "20", unit: "USD")], plan: "SuperGrok", identity: "grok-demo@example.com", accountType: "personal")
            default:
                demoSnapshot = QuotaSnapshot(windows: [QuotaWindow(label: "5 小时", usedPercent: 22)], plan: "Ultra 5X", identity: "gemini-demo@example.com", accountType: "personal")
            }
            let completion = PairingCompletion(accountID: identifier, provider: provider, pairCode: code, profile: UUID().uuidString, snapshot: demoSnapshot)
            finishBrowserConnection(completion)
            return
        }

        let instruction: String
        switch provider {
        case .workbuddy: instruction = "等候 Chrome 扩展。登录 WorkBuddy 并打开「套餐与用量」后会自动同步。"
        case .cursor, .grok: instruction = "登录后，在 Chrome 的 Token Board 扩展里点「授权并同步」。"
        default: instruction = "等候 Chrome 扩展。登录 Gemini 后会自动同步账号和额度。"
        }
        setConnectionStatus(instruction, isError: false)
        openInChrome(targetURL)

        pairingTimeoutTask?.cancel()
        pairingTimeoutTask = Task {
            try? await Task.sleep(nanoseconds: 14 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.activeBrowserFlowID == flowID, self.connectionMessage == instruction else { return }
                let hint: String
                if provider == .cursor || provider == .grok {
                    hint = "在用量页打开 Chrome 的 Token Board 扩展，点「授权并同步」。"
                } else if BridgeClient.chromeStoreURL() != nil {
                    hint = "首次请安装同步扩展，然后在已打开的服务标签页完成登录。"
                } else {
                    hint = "未收到 Chrome 扩展回传。请确认同步扩展已加载，并在服务标签页完成登录。"
                }
                self.setConnectionStatus(hint, isError: true)
            }
        }
    }

    private func finishBrowserConnection(_ completion: PairingCompletion) {
        guard let identity = completion.snapshot.identity, !identity.isEmpty else { return }
        var account = store.account(id: completion.accountID) ?? Account(id: completion.accountID, provider: completion.provider)
        account.identity = identity
        account.pairCode = completion.pairCode
        account.browserProfile = completion.profile
        account.authenticated = true
        account.connectionRevision = UUID().uuidString
        if !completion.snapshot.plan.isEmpty { account.detectedPlan = completion.snapshot.plan }
        if let rawType = completion.snapshot.accountType, let parsed = AccountType(rawValue: rawType) {
            account.type = parsed
        }
        do {
            try store.upsertAccount(account)
            try? store.saveSnapshot(completion.snapshot, accountID: account.id)
            store.errors.removeValue(forKey: account.id)
            showPreferences = false
            closeEditor()
            objectWillChange.send()
        } catch {
            setConnectionStatus(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Helpers

    public func setConnectionStatus(_ text: String, isError: Bool) {
        connectionMessage = text
        connectionIsError = isError
    }

    public func showNotice(title: String, body: String) {
        noticeTitle = title
        noticeBody = body
    }

    public func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    public func openInChrome(_ address: String) {
        guard let url = URL(string: address) else { return }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            showNotice(title: "找不到 Google Chrome", body: "浏览器同步需要安装 Google Chrome。")
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
    }

    public func activateChrome() {
        if let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first {
            chrome.activate(options: [.activateIgnoringOtherApps])
        } else if let chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") {
            NSWorkspace.shared.openApplication(at: chromeURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    public func extensionFolderPath() -> String {
        Bundle.main.resourceURL?.appendingPathComponent("Browser Extension", isDirectory: true).path
            ?? FileManager.default.currentDirectoryPath + "/Extension"
    }
}
