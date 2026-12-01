import Foundation
import UserNotifications

public actor NotificationService {
    public static let shared = NotificationService()

    private var deliveredKeys: Set<String> = []
    private var loadedFromDisk = false
    private var diskRecords: [String: Double] = [:]

    public init() {}

    public func ensureLoaded(fileURL: URL = DataDirectory.notificationsFileURL) {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        if let saved = DataDirectory.readJSON([String: Double].self, from: fileURL) {
            diskRecords = saved
            deliveredKeys.formUnion(saved.keys)
        }
    }

    /// Evaluates whether a key is new and records it in memory + disk.
    /// Returns true if notification should be emitted.
    public func claimNotificationKey(
        _ key: String,
        now: TimeInterval = Date().timeIntervalSince1970,
        fileURL: URL = DataDirectory.notificationsFileURL
    ) -> Bool {
        ensureLoaded(fileURL: fileURL)
        if deliveredKeys.contains(key) {
            return false
        }
        deliveredKeys.insert(key)
        diskRecords = diskRecords.filter { now - $0.value <= 45 * 86400 }
        diskRecords[key] = now
        try? DataDirectory.writeJSON(diskRecords, to: fileURL)
        return true
    }

    public func releaseKey(_ key: String, fileURL: URL = DataDirectory.notificationsFileURL) {
        deliveredKeys.remove(key)
        diskRecords.removeValue(forKey: key)
        try? DataDirectory.writeJSON(diskRecords, to: fileURL)
    }

    public func checkReminders(
        account: Account,
        snapshot: QuotaSnapshot?,
        preferences: Preferences,
        now: Date = Date(),
        deliver: @escaping @Sendable (_ key: String, _ title: String, _ body: String) async -> Bool
    ) async {
        guard preferences.notify else { return }
        let nowEpoch = now.timeIntervalSince1970
        let freshness = max(30.0, Double(preferences.refreshMinutes) * 2.0) * 60.0
        let today = TBFormatter.shared.formatDay(now)

        if let snapshot, nowEpoch - snapshot.time <= freshness {
            for window in snapshot.windows {
                if window.resetsAt > 0 && window.resetsAt <= nowEpoch { continue }
                if window.remaining >= preferences.lowPercent { continue }
                let token = window.resetsAt > 0 ? String(Int(window.resetsAt)) : today
                let key = "\(account.id)/usage/\(window.label)/\(token)"
                let body = "\(window.label)额度仅剩 \(TBFormatter.shared.formatPercent(window.remaining))。"
                if claimNotificationKey(key, now: nowEpoch) {
                    let ok = await deliver(key, account.displayName, body)
                    if !ok { releaseKey(key) }
                }
            }

            if let threshold = TBValidation.parseFiniteDouble(account.lowBalance) {
                for amount in snapshot.amounts {
                    guard amount.unit == account.currency, amount.label == "总余额",
                          let current = TBValidation.parseFiniteDouble(amount.value),
                          current < threshold else { continue }
                    let key = "\(account.id)/balance/\(today)"
                    let body = "余额低于提醒阈值，当前 \(TBFormatter.shared.formatAmount(amount))"
                    if claimNotificationKey(key, now: nowEpoch) {
                        let ok = await deliver(key, account.displayName, body)
                        if !ok { releaseKey(key) }
                    }
                }
            }
        }

        let renewalDay = account.renewal.isEmpty ? (snapshot?.expiration ?? "") : account.renewal
        if let date = TBFormatter.shared.parseDay(renewalDay) {
            let startOfToday = Calendar.current.startOfDay(for: now)
            let days = Calendar.current.dateComponents([.day], from: startOfToday, to: date).day ?? -1
            if days >= 0 && days <= preferences.renewalDays {
                let key = "\(account.id)/renewal/\(renewalDay)"
                let body = TBFormatter.shared.renewalText(account: account, snapshot: snapshot, countdown: true, today: now)
                if claimNotificationKey(key, now: nowEpoch) {
                    let ok = await deliver(key, account.displayName, body)
                    if !ok { releaseKey(key) }
                }
            }
        }
    }

    public static func deliverSystemNotification(key: String, title: String, body: String) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: key, content: content, trigger: nil)
        return await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().add(request) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    public static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }
}
