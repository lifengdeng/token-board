import Foundation

public struct GeminiProvider: ProviderAdapter {
    public let id: ProviderID = .gemini

    public init() {}

    public static func parseAntigravityCLIQuota(_ response: [String: Any]) throws -> QuotaSnapshot {
        let command = response["command"] as? [String: Any] ?? [:]
        guard (response["status"] as? String) == "SUCCESS",
              (command["name"] as? String) == "usage" else {
            throw TBError.message("Antigravity CLI 未能返回用量。请确认本机登录有效。")
        }

        let data = command["data"] as? [String: Any] ?? [:]
        let groups = data["groups"] as? [[String: Any]] ?? []
        let labels = ["gemini-5h": "5 小时", "gemini-weekly": "本周"]
        var windowsByID: [String: QuotaWindow] = [:]

        for group in groups where (group["name"] as? String) == "Gemini Models" {
            for bucket in (group["buckets"] as? [[String: Any]] ?? []) {
                let bucketID = bucket["id"] as? String ?? ""
                guard let label = labels[bucketID],
                      windowsByID[bucketID] == nil,
                      let remaining = numberValue(bucket["remaining_fraction"]),
                      remaining >= 0, remaining <= 1 else { continue }
                let resetStr = bucket["reset_time"] as? String ?? ""
                let resetEpoch = TBFormatter.shared.parseISO8601(resetStr)?.timeIntervalSince1970
                windowsByID[bucketID] = QuotaWindow(
                    label: label,
                    remainingPercent: remaining * 100.0,
                    resetsAt: (resetEpoch ?? 0) > 0 ? resetEpoch : nil
                )
            }
        }

        var ordered: [QuotaWindow] = []
        for key in ["gemini-5h", "gemini-weekly"] {
            if let w = windowsByID[key] { ordered.append(w) }
        }
        guard !ordered.isEmpty else {
            throw TBError.message("Antigravity CLI 的用量报告里没有可用的 Gemini 模型额度。")
        }

        return QuotaSnapshot(
            time: Date().timeIntervalSince1970,
            windows: ordered,
            amounts: [],
            plan: "",
            source: "antigravity-cli"
        )
    }

    public static func readAntigravityCLI(account: Account) async throws -> QuotaSnapshot {
        guard let executable = ProcessRunner.findExecutable("agy") else {
            throw TBError.message("找不到 Antigravity CLI。请安装 agy 并完成 Google 登录。")
        }
        var env = ProcessInfo.processInfo.environment
        for key in ["GEMINI_API_KEY", "GOOGLE_API_KEY", "AGY_ADC_AUTH", "GOOGLE_APPLICATION_CREDENTIALS"] {
            env.removeValue(forKey: key)
        }
        let result = try await ProcessRunner.run(
            executableURL: executable,
            arguments: ["-p", "/usage", "--output-format", "json", "--print-timeout", "8s"],
            environment: env,
            currentDirectoryURL: FileManager.default.temporaryDirectory,
            timeoutSeconds: 12
        )
        guard !result.timedOut, result.terminationStatus == 0, !result.stdout.isEmpty,
              let response = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any] else {
            throw TBError.message("Antigravity CLI 未能返回用量。请确认本机登录有效。")
        }

        var snapshot = try parseAntigravityCLIQuota(response)

        // Preserve verified high-tier plan (e.g. Ultra 5X) from browser sync if present.
        if let existingPlan = readLegacyOrStoredPlan(account: account),
           existingPlan.range(of: #"^(?:Google AI\s+)?Ultra\s*(?:5|10|20)X$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            snapshot.plan = existingPlan
        }
        return snapshot
    }

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        if account.usesAntigravityCLI {
            return try await Self.readAntigravityCLI(account: account)
        }
        return try await BrowserProviderSupport.fetch(
            account: account,
            bridge: bridge,
            requestBrowserRefresh: requestBrowserRefresh
        )
    }

    private static func readLegacyOrStoredPlan(account: Account) -> String? {
        if !account.detectedPlan.isEmpty { return account.detectedPlan }
        if let legacyURL = try? DataDirectory.legacyIncomingFileURL(accountID: account.id, source: "gemini"),
           let snap = DataDirectory.readJSON(QuotaSnapshot.self, from: legacyURL),
           !snap.plan.isEmpty {
            return snap.plan
        }
        return nil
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
