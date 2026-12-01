import Foundation

public struct IncomingWindowPayload: Codable, Sendable {
    public var used: Double?
    public var resetsAt: Double?
    public var resetDate: String?

    public init(used: Double? = nil, resetsAt: Double? = nil, resetDate: String? = nil) {
        self.used = used
        self.resetsAt = resetsAt
        self.resetDate = resetDate
    }
}

public struct BrowserMessagePayload: Codable, Sendable {
    public var kind: String?
    public var accountID: String?
    public var pairCode: String?
    public var flowID: String?
    public var profile: String?
    public var source: String?
    public var identity: String?
    public var autoPair: Bool?
    public var state: String?
    public var requestID: String?
    public var windows: [String: IncomingWindowPayload]?
    public var credits: Double?
    public var prepaid: Double?
    public var onDemand: Double?
    public var plan: String?
    public var accountType: String?
    public var expiration: String?

    public init(
        kind: String? = nil,
        accountID: String? = nil,
        pairCode: String? = nil,
        flowID: String? = nil,
        profile: String? = nil,
        source: String? = nil,
        identity: String? = nil,
        autoPair: Bool? = nil,
        state: String? = nil,
        requestID: String? = nil,
        windows: [String: IncomingWindowPayload]? = nil,
        credits: Double? = nil,
        prepaid: Double? = nil,
        onDemand: Double? = nil,
        plan: String? = nil,
        accountType: String? = nil,
        expiration: String? = nil
    ) {
        self.kind = kind
        self.accountID = accountID
        self.pairCode = pairCode
        self.flowID = flowID
        self.profile = profile
        self.source = source
        self.identity = identity
        self.autoPair = autoPair
        self.state = state
        self.requestID = requestID
        self.windows = windows
        self.credits = credits
        self.prepaid = prepaid
        self.onDemand = onDemand
        self.plan = plan
        self.accountType = accountType
        self.expiration = expiration
    }
}

public struct BridgeEnvelope: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case browserMessage
        case registerProfile
        case refreshResult
        case claudeStatusLine
    }

    public var kind: Kind
    public var browser: BrowserMessagePayload?
    public var profile: String?
    public var accountID: String?
    public var requestID: String?
    public var state: String?
    public var snapshot: QuotaSnapshot?

    public init(
        kind: Kind,
        browser: BrowserMessagePayload? = nil,
        profile: String? = nil,
        accountID: String? = nil,
        requestID: String? = nil,
        state: String? = nil,
        snapshot: QuotaSnapshot? = nil
    ) {
        self.kind = kind
        self.browser = browser
        self.profile = profile
        self.accountID = accountID
        self.requestID = requestID
        self.state = state
        self.snapshot = snapshot
    }
}

public struct BridgeReply: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var error: String?
    public var inactive: Bool?
    public var accountID: String?
    public var pairCode: String?

    public init(
        ok: Bool? = nil,
        error: String? = nil,
        inactive: Bool? = nil,
        accountID: String? = nil,
        pairCode: String? = nil
    ) {
        self.ok = ok
        self.error = error
        self.inactive = inactive
        self.accountID = accountID
        self.pairCode = pairCode
    }

    public static func success(accountID: String? = nil, pairCode: String? = nil) -> BridgeReply {
        BridgeReply(ok: true, accountID: accountID, pairCode: pairCode)
    }

    public static func failure(_ message: String) -> BridgeReply {
        BridgeReply(error: message)
    }

    public static var inactiveFlow: BridgeReply {
        BridgeReply(inactive: true)
    }
}

public struct BridgePushCommand: Codable, Sendable, Equatable {
    public var kind: String
    public var source: String
    public var accountID: String
    public var requestID: String

    public init(kind: String = "refreshAccount", source: String, accountID: String, requestID: String) {
        self.kind = kind
        self.source = source
        self.accountID = accountID
        self.requestID = requestID
    }
}

public struct ActivePairingFlow: Sendable, Equatable {
    public var provider: ProviderID
    public var accountID: String
    public var pairCode: String
    public var flowID: String
    public var startedAt: TimeInterval
    public var expiresAt: TimeInterval

    public init(
        provider: ProviderID,
        accountID: String,
        pairCode: String,
        flowID: String,
        startedAt: TimeInterval = Date().timeIntervalSince1970,
        expiresAt: TimeInterval = Date().timeIntervalSince1970 + 20 * 60
    ) {
        self.provider = provider
        self.accountID = accountID
        self.pairCode = pairCode
        self.flowID = flowID
        self.startedAt = startedAt
        self.expiresAt = expiresAt
    }

    public var isExpired: Bool {
        Date().timeIntervalSince1970 >= expiresAt
    }
}

public enum BrowserReadingConverter {
    private static let windowNames: [String: String] = [
        "fiveHour": "5 小时",
        "weekly": "本周",
        "cursorModels": "Cursor 模型",
        "otherModels": "其他模型",
        "included": "套餐额度"
    ]

    public static func provider(forSource source: String) -> ProviderID? {
        switch source {
        case "gemini", "googleOne": return .gemini
        case "workbuddy": return .workbuddy
        case "cursor": return .cursor
        case "grok": return .grok
        default: return nil
        }
    }

    public static func buildSnapshot(from payload: BrowserMessagePayload, identity: String) throws -> QuotaSnapshot {
        let source = payload.source ?? ""
        guard provider(forSource: source) != nil else {
            throw TBError.message("该配对已失效。")
        }

        let isGoogleOne = source == "googleOne"
        let isWorkBuddy = source == "workbuddy"
        let isCursorLike = source == "cursor" || source == "grok"

        var windows: [QuotaWindow] = []
        var amounts: [BalanceAmount] = []

        if source == "gemini" || isCursorLike {
            let keys = isCursorLike ? ["cursorModels", "otherModels", "weekly", "included"] : ["fiveHour", "weekly"]
            for key in keys {
                guard let incoming = payload.windows?[key],
                      let used = incoming.used,
                      used.isFinite, used >= 0, used <= 100,
                      let label = windowNames[key] else { continue }
                var resetDate: String?
                if isCursorLike, let rawDate = incoming.resetDate,
                   rawDate.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil {
                    resetDate = rawDate
                }
                let resetsAt = (incoming.resetsAt?.isFinite == true && (incoming.resetsAt ?? 0) > 0) ? incoming.resetsAt : nil
                windows.append(QuotaWindow(label: label, usedPercent: used, resetsAt: resetsAt, resetDate: resetDate))
            }
            if isCursorLike {
                if let prepaid = payload.prepaid, prepaid.isFinite, prepaid >= 0 {
                    amounts.append(BalanceAmount(label: "预付余额", value: formatPlainNumber(prepaid), unit: "USD"))
                }
                if let onDemand = payload.onDemand, onDemand.isFinite, onDemand >= 0 {
                    amounts.append(BalanceAmount(label: "按量消费", value: formatPlainNumber(onDemand), unit: "USD"))
                }
            }
        } else {
            if let credits = payload.credits, credits.isFinite, credits >= 0 {
                let label = isGoogleOne ? "Google One AI 积分" : "剩余积分"
                amounts.append(BalanceAmount(label: label, value: formatPlainNumber(credits), unit: "积分"))
            }
        }

        guard !windows.isEmpty || !amounts.isEmpty else {
            throw TBError.message("当前页面未识别到用量。请确认打开的是官方用量页。")
        }

        var plan = payload.plan ?? ""
        if plan.count > 64 { plan = "" }

        let expiration: String? = (payload.expiration?.count == 10) ? payload.expiration : nil
        let accountType: String? = ["personal", "workspace"].contains(payload.accountType ?? "") ? payload.accountType : nil

        return QuotaSnapshot(
            time: Date().timeIntervalSince1970,
            windows: windows,
            amounts: amounts,
            plan: plan,
            source: isWorkBuddy ? nil : (isGoogleOne ? "googleOne" : nil),
            identity: identity,
            accountType: accountType,
            expiration: expiration
        )
    }

    /// Merges a new Google One credits snapshot with an existing Gemini web snapshot (or vice versa),
    /// always preserving the most recent timestamp so fresh updates do not show stale warnings.
    public static func mergeGemini(existing: QuotaSnapshot?, incoming: QuotaSnapshot, incomingSource: String) -> QuotaSnapshot {
        guard let existing, (existing.source ?? "") != "antigravity-cli" else {
            var clean = incoming
            clean.source = nil
            return clean
        }

        let latestTime = max(existing.time, incoming.time)
        if incomingSource == "googleOne" {
            var merged = existing
            merged.time = latestTime
            merged.amounts = incoming.amounts
            if merged.identity == nil { merged.identity = incoming.identity }
            return merged
        } else {
            var merged = incoming
            merged.time = latestTime
            merged.source = nil
            if merged.amounts.isEmpty { merged.amounts = existing.amounts }
            if merged.plan.isEmpty { merged.plan = existing.plan }
            return merged
        }
    }

    private static func formatPlainNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(value)
    }
}

/// Length-prefixed little-endian uint32 frame helpers shared by POSIX sockets and Chrome Native Messaging.
public enum FrameCodec {
    public static let maxFrameSize: UInt32 = 256 * 1024

    public static func encodeFrame<T: Encodable>(_ value: T) throws -> Data {
        let payload = try JSONEncoder().encode(value)
        guard payload.count <= Int(maxFrameSize) else {
            throw TBError.message("消息超出最大长度限制。")
        }
        var length = UInt32(payload.count).littleEndian
        var packet = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        packet.append(payload)
        return packet
    }

    public static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if written == 0 { return false }
                offset += written
            }
            return true
        }
    }

    public static func readExact(fd: Int32, count: Int, timeoutMs: Int32 = 10_000) -> Data? {
        var buffer = Data(count: count)
        var offset = 0
        let deadline = Date().timeIntervalSince1970 + Double(timeoutMs) / 1000.0
        return buffer.withUnsafeMutableBytes { raw -> Data? in
            guard let base = raw.baseAddress else { return nil }
            while offset < count {
                let remainingMs = Int32(max(0, (deadline - Date().timeIntervalSince1970) * 1000))
                if timeoutMs >= 0 && remainingMs == 0 { return nil }
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let wait = timeoutMs < 0 ? -1 : remainingMs
                let ready = poll(&pfd, 1, wait)
                if ready < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
                if ready == 0 { return nil }
                let n = Darwin.read(fd, base.advanced(by: offset), count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
                if n == 0 { return nil }
                offset += n
            }
            return nil
        } ?? (offset == count ? buffer : nil)
    }

    public static func readFrame(fd: Int32, timeoutMs: Int32 = 10_000) -> Data? {
        guard let header = readExact(fd: fd, count: 4, timeoutMs: timeoutMs) else { return nil }
        let length = header.withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        guard length > 0 && length <= maxFrameSize else { return nil }
        return readExact(fd: fd, count: Int(length), timeoutMs: timeoutMs)
    }
}
