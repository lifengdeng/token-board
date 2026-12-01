import SwiftUI
import TokenBoardCore

struct AccountEditorSheet: View {
    @ObservedObject var model: AppModel
    let mode: EditorMode

    var body: some View {
        Group {
            if model.showExtensionGuide {
                ExtensionGuideView(model: model, provider: currentProvider, reconnectingID: reconnectingID)
            } else {
                switch mode {
                case .add(let initial):
                    AddOrReconnectSheetView(model: model, initialProvider: initial, reconnectingID: nil)
                case .reconnect(let accountID, let provider):
                    AddOrReconnectSheetView(model: model, initialProvider: provider, reconnectingID: accountID)
                case .edit(let accountID):
                    if let account = model.store.account(id: accountID) {
                        EditAccountSheetView(model: model, account: account)
                    } else {
                        EmptyView()
                    }
                }
            }
        }
        .background(TBColors.surface)
    }

    private var currentProvider: ProviderID {
        switch mode {
        case .add(let p): return model.activeBrowserProvider ?? p
        case .reconnect(_, let p): return p
        case .edit(let id): return model.store.account(id: id)?.provider ?? .gemini
        }
    }

    private var reconnectingID: String? {
        if case .reconnect(let id, _) = mode { return id }
        return nil
    }
}

private struct AddOrReconnectSheetView: View {
    @ObservedObject var model: AppModel
    let reconnectingID: String?

    @State private var selectedProvider: ProviderID
    @State private var apiKeyInput: String = ""

    init(model: AppModel, initialProvider: ProviderID, reconnectingID: String?) {
        self.model = model
        self.reconnectingID = reconnectingID
        _selectedProvider = State(initialValue: initialProvider)
    }

    private var title: String {
        reconnectingID != nil ? "连接 \(selectedProvider.displayName)" : "添加账号"
    }

    private var defaultInstruction: String {
        switch selectedProvider {
        case .chatgpt:
            return "在浏览器完成 OpenAI 登录后，账号会自动添加。"
        case .claude:
            return "在浏览器完成 Claude 登录。添加后从列表打开 Claude Code 同步额度。"
        case .deepseek:
            return "验证通过后自动添加账号并读取余额。API Key 保存在系统钥匙串。"
        case .workbuddy:
            return "首次请安装 Chrome 同步扩展。登录并打开「套餐与用量」后，账号和积分会自动导入。"
        case .cursor, .grok:
            return "登录后，在 Chrome 的 Token Board 扩展里点「授权并同步」。"
        case .gemini:
            return "首次请安装 Chrome 同步扩展。登录 Gemini 后，账号和剩余额度会自动导入。"
        }
    }

    private var primaryButtonTitle: String {
        if model.activeBrowserFlowID != nil && model.activeBrowserProvider == selectedProvider {
            return "重新打开 \(selectedProvider.displayName)"
        }
        switch selectedProvider {
        case .chatgpt: return "使用 ChatGPT 登录"
        case .claude: return "使用 Claude 登录"
        case .deepseek: return "验证并添加"
        default: return "连接 \(selectedProvider.displayName)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(TBColors.primary)

            Divider()

            HStack {
                Text("服务")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TBColors.primary)
                    .frame(width: 110, alignment: .leading)
                Picker("", selection: $selectedProvider) {
                    ForEach(ProviderID.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .labelsHidden()
                .disabled(reconnectingID != nil || model.connectionBusy || model.activeBrowserFlowID != nil)
                .onChange(of: selectedProvider) { _ in
                    model.resetConnectionState()
                }
            }

            if selectedProvider == .deepseek {
                HStack {
                    Text("API Key")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TBColors.primary)
                        .frame(width: 110, alignment: .leading)
                    SecureField("粘贴 DeepSeek API Key", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.connectionBusy)
                }
            }

            Text(model.connectionMessage.isEmpty ? defaultInstruction : model.connectionMessage)
                .font(.system(size: 13))
                .foregroundStyle(model.connectionIsError ? TBColors.warning : TBColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 36, alignment: .topLeading)

            Divider()

            HStack {
                if selectedProvider.usesBrowserExtension {
                    Button(BridgeClient.chromeStoreURL() != nil ? "获取同步扩展" : "安装 Chrome 扩展…") {
                        if let storeURL = BridgeClient.chromeStoreURL(), !model.store.demo {
                            if model.activeBrowserFlowID == nil {
                                model.startBrowserPairing(provider: selectedProvider, reconnectingID: reconnectingID)
                            }
                            model.openInChrome(storeURL.absoluteString)
                        } else {
                            model.activeBrowserProvider = selectedProvider
                            model.showExtensionGuide = true
                        }
                    }
                    .buttonStyle(TBSecondaryButtonStyle(height: 38, horizontalPadding: 14))
                }

                Spacer()

                Button("取消") {
                    model.closeEditor()
                }
                .buttonStyle(TBSecondaryButtonStyle(height: 38, minWidth: 80))
                .keyboardShortcut(.escape, modifiers: [])

                Button(primaryButtonTitle) {
                    triggerPrimaryAction()
                }
                .buttonStyle(TBPrimaryButtonStyle(height: 38, minWidth: 150, horizontalPadding: 14))
                .disabled(model.connectionBusy)
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(28)
        .frame(width: 560)
    }

    private func triggerPrimaryAction() {
        switch selectedProvider {
        case .chatgpt:
            model.startCodexLogin()
        case .claude:
            model.startClaudeLogin(reconnectingID: reconnectingID)
        case .deepseek:
            model.startDeepSeekConnection(apiKey: apiKeyInput)
        case .gemini, .workbuddy, .cursor, .grok:
            model.startBrowserPairing(provider: selectedProvider, reconnectingID: reconnectingID)
        }
    }
}

private struct EditAccountSheetView: View {
    @ObservedObject var model: AppModel
    let account: Account

    @State private var plan: String
    @State private var visible: Bool
    @State private var pinned: Bool
    @State private var hasRenewal: Bool
    @State private var renewalDate: Date
    @State private var autoRenew: Bool
    @State private var geminiSource: UsageSource
    @State private var apiKeyInput: String = ""
    @State private var lowBalance: String
    @State private var currency: String
    @State private var formError: String = ""
    @State private var confirmDelete = false

    init(model: AppModel, account: Account) {
        self.model = model
        self.account = account
        _plan = State(initialValue: account.plan)
        _visible = State(initialValue: account.visible)
        _pinned = State(initialValue: account.pinned)
        _hasRenewal = State(initialValue: !account.renewal.isEmpty)
        _renewalDate = State(initialValue: TBFormatter.shared.parseDay(account.renewal) ?? Date())
        _autoRenew = State(initialValue: account.autoRenew)
        _geminiSource = State(initialValue: account.effectiveGeminiSource)
        _lowBalance = State(initialValue: account.lowBalance)
        _currency = State(initialValue: account.currency.isEmpty ? "CNY" : account.currency)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑账号")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(TBColors.primary)

            Divider()

            // Service (read-only)
            HStack {
                Text("服务")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TBColors.primary)
                    .frame(width: 110, alignment: .leading)
                Text(account.provider.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TBColors.muted)
                Spacer()
            }

            // Plan override
            HStack {
                Text("套餐")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TBColors.primary)
                    .frame(width: 110, alignment: .leading)
                TextField("可选，优先使用你填写的套餐名", text: $plan)
                    .textFieldStyle(.roundedBorder)
            }

            // Account identity or API Key
            HStack {
                Text(account.provider == .deepseek ? "API Key" : (account.provider == .gemini ? "Google 账号" : "已连接账号"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TBColors.primary)
                    .frame(width: 110, alignment: .leading)
                if account.provider == .deepseek {
                    SecureField("留空保留当前 API Key", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Text(account.identity.isEmpty ? "连接后自动识别" : account.identity)
                        .font(.system(size: 13))
                        .foregroundStyle(TBColors.muted)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    Spacer()
                }
            }

            // Gemini usage source selector (Gemini Web vs Antigravity CLI)
            if account.provider == .gemini {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("额度来源")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TBColors.primary)
                            .frame(width: 110, alignment: .leading)
                        Picker("", selection: $geminiSource) {
                            ForEach(UsageSource.allCases) { source in
                                Text(source.displayName).tag(source)
                            }
                        }
                        .labelsHidden()
                    }
                    Text(geminiSource.hint)
                        .font(.system(size: 12))
                        .foregroundStyle(TBColors.muted)
                        .padding(.leading, 118)
                }
            }

            // Renewal or Low Balance
            if account.provider == .deepseek {
                HStack(spacing: 10) {
                    Text("低余额提醒")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TBColors.primary)
                        .frame(width: 110, alignment: .leading)
                    TextField("余额提醒阈值", text: $lowBalance)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    Picker("", selection: $currency) {
                        Text("CNY 人民币").tag("CNY")
                        Text("USD 美元").tag("USD")
                    }
                    .labelsHidden()
                }
            } else {
                HStack(spacing: 12) {
                    Toggle("记录续费或到期", isOn: $hasRenewal)
                        .font(.system(size: 13, weight: .medium))
                    DatePicker("", selection: $renewalDate, displayedComponents: .date)
                        .labelsHidden()
                        .disabled(!hasRenewal)
                    Toggle("记录为自动续费", isOn: $autoRenew)
                        .font(.system(size: 13, weight: .medium))
                        .disabled(!hasRenewal)
                }
            }

            HStack(spacing: 24) {
                Toggle("显示在菜单栏", isOn: $visible)
                    .font(.system(size: 13, weight: .medium))
                Toggle("置顶", isOn: $pinned)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }

            if !formError.isEmpty {
                Text(formError)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(TBColors.warning)
            }

            Divider()

            HStack {
                Button("移除账号") {
                    confirmDelete = true
                }
                .buttonStyle(TBDestructiveButtonStyle())

                Spacer()

                Button("取消") {
                    model.closeEditor()
                }
                .buttonStyle(TBSecondaryButtonStyle(height: 38, minWidth: 80))
                .keyboardShortcut(.escape, modifiers: [])

                Button("保存") {
                    if let err = model.saveEditedAccount(
                        id: account.id,
                        plan: plan,
                        visible: visible,
                        pinned: pinned,
                        hasRenewalDate: hasRenewal,
                        renewalDate: renewalDate,
                        autoRenew: autoRenew,
                        geminiSource: geminiSource,
                        apiKeyInput: apiKeyInput,
                        lowBalance: lowBalance,
                        currency: currency
                    ) {
                        formError = err
                    }
                }
                .buttonStyle(TBPrimaryButtonStyle(height: 38, minWidth: 110))
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(28)
        .frame(width: 560)
        .alert("移除「\(account.displayName)」？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("移除账号", role: .destructive) {
                if let err = model.removeAccount(id: account.id) {
                    formError = err
                }
            }
        } message: {
            Text("Token Board 会停止刷新并彻底清理这条本机记录与独立凭证。服务上的账号和订阅会保留。")
        }
    }
}

struct ExtensionGuideView: View {
    @ObservedObject var model: AppModel
    let provider: ProviderID
    let reconnectingID: String?

    @State private var copiedHint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("安装 Token Board 同步扩展")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(TBColors.primary)
            Text("扩展随应用打包，在当前 Chrome 个人资料安装一次即可。")
                .font(.system(size: 13))
                .foregroundStyle(TBColors.muted)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("1. 点下方按钮复制扩展文件夹路径并切到 Chrome。")
                Text("2. 在 Chrome 地址栏输入 chrome://extensions 并开启右上角「开发者模式」。")
                Text("3. 点「加载未打包的扩展程序」，按 ⌘⇧G 粘贴路径（⌘V）后确认打开。")
                Text("4. 回到刚打开的服务标签页完成登录，Token Board 会实时连接。")
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(TBColors.primary)

            Text("已安装旧版时，在「Token Board · 用量同步」卡片上点重新加载即可。")
                .font(.system(size: 12))
                .foregroundStyle(TBColors.muted)

            if !copiedHint.isEmpty {
                Text(copiedHint)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(TBColors.accent)
            }

            Divider()

            HStack {
                Button("复制 chrome://extensions") {
                    model.copyToPasteboard("chrome://extensions")
                    copiedHint = "已复制 chrome://extensions，请粘贴到 Chrome 地址栏。"
                    model.activateChrome()
                }
                .buttonStyle(TBSecondaryButtonStyle(height: 38, horizontalPadding: 12))

                Spacer()

                Button("返回") {
                    model.showExtensionGuide = false
                }
                .buttonStyle(TBSecondaryButtonStyle(height: 38, minWidth: 80))
                .keyboardShortcut(.escape, modifiers: [])

                Button("复制扩展路径并开始连接") {
                    model.showExtensionGuide = false
                    if model.activeBrowserFlowID == nil {
                        model.startBrowserPairing(provider: provider, reconnectingID: reconnectingID)
                    }
                    model.copyToPasteboard(model.extensionFolderPath())
                    model.setConnectionStatus("已复制扩展路径。请在 Chrome 扩展页按 ⌘⇧G → ⌘V 加载后回到服务标签页。", isError: false)
                    model.activateChrome()
                }
                .buttonStyle(TBPrimaryButtonStyle(height: 38, horizontalPadding: 16))
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(28)
        .frame(width: 640)
    }
}
