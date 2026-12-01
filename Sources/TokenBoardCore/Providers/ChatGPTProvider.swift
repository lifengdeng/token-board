import Foundation
import Darwin

public struct CodexIdentity: Equatable, Sendable {
    public var type: AccountType
    public var identity: String
    public var detectedPlan: String
    public var userID: String
    public var workspaceName: String

    public init(type: AccountType, identity: String, detectedPlan: String, userID: String, workspaceName: String) {
        self.type = type
        self.identity = identity
        self.detectedPlan = detectedPlan
        self.userID = userID
        self.workspaceName = workspaceName
    }
}

public struct ChatGPTProvider: ProviderAdapter {
    public let id: ProviderID = .chatgpt

    public init() {}

    public static func executableURL() -> URL? {
        ProcessRunner.findExecutable("codex", extraPaths: [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex"
        ])
    }

    public static func codexEnvironment(accountID: String) throws -> (executable: URL, directory: URL, env: [String: String]) {
        guard let executable = executableURL() else {
            throw TBError.message("找不到 Codex CLI。请先安装 Codex 应用或 CLI。")
        }
        let directory = try DataDirectory.scopedDirectory("Codex", accountID: accountID)
        try DataDirectory.ensureDirectory(directory)
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = directory.path
        for key in ["CODEX_ACCESS_TOKEN", "OPENAI_API_KEY", "CODEX_SQLITE_HOME",
                    "CODEX_THREAD_ID", "CODEX_MANAGED_BY_NPM", "CODEX_MANAGED_BY_BUN"] {
            env.removeValue(forKey: key)
        }
        return (executable, directory, env)
    }

    public static func launchLogin(
        accountID: String,
        onFinish: @escaping @Sendable (Error?) -> Void
    ) throws -> Process {
        let cfg = try codexEnvironment(accountID: accountID)
        let task = Process()
        task.executableURL = cfg.executable
        task.environment = cfg.env
        task.currentDirectoryURL = cfg.directory
        task.arguments = [
            "-c", "cli_auth_credentials_store=\"keyring\"",
            "-c", "analytics.enabled=false",
            "login"
        ]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { exited in
            let issue: Error? = exited.terminationStatus == 0 ? nil : TBError.message("Codex 登录未完成。请检查浏览器中的授权页面。")
            onFinish(issue)
        }
        try task.run()
        return task
    }

    public static func parseIdentity(_ response: [String: Any]) throws -> CodexIdentity {
        let account = response["account"] as? [String: Any] ?? [:]
        guard (account["type"] as? String) == "chatgpt" else {
            throw TBError.message("请先为这个账号连接 ChatGPT。")
        }
        let plan = account["planType"] as? String ?? ""
        let workspace = plan.contains("business") || plan.contains("enterprise")
            || ["team", "ent26", "edu", "edu_plus", "edu_pro"].contains(plan)
        let detected = planDisplay(plan)
        let type: AccountType = workspace ? .workspace : (!detected.isEmpty ? .personal : .unclassified)
        return CodexIdentity(
            type: type,
            identity: TBValidation.normalizedIdentity(account["email"] as? String ?? ""),
            detectedPlan: detected,
            userID: response["userId"] as? String ?? "",
            workspaceName: account["workspaceName"] as? String ?? ""
        )
    }

    public static func readIdentity(account: Account) throws -> CodexIdentity {
        try runRPC(account: account, identityOnly: true).identity
    }

    public static func readQuota(account: Account) throws -> QuotaSnapshot {
        guard let snapshot = try runRPC(account: account, identityOnly: false).snapshot else {
            throw TBError.message("Codex 未返回有效额度。")
        }
        return snapshot
    }

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let snapshot = try Self.readQuota(account: account)
                    continuation.resume(returning: snapshot)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func cleanup(accountID: String) async {
        guard TBValidation.isAccountID(accountID),
              let directory = try? DataDirectory.scopedDirectory("Codex", accountID: accountID),
              FileManager.default.fileExists(atPath: directory.path) else {
            return
        }
        if let cfg = try? Self.codexEnvironment(accountID: accountID) {
            _ = try? await ProcessRunner.run(
                executableURL: cfg.executable,
                arguments: [
                    "-c", "cli_auth_credentials_store=\"keyring\"",
                    "-c", "analytics.enabled=false",
                    "logout"
                ],
                environment: cfg.env,
                currentDirectoryURL: cfg.directory,
                timeoutSeconds: 8
            )
        }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Runs the `--verify-codex` signed-out handshake check in an isolated directory.
    public static func verifyHandshake() -> Int32 {
        let record = Account(id: UUID().uuidString, provider: .chatgpt, type: .personal)
        do {
            _ = try readIdentity(account: record)
            fputs("Unexpected Codex identity response\n", stderr)
            return 1
        } catch {
            guard error.localizedDescription == "请先为这个账号连接 ChatGPT。" else {
                fputs("\(error.localizedDescription)\n", stderr)
                return 1
            }
        }
        do {
            _ = try readQuota(account: record)
            fputs("Unexpected Codex response\n", stderr)
            return 1
        } catch {
            guard error.localizedDescription == "请先为这个账号连接 ChatGPT。" else {
                fputs("\(error.localizedDescription)\n", stderr)
                return 1
            }
        }
        puts("Codex App Server handshake and signed-out response verified.")
        return 0
    }

    // MARK: - Private JSON-RPC

    private static func planDisplay(_ plan: String) -> String {
        let names: [String: String] = [
            "free": "Free", "go": "Go", "plus": "Plus", "pro": "Pro",
            "prolite": "Pro", "promax": "Pro", "team": "Business",
            "business": "Business", "self_serve_business_prolite": "Business",
            "self_serve_business_usage_based": "Business", "enterprise": "Enterprise",
            "enterprise_cbp_usage_based": "Enterprise", "enterprise_cbp_automation": "Enterprise",
            "ent26": "Enterprise", "edu": "Edu", "edu_plus": "Edu Plus", "edu_pro": "Edu Pro"
        ]
        return names[plan] ?? ""
    }

    private static func runRPC(account: Account, identityOnly: Bool) throws -> (identity: CodexIdentity, snapshot: QuotaSnapshot?) {
        let cfg = try codexEnvironment(accountID: account.id)
        let task = Process()
        task.executableURL = cfg.executable
        task.environment = cfg.env
        task.currentDirectoryURL = cfg.directory
        task.arguments = [
            "-c", "cli_auth_credentials_store=\"keyring\"",
            "-c", "analytics.enabled=false",
            "app-server", "--listen", "stdio://"
        ]
        task.standardError = FileHandle.nullDevice

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        task.standardInput = inputPipe
        task.standardOutput = outputPipe
        try task.run()

        let writer = inputPipe.fileHandleForWriting
        let readerFD = outputPipe.fileHandleForReading.fileDescriptor
        var buffer = Data()

        defer {
            try? writer.close()
            if task.isRunning {
                task.terminate()
                let pid = task.processIdentifier
                let deadline = Date().timeIntervalSince1970 + 1.5
                while task.isRunning && Date().timeIntervalSince1970 < deadline {
                    usleep(20_000)
                }
                if task.isRunning {
                    kill(pid, SIGKILL)
                }
            }
            task.waitUntilExit()
        }

        let clientInfo: [String: Any] = ["name": "token_board", "title": "Token Board", "version": "0.2.0"]
        try writeRPC(writer, message: ["method": "initialize", "id": 1, "params": ["clientInfo": clientInfo]])
        _ = try readRPC(fd: readerFD, requestID: 1, buffer: &buffer)
        try writeRPC(writer, message: ["method": "initialized"])
        try writeRPC(writer, message: ["method": "account/read", "id": 2, "params": ["refreshToken": false]])

        let current = try readRPC(fd: readerFD, requestID: 2, buffer: &buffer)
        let identity = try parseIdentity(current)
        if identityOnly {
            return (identity, nil)
        }

        let expectedEmail = TBValidation.normalizedIdentity(account.identity)
        let expectedUser = account.userID
        let actualUser = identity.userID
        let userMatches = !expectedUser.isEmpty && expectedUser == actualUser
        if (!expectedUser.isEmpty && !actualUser.isEmpty && !userMatches)
            || (!expectedUser.isEmpty && actualUser.isEmpty && !( !expectedEmail.isEmpty && expectedEmail == identity.identity))
            || (!expectedEmail.isEmpty && expectedEmail != identity.identity && !userMatches) {
            throw TBError.message("当前登录与这条 ChatGPT 记录不符。请重新连接原账号。")
        }

        if (account.type == .personal || account.type == .workspace),
           identity.type != .unclassified,
           identity.type != account.type {
            throw TBError.message("当前登录与这条记录的账号类型不符。请重新连接原账号。")
        }

        try writeRPC(writer, message: ["method": "account/rateLimits/read", "id": 3])
        let response = try readRPC(fd: readerFD, requestID: 3, buffer: &buffer)

        let buckets = response["rateLimitsByLimitId"] as? [String: Any] ?? [:]
        var rates = buckets["codex"] as? [String: Any] ?? [:]
        if rates.isEmpty {
            rates = response["rateLimits"] as? [String: Any] ?? [:]
        }

        var windows = parseWindows(rates)
        if let individual = rates["individualLimit"] as? [String: Any],
           let remaining = numberValue(individual["remainingPercent"]) {
            windows.append(QuotaWindow(
                label: "席位限额",
                remainingPercent: remaining,
                resetsAt: numberValue(individual["resetsAt"])
            ))
        }

        var amounts: [BalanceAmount] = []
        if let credits = rates["credits"] as? [String: Any],
           let balance = numberValue(credits["balance"]) {
            let text = balance.rounded() == balance ? String(Int64(balance)) : String(balance)
            amounts.append(BalanceAmount(label: "额外积分", value: text, unit: "积分"))
        }

        guard !windows.isEmpty || !amounts.isEmpty else {
            throw TBError.message("这个工作区暂时没有返回可展示的额度。")
        }

        let workspaceID = response["accountId"] as? String ?? ""
        if !account.workspaceID.isEmpty && account.workspaceID != workspaceID {
            throw TBError.message("Codex 返回了其他工作区。请重新连接此工作区。")
        }

        let snapshot = QuotaSnapshot(
            time: Date().timeIntervalSince1970,
            windows: windows,
            amounts: amounts,
            plan: identity.detectedPlan,
            identity: identity.identity.isEmpty ? nil : identity.identity,
            userID: actualUser.isEmpty ? nil : actualUser,
            accountType: identity.type == .unclassified ? nil : identity.type.rawValue,
            workspaceID: workspaceID.isEmpty ? nil : workspaceID,
            workspaceName: identity.workspaceName.isEmpty ? nil : identity.workspaceName
        )
        return (identity, snapshot)
    }

    private static func parseWindows(_ rateLimit: [String: Any]) -> [QuotaWindow] {
        var result: [QuotaWindow] = []
        for key in ["primary", "secondary"] {
            guard let window = rateLimit[key] as? [String: Any],
                  let used = numberValue(window["usedPercent"]) else { continue }
            let minutes = Int(numberValue(window["windowDurationMins"]) ?? 0)
            let label: String
            if minutes == 10080 { label = "本周" }
            else if minutes >= 1440 && minutes % 1440 == 0 { label = "\(minutes / 1440) 天" }
            else if minutes >= 60 && minutes % 60 == 0 { label = "\(minutes / 60) 小时" }
            else if minutes > 0 { label = "\(minutes) 分钟" }
            else { label = key == "primary" ? "当前额度" : "其他额度" }
            result.append(QuotaWindow(label: label, usedPercent: used, resetsAt: numberValue(window["resetsAt"])))
        }
        return result
    }

    private static func writeRPC(_ handle: FileHandle, message: [String: Any]) throws {
        var packet = try JSONSerialization.data(withJSONObject: message)
        packet.append(0x0A)
        try handle.write(contentsOf: packet)
    }

    private static func readRPC(fd: Int32, requestID: Int, buffer: inout Data) throws -> [String: Any] {
        let deadline = ProcessInfo.processInfo.systemUptime + 18
        while ProcessInfo.processInfo.systemUptime < deadline {
            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newlineIndex]
                buffer.removeSubrange(...newlineIndex)
                guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
                let idMatch = (obj["id"] as? Int) == requestID || (obj["id"] as? NSNumber)?.intValue == requestID
                guard idMatch else { continue }
                if obj["error"] != nil {
                    throw TBError.message("Codex 无法读取当前额度。请检查登录、工作区权限和网络。")
                }
                return obj["result"] as? [String: Any] ?? [:]
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 250)
            if ready < 0 && errno == EINTR { continue }
            if ready < 0 { break }
            if ready == 0 { continue }

            var chunk = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count <= 0 { break }
            buffer.append(chunk, count: count)
            if buffer.count > 1024 * 1024 { break }
        }
        throw TBError.message("Codex 用量请求超时或服务已关闭。")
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
