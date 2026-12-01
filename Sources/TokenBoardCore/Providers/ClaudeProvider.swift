import Foundation

public struct ClaudeIdentity: Equatable, Sendable {
    public var identity: String
    public var type: AccountType
    public var detectedPlan: String
    public var workspaceID: String
    public var workspaceName: String

    public init(identity: String, type: AccountType, detectedPlan: String, workspaceID: String, workspaceName: String) {
        self.identity = identity
        self.type = type
        self.detectedPlan = detectedPlan
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
    }
}

public struct ClaudeProvider: ProviderAdapter {
    public let id: ProviderID = .claude

    public init() {}

    private static let authEnvVariables = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
        "CLAUDE_CODE_OAUTH_TOKEN_FD", "CLAUDE_CODE_API_KEY_FD", "ANTHROPIC_BASE_URL",
        "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"
    ]

    public static func claudeEnvironment(accountID: String) throws -> (executable: URL, directory: URL, env: [String: String]) {
        guard let executable = ProcessRunner.findExecutable("claude") else {
            throw TBError.message("找不到 Claude Code。安装后再点「使用 Claude 登录」。")
        }
        let directory = try DataDirectory.scopedDirectory("Claude", accountID: accountID)
        try DataDirectory.ensureDirectory(directory)
        var env = ProcessInfo.processInfo.environment
        for key in authEnvVariables { env.removeValue(forKey: key) }
        env["CLAUDE_CONFIG_DIR"] = directory.path
        return (executable, directory, env)
    }

    public static func launchLogin(
        accountID: String,
        onFinish: @escaping @Sendable (Error?) -> Void
    ) throws -> Process {
        let cfg = try claudeEnvironment(accountID: accountID)
        let task = Process()
        task.executableURL = cfg.executable
        task.arguments = ["auth", "login"]
        task.currentDirectoryURL = cfg.directory
        task.environment = cfg.env
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { exited in
            let issue: Error? = exited.terminationStatus == 0 ? nil : TBError.message("Claude 登录未完成。请检查浏览器授权后重试。")
            onFinish(issue)
        }
        try task.run()
        return task
    }

    public static func parseIdentity(_ response: [String: Any]) throws -> ClaudeIdentity {
        let loggedIn = (response["loggedIn"] as? Bool) == true
        let authMethod = response["authMethod"] as? String ?? ""
        let email = TBValidation.normalizedIdentity(response["email"] as? String ?? "")
        guard loggedIn, authMethod == "claude.ai", email.contains("@"), email.count <= 254 else {
            throw TBError.message("Claude Code 未返回已登录的 Claude 账号。")
        }
        let plans: [String: String] = [
            "free": "Free", "pro": "Pro", "max": "Max", "ultra": "Ultra",
            "team": "Team", "enterprise": "Enterprise"
        ]
        let plan = plans[(response["subscriptionType"] as? String ?? "").lowercased()] ?? ""
        let workspace = plan == "Team" || plan == "Enterprise"
        let type: AccountType = workspace ? .workspace : (!plan.isEmpty ? .personal : .unclassified)
        return ClaudeIdentity(
            identity: email,
            type: type,
            detectedPlan: plan,
            workspaceID: response["orgId"] as? String ?? "",
            workspaceName: response["orgName"] as? String ?? ""
        )
    }

    public static func readIdentity(accountID: String) async throws -> ClaudeIdentity {
        let cfg = try claudeEnvironment(accountID: accountID)
        let result = try await ProcessRunner.run(
            executableURL: cfg.executable,
            arguments: ["auth", "status"],
            environment: cfg.env,
            currentDirectoryURL: cfg.directory,
            timeoutSeconds: 12
        )
        let response = (try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any]) ?? [:]
        return try parseIdentity(response)
    }

    public static func parseStatusLine(_ response: [String: Any], now: TimeInterval = Date().timeIntervalSince1970) throws -> QuotaSnapshot {
        let limits = response["rate_limits"] as? [String: Any] ?? [:]
        let items: [(key: String, label: String)] = [
            ("five_hour", "5 小时"),
            ("seven_day", "本周"),
            ("spend_limit", "支出限额")
        ]
        var windows: [QuotaWindow] = []
        for item in items {
            guard let window = limits[item.key] as? [String: Any],
                  let used = numberValue(window["used_percentage"]) else { continue }
            let reset = numberValue(window["resets_at"])
            if let reset, reset <= now { continue }
            windows.append(QuotaWindow(label: item.label, usedPercent: used, resetsAt: reset))
        }
        guard !windows.isEmpty else {
            throw TBError.message("Claude Code 尚未提供此会话的额度。请等待一次正常使用后的状态栏更新。")
        }
        return QuotaSnapshot(time: now, windows: windows, amounts: [], plan: "")
    }

    public static func prepareLauncherCommand(account: Account, executablePath: String? = Bundle.main.executablePath) throws -> String {
        guard let executable = executablePath, !executable.isEmpty else {
            throw TBError.message("无法定位 Token Board 可执行文件。")
        }
        let profile = try DataDirectory.scopedDirectory("Claude", accountID: account.id)
        try DataDirectory.ensureDirectory(profile)
        let settingsURL = profile.appendingPathComponent("settings.json")
        var settings = DataDirectory.readDictionary(from: settingsURL)

        let suffix = " --claude-statusline \(ProcessRunner.shellQuote(account.id))"
        let command = "\(ProcessRunner.shellQuote(executable))\(suffix)"
        if let existing = settings["statusLine"] as? [String: Any], !existing.isEmpty {
            let oldCommand = existing["command"] as? String ?? ""
            if !oldCommand.hasSuffix(suffix) {
                throw TBError.message("这个专用 Claude 配置已有其他状态栏。请在其设置中合并新命令后重试。")
            }
        }
        settings["statusLine"] = ["type": "command", "command": command]
        try DataDirectory.writeRawJSON(settings, to: settingsURL)

        let unset = authEnvVariables.joined(separator: " -u ")
        let cli = ProcessRunner.findExecutable("claude").map { ProcessRunner.shellQuote($0.path) } ?? "claude"
        return "/usr/bin/env -u \(unset) TOKEN_BOARD_DATA_DIR=\(ProcessRunner.shellQuote(DataDirectory.rootURL().path)) CLAUDE_CONFIG_DIR=\(ProcessRunner.shellQuote(profile.path)) \(cli)"
    }

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        // Claude Code pushes via `--claude-statusline` directly into Snapshots/Socket.
        if let snapURL = try? DataDirectory.snapshotFileURL(accountID: account.id),
           let snap = DataDirectory.readJSON(QuotaSnapshot.self, from: snapURL),
           snap.hasData {
            return snap
        }
        // Backward compatibility with legacy Incoming/claude.json
        if let legacyURL = try? DataDirectory.legacyIncomingFileURL(accountID: account.id, source: "claude"),
           let snap = DataDirectory.readJSON(QuotaSnapshot.self, from: legacyURL),
           snap.hasData {
            return snap
        }
        throw TBError.message("等待 Claude Code 状态栏首次同步。")
    }

    public func cleanup(accountID: String) async {
        guard TBValidation.isAccountID(accountID),
              let directory = try? DataDirectory.scopedDirectory("Claude", accountID: accountID),
              FileManager.default.fileExists(atPath: directory.path) else {
            return
        }
        if let cfg = try? Self.claudeEnvironment(accountID: accountID) {
            _ = try? await ProcessRunner.run(
                executableURL: cfg.executable,
                arguments: ["auth", "logout"],
                environment: cfg.env,
                currentDirectoryURL: cfg.directory,
                timeoutSeconds: 8
            )
        }
        try? FileManager.default.removeItem(at: directory)
    }

    private static func numberValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber {
            let v = n.doubleValue
            return v.isFinite ? v : nil
        }
        if let s = raw as? String {
            return TBValidation.parseFiniteDouble(s)
        }
        return nil
    }
}
