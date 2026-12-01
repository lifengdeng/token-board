import Foundation

public enum ProviderID: String, CaseIterable, Codable, Sendable, Identifiable {
    case chatgpt
    case gemini
    case deepseek
    case claude
    case workbuddy
    case cursor
    case grok

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek API"
        case .claude: return "Claude"
        case .workbuddy: return "WorkBuddy"
        case .cursor: return "Cursor"
        case .grok: return "Grok"
        }
    }

    public var symbolName: String {
        switch self {
        case .chatgpt: return "circle.hexagongrid"
        case .gemini: return "sparkle"
        case .deepseek: return "waveform"
        case .claude: return "asterisk"
        case .workbuddy: return "square.stack"
        case .cursor: return "cursorarrow"
        case .grok: return "bolt.circle"
        }
    }

    public var brandColorHex: UInt32 {
        switch self {
        case .chatgpt: return 0x555967
        case .gemini: return 0x5467BD
        case .deepseek: return 0x42729D
        case .claude: return 0xB45C37
        case .workbuddy: return 0x7560A3
        case .cursor: return 0x575966
        case .grok: return 0x2B2D36
        }
    }

    public var defaultSourceTitle: String {
        switch self {
        case .chatgpt: return "Codex App Server"
        case .gemini: return "浏览器 · Gemini 用量"
        case .deepseek: return "DeepSeek 余额 API"
        case .claude: return "Claude Code 状态栏"
        case .workbuddy: return "浏览器 · WorkBuddy 套餐与用量"
        case .cursor: return "浏览器 · Cursor 用量"
        case .grok: return "浏览器 · Grok / X 用量"
        }
    }

    public var usesBrowserExtension: Bool {
        switch self {
        case .gemini, .workbuddy, .cursor, .grok: return true
        case .chatgpt, .deepseek, .claude: return false
        }
    }

    /// Services whose freshness relies on external push/browser sync rather than direct pull.
    public var hasExternalFreshness: Bool {
        switch self {
        case .claude, .gemini, .workbuddy, .cursor, .grok: return true
        case .chatgpt, .deepseek: return false
        }
    }

    public var defaultUsageURL: String? {
        switch self {
        case .gemini: return "https://gemini.google.com/usage"
        case .workbuddy: return "https://www.workbuddy.cn/"
        case .cursor: return "https://cursor.com/dashboard/spending"
        case .grok: return "https://grok.com/dashboard"
        case .chatgpt, .deepseek, .claude: return nil
        }
    }

    public func accountTypeTitle(_ type: AccountType) -> String {
        switch (self, type) {
        case (.chatgpt, .personal): return "个人账号"
        case (.chatgpt, .workspace): return "工作区账号"
        case (.gemini, .personal): return "个人订阅"
        case (.gemini, .workspace): return "工作或学校账号"
        case (.deepseek, .prepaid): return "预付费账户"
        case (.claude, .personal): return "个人订阅"
        case (.claude, .workspace): return "工作区或托管额度"
        case (.workbuddy, .personal): return "个人账号"
        case (.workbuddy, .workspace): return "企业账号"
        case (.cursor, .personal): return "个人账号"
        case (.cursor, .workspace): return "团队账号"
        case (.grok, .personal): return "个人账号"
        case (.grok, .workspace): return "团队账号"
        case (_, .unclassified): return "类型待识别"
        default: return "其他账号"
        }
    }
}

public enum AccountType: String, Codable, Sendable {
    case personal
    case workspace
    case prepaid
    case unclassified

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AccountType(rawValue: raw) ?? .unclassified
    }
}

public enum UsageSource: String, Codable, Sendable, CaseIterable, Identifiable {
    case geminiWeb = "gemini"
    case antigravityCLI = "antigravity-cli"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .geminiWeb: return "Gemini 网页"
        case .antigravityCLI: return "Antigravity CLI · 本机登录"
        }
    }

    public var hint: String {
        switch self {
        case .geminiWeb: return "额度由 Chrome 扩展自动同步。"
        case .antigravityCLI: return "额度来自本机 agy 当前登录的账号。"
        }
    }
}
