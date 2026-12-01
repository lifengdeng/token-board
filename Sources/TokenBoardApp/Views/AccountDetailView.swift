import SwiftUI
import TokenBoardCore

struct AccountDetailView: View {
    @ObservedObject var model: AppModel
    let account: Account

    private var snapshot: QuotaSnapshot? {
        model.store.snapshot(for: account.id)
    }

    private var isRefreshing: Bool {
        model.refreshingIDs.contains(account.id)
    }

    private var problem: String? {
        model.store.errors[account.id]
    }

    var body: some View {
        let windows = snapshot?.windows ?? []
        let amounts = snapshot?.amounts ?? []
        let renewal = TBFormatter.shared.renewalText(account: account, snapshot: snapshot, countdown: true)
        let status = model.statusText(for: account)
        let stamp = snapshot.map { TBFormatter.shared.formatClock(epoch: $0.time, format: "M 月 d 日 HH:mm") } ?? ""
        let isCached = !stamp.isEmpty && status == "已显示上次读数"

        VStack(spacing: 0) {
            // Top bar
            HStack {
                Button {
                    model.overviewAccountID = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .medium))
                        Text("总览")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(TBColors.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                BoardIconButton(systemName: "arrow.clockwise", helpText: "刷新这个账号", disabled: isRefreshing) {
                    let pushBrowser = account.provider.usesBrowserExtension && !account.usesAntigravityCLI
                    model.refreshAccount(id: account.id, requestBrowserRefresh: pushBrowser)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            // Account title header
            HStack(spacing: 10) {
                ProviderBadgeView(provider: account.provider, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.displayName)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(TBColors.primary)
                        .lineLimit(1)
                    let stateText: String = {
                        if isRefreshing { return "正在刷新…" }
                        if !stamp.isEmpty {
                            return (isCached ? "上次读数 " : "更新于 ") + stamp
                        }
                        return status
                    }()
                    Text("\(account.resolvedPlanName(snapshot: snapshot)) · \(stateText)")
                        .font(.system(size: 11))
                        .foregroundStyle(TBColors.boardMuted)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 10)

            Rectangle()
                .fill(TBColors.boardRule)
                .frame(height: 1)
                .padding(.horizontal, 18)

            // Scrollable detail body
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(windows) { window in
                        let low = window.remaining < model.store.preferences.lowPercent
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("\(window.label)剩余")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TBColors.boardMuted)
                                Spacer()
                                Text(TBFormatter.shared.formatPercent(window.remaining))
                                    .font(.system(size: 15, weight: .regular).monospacedDigit())
                                    .foregroundStyle(low ? TBColors.warning : TBColors.primary)
                            }
                            QuotaMeterView(remaining: window.remaining, isLow: low)
                            let resetLabel: String = {
                                let clock = TBFormatter.shared.formatClock(epoch: window.resetsAt, format: "M 月 d 日 HH:mm")
                                if !clock.isEmpty { return "\(clock) 重置" }
                                if let date = window.resetDate, !date.isEmpty { return "\(date) 重置" }
                                return ""
                            }()
                            if !resetLabel.isEmpty {
                                Text(resetLabel)
                                    .font(.system(size: 10))
                                    .foregroundStyle(TBColors.boardMuted)
                            }
                        }
                    }

                    ForEach(amounts) { amount in
                        HStack {
                            Text(amount.label)
                                .font(.system(size: 12))
                                .foregroundStyle(TBColors.boardMuted)
                            Spacer()
                            Text("\(TBFormatter.shared.formatAmount(amount)) \(amount.unit)")
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(TBColors.primary)
                        }
                        .padding(.vertical, 2)
                    }

                    if !renewal.isEmpty {
                        Text(renewal)
                            .font(.system(size: 12))
                            .foregroundStyle(TBColors.boardMuted)
                            .padding(.top, 2)
                    }

                    if let problem, !problem.isEmpty, !isRefreshing {
                        Text(problem)
                            .font(.system(size: 11))
                            .foregroundStyle(TBColors.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    } else if snapshot == nil {
                        Text("连接账号后，这里会显示额度或余额。")
                            .font(.system(size: 12))
                            .foregroundStyle(TBColors.boardMuted)
                            .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .frame(maxHeight: 340)

            Rectangle()
                .fill(TBColors.boardRule)
                .frame(height: 1)
                .padding(.horizontal, 18)

            // Footer
            HStack {
                Text(account.sourceDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(TBColors.boardMuted)
                    .lineLimit(1)
                Spacer()
                Button("编辑账号") {
                    model.openEditSheet(accountID: account.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(TBColors.muted)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .padding(.horizontal, 18)
            .frame(height: 40)
        }
    }
}
