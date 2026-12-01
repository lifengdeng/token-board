import Foundation

public struct DeepSeekProvider: ProviderAdapter {
    public let id: ProviderID = .deepseek

    public init() {}

    public static func parseBalance(_ response: [String: Any]) throws -> QuotaSnapshot {
        let fieldLabels: [(key: String, label: String)] = [
            ("total_balance", "总余额"),
            ("topped_up_balance", "充值"),
            ("granted_balance", "赠送")
        ]
        var amounts: [BalanceAmount] = []
        for entry in (response["balance_infos"] as? [[String: Any]] ?? []) {
            let currency = entry["currency"] as? String ?? ""
            guard currency == "CNY" || currency == "USD",
                  parseStringNumber(entry["total_balance"]) != nil else { continue }
            for field in fieldLabels {
                if let value = parseStringNumber(entry[field.key]) {
                    amounts.append(BalanceAmount(label: field.label, value: value, unit: currency))
                }
            }
        }
        guard !amounts.isEmpty else {
            throw TBError.message("DeepSeek 没有返回有效的余额数据。")
        }
        return QuotaSnapshot(time: Date().timeIntervalSince1970, windows: [], amounts: amounts, plan: "预付费")
    }

    public static func fetchBalance(apiKey: String) async throws -> QuotaSnapshot {
        guard !apiKey.isEmpty else {
            throw TBError.message("请在账号设置中输入 DeepSeek API Key。")
        }
        guard let url = URL(string: "https://api.deepseek.com/user/balance") else {
            throw TBError.message("DeepSeek 余额服务地址无效。")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 16)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TBError.message("无法连接 DeepSeek 余额服务。")
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw TBError.message(status == 401 ? "DeepSeek API Key 未通过验证。" : "DeepSeek 余额查询暂不可用。")
        }

        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return try parseBalance(json)
    }

    public func fetchQuota(for account: Account, bridge: LocalBridgeServer?, requestBrowserRefresh: Bool) async throws -> QuotaSnapshot {
        let key = KeychainStore.read(accountID: account.id)
        return try await Self.fetchBalance(apiKey: key)
    }

    public func cleanup(accountID: String) async {
        KeychainStore.remove(accountID: accountID)
    }

    private static func parseStringNumber(_ raw: Any?) -> String? {
        if let str = raw as? String, TBValidation.parseFiniteDouble(str) != nil {
            return str
        }
        if let num = raw as? NSNumber, num.doubleValue.isFinite {
            return num.stringValue
        }
        return nil
    }
}
