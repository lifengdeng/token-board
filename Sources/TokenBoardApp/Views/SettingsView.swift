import AppKit
import SwiftUI
import TokenBoardCore

struct SettingsRootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            TBColors.surface.ignoresSafeArea()
            if model.showPreferences {
                PreferencesView(model: model)
            } else {
                AccountsManagementView(model: model)
            }
        }
        .frame(width: 800, height: 552)
        .sheet(item: $model.editorMode, onDismiss: {
            model.cancelActiveConnection()
            model.showExtensionGuide = false
        }) { mode in
            AccountEditorSheet(model: model, mode: mode)
        }
        .alert(
            model.noticeTitle ?? "",
            isPresented: Binding(
                get: { model.noticeTitle != nil },
                set: { if !$0 { model.noticeTitle = nil } }
            )
        ) {
            Button("好", role: .cancel) { model.noticeTitle = nil }
        } message: {
            Text(model.noticeBody)
        }
    }
}

private struct AccountsManagementView: View {
    @ObservedObject var model: AppModel

    private var groupedAccounts: [(provider: ProviderID, accounts: [Account])] {
        ProviderID.allCases.compactMap { provider in
            let entries = model.store.accounts.filter { $0.provider == provider }
            return entries.isEmpty ? nil : (provider, entries)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header: Pure typographic wordmark on the left, clustered compact actions on the right
            HStack(spacing: 8) {
                TokenBoardWordmark(
                    fontSize: 24,
                    showDemoBadge: model.store.demo,
                    onExitDemo: { model.switchToDemo(false) }
                )

                Spacer()

                Button {
                    model.showPreferences = true
                } label: {
                    Label("提醒", systemImage: "bell")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .buttonStyle(TBSecondaryButtonStyle())
                .help("刷新与提醒设置")

                if !model.store.accounts.isEmpty {
                    Button {
                        model.openAddSheet()
                    } label: {
                        Label("添加", systemImage: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                    }
                    .buttonStyle(TBPrimaryButtonStyle())
                    .help("添加账号")
                }

                Rectangle()
                    .fill(TBColors.line)
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 4)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("退出", systemImage: "power")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                }
                .buttonStyle(TBSubtleButtonStyle())
                .help("退出 Token Board")
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 16)

            Divider().padding(.horizontal, 32)

            if model.store.accounts.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(TBColors.selection)
                            .frame(width: 54, height: 54)
                        Image(systemName: "tray")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(TBColors.accent)
                    }
                    Text("添加你的第一个账号")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(TBColors.primary)
                    Text("连接后可以在菜单栏查看额度、积分和余额。")
                        .font(.system(size: 13))
                        .foregroundStyle(TBColors.muted)
                    Button {
                        model.openAddSheet()
                    } label: {
                        Label("添加账号", systemImage: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 20)
                            .frame(height: 44)
                    }
                    .buttonStyle(TBPrimaryButtonStyle())
                    .padding(.top, 6)
                }
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groupedAccounts, id: \.provider) { group in
                            Text("\(group.provider.displayName) (\(group.accounts.count))")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TBColors.primary)
                                .padding(.top, 16)
                                .padding(.bottom, 6)

                            ForEach(group.accounts) { account in
                                SettingsAccountRow(model: model, account: account)
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
                }
            }
        }
    }
}

private struct SettingsAccountRow: View {
    @ObservedObject var model: AppModel
    let account: Account

    private var snapshot: QuotaSnapshot? {
        model.store.snapshot(for: account.id)
    }

    private var actionTitle: String {
        if account.provider == .claude && (account.authenticated || snapshot != nil) {
            return "打开"
        }
        if account.usesAntigravityCLI { return "刷新" }
        if (account.provider == .cursor || account.provider == .grok)
            && TBValidation.isAccountID(account.pairCode) && TBValidation.isAccountID(account.browserProfile) {
            return "刷新"
        }
        return "连接"
    }

    var body: some View {
        let status = model.statusText(for: account)
        let attention = model.statusNeedsAttention(for: account)
        let meta: String = {
            var base = account.resolvedPlanName(snapshot: snapshot)
            if !account.visible { base += " · 已隐藏" }
            else if account.pinned { base += " · 已置顶" }
            return base
        }()

        HStack(spacing: 12) {
            ProviderBadgeView(provider: account.provider, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TBColors.primary)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 12))
                    .foregroundStyle(TBColors.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Circle()
                    .fill(attention ? TBColors.warning : TBColors.accent)
                    .frame(width: 6, height: 6)
                Text(status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(attention ? TBColors.warning : TBColors.muted)
                    .lineLimit(1)
            }
            .frame(width: 136, alignment: .leading)
            .help(model.store.errors[account.id] ?? "")

            Button(actionTitle) {
                model.connectOrAction(accountID: account.id)
            }
            .buttonStyle(TBSecondaryButtonStyle(height: 34, minWidth: 70))

            Button("编辑") {
                model.openEditSheet(accountID: account.id)
            }
            .buttonStyle(TBSecondaryButtonStyle(height: 34, minWidth: 70))
        }
        .frame(height: 62)
        .contextMenu {
            Button("刷新") {
                let pushBrowser = account.provider.usesBrowserExtension && !account.usesAntigravityCLI
                model.refreshAccount(id: account.id, requestBrowserRefresh: pushBrowser)
            }
            Button("上移") { model.moveAccount(id: account.id, offset: -1) }
            Button("下移") { model.moveAccount(id: account.id, offset: 1) }
            if account.provider.usesBrowserExtension && !account.usesAntigravityCLI {
                Divider()
                Button("重新连接") { model.openReconnectSheet(account: account) }
            }
        }
    }
}

struct PreferencesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("刷新与提醒")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(TBColors.primary)
                Spacer()
                Button {
                    model.showPreferences = false
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .buttonStyle(TBSecondaryButtonStyle())
            }
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .padding(.bottom, 18)

            Divider().padding(.horizontal, 32)

            VStack(alignment: .leading, spacing: 18) {
                Text("后台刷新")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TBColors.primary)

                HStack {
                    Text("刷新间隔")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TBColors.primary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { model.store.preferences.refreshMinutes },
                        set: { value in model.updatePreferences { $0.refreshMinutes = value } }
                    )) {
                        Text("5 分钟").tag(5)
                        Text("15 分钟").tag(15)
                        Text("30 分钟").tag(30)
                        Text("60 分钟").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Toggle("唤醒后刷新", isOn: Binding(
                    get: { model.store.preferences.refreshOnWake },
                    set: { value in model.updatePreferences { $0.refreshOnWake = value } }
                ))
                .font(.system(size: 13, weight: .medium))

                Text("Cursor / Grok / Gemini / WorkBuddy 由 Chrome 扩展通过本地通道实时同步。Claude 用量随 Claude Code 会话同步。")
                    .font(.system(size: 12))
                    .foregroundStyle(TBColors.muted)

                Divider()

                Text("通知")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TBColors.primary)

                Toggle("发送系统通知", isOn: Binding(
                    get: { model.store.preferences.notify },
                    set: { model.setNotificationsEnabled($0) }
                ))
                .font(.system(size: 13, weight: .medium))

                HStack {
                    Text("额度低于")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TBColors.primary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { Int(model.store.preferences.lowPercent) },
                        set: { value in model.updatePreferences { $0.lowPercent = Double(value) } }
                    )) {
                        Text("10%").tag(10)
                        Text("20%").tag(20)
                        Text("30%").tag(30)
                        Text("40%").tag(40)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                HStack {
                    Text("续费或到期提醒")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TBColors.primary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { model.store.preferences.renewalDays },
                        set: { value in model.updatePreferences { $0.renewalDays = value } }
                    )) {
                        Text("当天").tag(0)
                        Text("提前 1 天").tag(1)
                        Text("提前 3 天").tag(3)
                        Text("提前 7 天").tag(7)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                Text("余额提醒可在预付费账号里设置。")
                    .font(.system(size: 12))
                    .foregroundStyle(TBColors.muted)
            }
            .padding(.horizontal, 32)
            .padding(.top, 20)

            Spacer()
        }
    }
}

// MARK: - Unified Button Styles

struct TBPrimaryButtonStyle: ButtonStyle {
    var height: CGFloat? = nil
    var minWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: height)
            .foregroundStyle(TBColors.dynamic(light: 0xFFFFFF, dark: 0x161720))
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed
                        ? TBColors.dynamic(light: 0x373943, dark: 0xE0E0EF)
                        : TBColors.dynamic(light: 0x23242C, dark: 0xF4F4FA))
            )
    }
}

struct TBSecondaryButtonStyle: ButtonStyle {
    var height: CGFloat? = nil
    var minWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: height)
            .foregroundStyle(TBColors.primary)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed ? TBColors.sidebar : TBColors.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(TBColors.line, lineWidth: 1)
                    )
            )
    }
}

struct TBSubtleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TBSubtleButtonBody(configuration: configuration)
    }

    private struct TBSubtleButtonBody: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(hovered || configuration.isPressed ? TBColors.primary : TBColors.muted)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(configuration.isPressed ? TBColors.line : (hovered ? TBColors.sidebar : Color.clear))
                )
                .onHover { hovered = $0 }
        }
    }
}

struct TBDestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(height: 38)
            .foregroundStyle(TBColors.destructive)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed
                        ? TBColors.dynamic(light: 0xFDF1F2, dark: 0x36242B)
                        : Color.clear)
            )
    }
}
