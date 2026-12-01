import SwiftUI
import TokenBoardCore

struct BoardRootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if let detailID = model.overviewAccountID,
               let account = model.store.account(id: detailID) {
                AccountDetailView(model: model, account: account)
            } else {
                OverviewBoardView(model: model)
            }
        }
        .frame(width: 460)
    }
}

struct OverviewBoardView: View {
    @ObservedObject var model: AppModel

    private var visibleAccounts: [Account] {
        model.store.visibleAccounts
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 6) {
                HStack(alignment: .center, spacing: 7) {
                    TokenBoardWordmark(fontSize: 15)
                    Text("\(visibleAccounts.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(TBColors.boardMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(TBColors.boardRule)
                        )
                    if model.store.demo {
                        Text("演示")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(TBColors.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule()
                                    .fill(TBColors.selection.opacity(0.85))
                            )
                    }
                }
                Spacer()
                if !visibleAccounts.isEmpty {
                    BoardIconButton(systemName: "arrow.clockwise", helpText: "刷新") {
                        model.refreshAll()
                    }
                }
                BoardIconButton(systemName: "gearshape", helpText: "账号设置") {
                    model.onCloseBoard?()
                    model.onOpenSettings?()
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 44)

            Rectangle()
                .fill(TBColors.boardRule)
                .frame(height: 1)
                .padding(.horizontal, 18)

            if visibleAccounts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.store.accounts.isEmpty ? "还没有账号" : "账号已隐藏")
                        .font(.system(size: 13))
                        .foregroundStyle(TBColors.primary)
                    Text("可在账号设置中管理要显示的账号。")
                        .font(.system(size: 11))
                        .foregroundStyle(TBColors.boardMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            } else {
                // TimelineView updates only the countdown labels every 30s without rebuilding the whole window.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let now = context.date.timeIntervalSince1970
                    let content = LazyVStack(spacing: 0) {
                        ForEach(Array(visibleAccounts.enumerated()), id: \.element.id) { index, account in
                            OverviewAccountRow(
                                model: model,
                                account: account,
                                now: now
                            ) {
                                model.overviewAccountID = account.id
                            }
                            if index + 1 < visibleAccounts.count {
                                Rectangle()
                                    .fill(TBColors.boardRule)
                                    .frame(height: 1)
                                    .padding(.horizontal, 18)
                            }
                        }
                    }

                    if visibleAccounts.count > 6 {
                        ScrollView(.vertical, showsIndicators: true) {
                            content
                        }
                        .frame(height: 6 * 56)
                    } else {
                        content
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}

private struct OverviewAccountRow: View {
    @ObservedObject var model: AppModel
    let account: Account
    let now: TimeInterval
    let onSelect: () -> Void

    @State private var hovered = false

    private var snapshot: QuotaSnapshot? {
        model.store.snapshot(for: account.id)
    }

    private var status: String {
        model.statusText(for: account)
    }

    private var stale: Bool {
        model.statusNeedsAttention(for: account)
    }

    private var primaryColor: Color {
        hovered ? Color(nsColor: .alternateSelectedControlTextColor) : TBColors.primary
    }

    private var mutedColor: Color {
        hovered ? Color(nsColor: .alternateSelectedControlTextColor) : TBColors.boardMuted
    }

    private var warningColor: Color {
        hovered ? Color(nsColor: .alternateSelectedControlTextColor) : TBColors.warning
    }

    var body: some View {
        let windows = Array((snapshot?.windows ?? []).prefix(3))
        let amounts = snapshot?.amounts ?? []
        let plan = account.resolvedPlanName(snapshot: snapshot)
        let weeklyReset = TBFormatter.shared.weeklyResetText(snapshot: snapshot, now: now)
        let showSourceSubtitle = account.provider == .gemini && !account.usesAntigravityCLI

        Button(action: onSelect) {
            HStack(spacing: 10) {
                ProviderBadgeView(provider: account.provider, size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(account.displayName)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(primaryColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 4) {
                        Text(plan)
                            .font(.system(size: 11))
                            .foregroundStyle(mutedColor)
                            .lineLimit(1)
                        if account.pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(mutedColor)
                        }
                        if !weeklyReset.isEmpty {
                            Text("· \(weeklyReset)")
                                .font(.system(size: 10))
                                .foregroundStyle(mutedColor)
                                .lineLimit(1)
                        }
                    }

                    if showSourceSubtitle {
                        Text("Gemini 网页")
                            .font(.system(size: 10))
                            .foregroundStyle(mutedColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !windows.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(windows) { window in
                            let low = window.remaining < model.store.preferences.lowPercent
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(TBFormatter.shared.formatPercent(window.remaining))
                                    .font(.system(size: 14, weight: .regular).monospacedDigit())
                                    .foregroundStyle(low ? warningColor : primaryColor)
                                Text(window.label)
                                    .font(.system(size: 10))
                                    .foregroundStyle(mutedColor)
                                    .lineLimit(1)
                                QuotaMeterView(remaining: window.remaining, isLow: low, highlighted: hovered)
                                    .padding(.top, 1)
                            }
                            .frame(width: 63, alignment: .trailing)
                        }
                    }
                } else if let firstAmount = amounts.first {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(TBFormatter.shared.formatAmount(firstAmount))
                            .font(.system(size: 17, weight: .regular).monospacedDigit())
                            .foregroundStyle(primaryColor)
                        let caption: String = (firstAmount.unit == "CNY" || firstAmount.unit == "USD")
                            ? "\(firstAmount.label == "按量消费" ? firstAmount.label : "余额") · \(firstAmount.unit)"
                            : firstAmount.label
                        Text(caption)
                            .font(.system(size: 10))
                            .foregroundStyle(mutedColor)
                    }
                } else {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(warningColor)
                }

                Image(systemName: (stale && snapshot != nil) ? "clock.arrow.circlepath" : "chevron.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle((stale && snapshot != nil) ? warningColor : mutedColor)
                    .frame(width: 14)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(minHeight: 54)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovered ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("\(account.displayName)，\(plan)，\(status)")
    }
}
