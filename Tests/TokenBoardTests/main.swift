import Foundation
import Darwin
import TokenBoardCore

func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    if !condition() {
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
        exit(1)
    }
}

@MainActor
func runAllCoreTests() async {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("tb-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    setenv("TOKEN_BOARD_DATA_DIR", tempDir.path, 1)

    // MARK: - Phase 1: Models, Migration, Formatting, Notifications
    let id1 = UUID().uuidString
    let id2 = UUID().uuidString
    let id3 = UUID().uuidString
    let legacyJSON: [String: Any] = [
        "version": 1,
        "preferences": ["refreshMinutes": 30, "refreshOnWake": false, "lowPercent": 15, "renewalDays": 5, "notify": true],
        "accounts": [
            ["id": id1, "provider": "cursor", "dashboard": "x", "identity": "x@example.com", "visible": true, "pinned": false],
            ["id": id2, "provider": "gemini", "usageSource": "antigravity", "identity": "g@example.com", "visible": true, "pinned": true],
            ["id": id3, "provider": "chatgpt", "type": "workspace", "workspaceName": "Studio", "visible": false],
            ["id": "bad-id", "provider": "chatgpt"]
        ]
    ]
    try! DataDirectory.writeRawJSON(legacyJSON, to: DataDirectory.accountsFileURL)
    let store = AccountStore(demo: false)
    check(store.accounts.count == 3, "Should load 3 valid accounts and skip invalid ID")
    check(store.account(id: id1)?.provider == .grok, "Legacy cursor+x should migrate to grok")
    check(store.account(id: id2)?.usageSource == .antigravityCLI, "Legacy antigravity AX should migrate to antigravity-cli")
    check(store.preferences.refreshMinutes == 30 && store.preferences.notify == true && store.preferences.refreshOnWake == false, "Preferences decode")
    check(store.visibleAccounts.map(\.id) == [id2, id1], "Visible accounts sort pinned first")

    let webSnap = QuotaSnapshot(time: 1000, windows: [QuotaWindow(label: "本周", usedPercent: 10)], source: nil)
    let cliSnap = QuotaSnapshot(time: 1000, windows: [QuotaWindow(label: "本周", usedPercent: 20)], source: "antigravity-cli")
    try! store.saveSnapshot(webSnap, accountID: id2)
    check(store.snapshot(for: id2) == nil, "Antigravity CLI account must not return web snapshot")
    try! store.saveSnapshot(cliSnap, accountID: id2)
    check(store.snapshot(for: id2)?.windows.first?.remaining == 80, "Antigravity CLI account returns CLI snapshot")

    let f = TBFormatter.shared
    check(f.formatAmount(BalanceAmount(label: "总余额", value: "86.4", unit: "CNY")) == "¥86.40", "CNY formatting")
    check(f.formatAmount(BalanceAmount(label: "按量消费", value: "3.2", unit: "USD")) == "US$3.20", "USD formatting")
    let now: TimeInterval = 1_796_023_625
    let wSnap = QuotaSnapshot(windows: [QuotaWindow(label: "本周", usedPercent: 10, resetsAt: now + 6 * 86400 + 18 * 3600)])
    check(f.weeklyResetText(snapshot: wSnap, now: now) == "周重置 6天18小时", "Weekly countdown days+hours")
    check(f.weeklyResetText(snapshot: wSnap, now: now + 6 * 86400 + 18 * 3600 - 30) == "周重置 <1分钟", "Weekly countdown <1m")
    check(f.weeklyResetText(snapshot: wSnap, now: now + 6 * 86400 + 18 * 3600) == "周额度待更新", "Weekly countdown expired")

    let notifURL = tempDir.appendingPathComponent("notifications.json")
    let svc1 = NotificationService()
    let c1 = await svc1.claimNotificationKey("k1", now: now, fileURL: notifURL)
    let c2 = await svc1.claimNotificationKey("k1", now: now, fileURL: notifURL)
    check(c1 == true && c2 == false, "Notification memory dedupe")
    let svc2 = NotificationService()
    let c3 = await svc2.claimNotificationKey("k1", now: now, fileURL: notifURL)
    check(c3 == false, "Notification disk reload dedupe")

    // MARK: - Phase 2: Providers Parsing
    let codexPersonal = try! ChatGPTProvider.parseIdentity([
        "account": ["type": "chatgpt", "email": "EXAMPLE@example.com", "planType": "plus"],
        "userId": "user-1"
    ])
    check(codexPersonal.type == .personal && codexPersonal.identity == "example@example.com" && codexPersonal.detectedPlan == "Plus", "Codex personal")
    let codexBiz = try! ChatGPTProvider.parseIdentity([
        "account": ["type": "chatgpt", "planType": "business", "workspaceName": "Example Team"]
    ])
    check(codexBiz.type == .workspace && codexBiz.workspaceName == "Example Team", "Codex business")
    check((try? ChatGPTProvider.parseIdentity(["account": ["type": "apiKey"]])) == nil, "Codex rejects API key")

    let ds = try! DeepSeekProvider.parseBalance([
        "balance_infos": [
            ["currency": "CNY", "total_balance": "86.40", "granted_balance": "10.00", "topped_up_balance": "76.40"],
            ["currency": "USD", "total_balance": "2.00", "granted_balance": "0"]
        ]
    ])
    check(ds.amounts.count == 5 && f.formatAmount(ds.amounts[0]).hasPrefix("¥"), "DeepSeek parses CNY & USD")
    check((try? DeepSeekProvider.parseBalance([:])) == nil, "DeepSeek rejects empty response")

    let claudeSnap = try! ClaudeProvider.parseStatusLine([
        "rate_limits": [
            "five_hour": ["used_percentage": 38, "resets_at": now + 600],
            "seven_day": ["used_percentage": 21, "resets_at": now + 6000],
            "spend_limit": ["used_percentage": 20, "resets_at": now - 60]
        ]
    ], now: now)
    check(claudeSnap.windows.count == 2 && claudeSnap.windows[0].remaining == 62, "Claude omits expired windows")
    let claudeID = try! ClaudeProvider.parseIdentity([
        "loggedIn": true, "authMethod": "claude.ai", "email": "USER@example.com",
        "orgId": "org-1", "orgName": "Studio", "subscriptionType": "team"
    ])
    check(claudeID.identity == "user@example.com" && claudeID.type == .workspace && claudeID.detectedPlan == "Team", "Claude identity")

    let agySnap = try! GeminiProvider.parseAntigravityCLIQuota([
        "status": "SUCCESS",
        "command": [
            "name": "usage",
            "data": [
                "groups": [
                    ["name": "Claude and GPT models", "buckets": [["id": "gemini-5h", "remaining_fraction": 1.0]]],
                    ["name": "Gemini Models", "buckets": [
                        ["id": "gemini-weekly", "remaining_fraction": 0.94, "reset_time": "2026-12-07T02:38:45.125Z"],
                        ["id": "gemini-5h", "remaining_fraction": 0.8829, "reset_time": "2026-11-30T12:38:45Z"]
                    ]]
                ]
            ]
        ]
    ])
    check(agySnap.source == "antigravity-cli" && agySnap.windows.count == 2 && abs(agySnap.windows[0].remaining - 88.29) < 0.01, "Antigravity CLI parser")

    // Gemini + Google One merge keeps the newest timestamp
    let olderGemini = QuotaSnapshot(time: 1000, windows: [QuotaWindow(label: "本周", usedPercent: 10)], plan: "Ultra 5X", identity: "g@example.com")
    let newerGoogleOne = QuotaSnapshot(time: 2000, amounts: [BalanceAmount(label: "Google One AI 积分", value: "1240", unit: "积分")], source: "googleOne", identity: "g@example.com")
    let merged = BrowserReadingConverter.mergeGemini(existing: olderGemini, incoming: newerGoogleOne, incomingSource: "googleOne")
    check(merged.time == 2000 && merged.windows.count == 1 && merged.amounts.count == 1, "Gemini + Google One merge preserves latest time")

    // MARK: - Phase 2: ProcessRunner timeout & cleanup
    let procRes = try! await ProcessRunner.run(
        executableURL: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", "echo hello"],
        environment: [:],
        timeoutSeconds: 3
    )
    check(procRes.terminationStatus == 0 && !procRes.timedOut && String(data: procRes.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "hello", "ProcessRunner normal run")

    // MARK: - Phase 2: Unix Domain Socket LocalBridgeServer <-> BridgeClient
    let sockURL = DataDirectory.bridgeSocketURL
    let coordinator = BridgeCoordinator(store: store)
    var pairedCompletion: PairingCompletion?
    coordinator.onPairingCompleted = { completion in
        pairedCompletion = completion
    }

    let server = LocalBridgeServer(socketURL: sockURL, handlers: coordinator.makeHandlers())
    try! server.start()
    defer { server.stop() }

    let flowID = UUID().uuidString
    let newCursorID = UUID().uuidString
    let newPairCode = UUID().uuidString
    let chromeProfile = UUID().uuidString
    coordinator.activeFlow = ActivePairingFlow(provider: .cursor, accountID: newCursorID, pairCode: newPairCode, flowID: flowID)

    // 1) Pairing state message over Unix socket (run client on background thread so @MainActor handles the server callback)
    let readyReply = await Task.detached {
        BridgeClient.send(
            envelope: BridgeEnvelope(kind: .browserMessage, browser: BrowserMessagePayload(flowID: flowID, source: "cursor", state: "ready")),
            socketURL: sockURL
        )
    }.value
    check(readyReply?.ok == true, "Socket pairing state ready accepted")

    // 2) Auto-pair cursor reading over Unix socket
    let pairReply = await Task.detached {
        BridgeClient.send(
            envelope: BridgeEnvelope(
                kind: .browserMessage,
                browser: BrowserMessagePayload(
                    flowID: flowID,
                    profile: chromeProfile,
                    source: "cursor",
                    identity: "cursor@example.com",
                    autoPair: true,
                    windows: ["cursorModels": IncomingWindowPayload(used: 24, resetDate: "2026-12-15")],
                    onDemand: 3.21,
                    plan: "Pro"
                )
            ),
            socketURL: sockURL
        )
    }.value
    check(pairReply?.ok == true && pairReply?.accountID == newCursorID && pairReply?.pairCode == newPairCode, "Socket autoPair succeeds")
    check(pairedCompletion?.snapshot.windows.first?.remaining == 76 && pairedCompletion?.profile == chromeProfile, "Pairing completion callback received")

    // 3) Long-lived profile registration + server-initiated push refresh -> client result
    let regFD = BridgeClient.connectSocket(url: sockURL)!
    let regPacket = try! FrameCodec.encodeFrame(BridgeEnvelope(kind: .registerProfile, profile: chromeProfile))
    check(FrameCodec.writeAll(fd: regFD, data: regPacket), "Send registerProfile")

    // Wait briefly for server to register profile
    for _ in 0..<20 {
        if server.hasConnectedProfile(chromeProfile) { break }
        try? await Task.sleep(nanoseconds: 25_000_000)
    }
    check(server.hasConnectedProfile(chromeProfile), "Profile registered on bridge server")

    // Spawn mock extension responder on regFD
    DispatchQueue.global(qos: .utility).async {
        if let pushed = FrameCodec.readFrame(fd: regFD, timeoutMs: 3000),
           let cmd = try? JSONDecoder().decode(BridgePushCommand.self, from: pushed) {
            let reply = BridgeEnvelope(kind: .refreshResult, profile: chromeProfile, accountID: cmd.accountID, requestID: cmd.requestID, state: "ok")
            if let packet = try? FrameCodec.encodeFrame(reply) {
                _ = FrameCodec.writeAll(fd: regFD, data: packet)
            }
        }
    }

    let pushState = await server.requestBrowserRefresh(profile: chromeProfile, source: .cursor, accountID: newCursorID, timeoutSeconds: 4)
    check(pushState == "ok", "Server-initiated browser refresh roundtrip succeeded via socket")
    Darwin.close(regFD)

    // 4) Browser messages must not overwrite an Antigravity CLI Gemini account's snapshot
    var agyAccount = store.account(id: id2)!
    let agyPairCode = UUID().uuidString
    agyAccount.pairCode = agyPairCode
    agyAccount.browserProfile = chromeProfile
    try! store.upsertAccount(agyAccount)
    try! store.saveSnapshot(cliSnap, accountID: id2)

    let bgGeminiReply = await Task.detached {
        BridgeClient.send(
            envelope: BridgeEnvelope(
                kind: .browserMessage,
                browser: BrowserMessagePayload(
                    accountID: id2,
                    pairCode: agyPairCode,
                    profile: chromeProfile,
                    source: "gemini",
                    identity: "g@example.com",
                    windows: ["weekly": IncomingWindowPayload(used: 5)]
                )
            ),
            socketURL: sockURL
        )
    }.value
    check(bgGeminiReply?.error == "该配对已失效。", "Background browser sync should be rejected for Antigravity CLI account")
    check(store.snapshot(for: id2)?.source == "antigravity-cli" && store.snapshot(for: id2)?.windows.first?.remaining == 80, "Antigravity CLI snapshot must remain intact after rejected background browser sync")

    let manualGeminiReply = await Task.detached {
        BridgeClient.send(
            envelope: BridgeEnvelope(
                kind: .browserMessage,
                browser: BrowserMessagePayload(
                    profile: chromeProfile,
                    source: "gemini",
                    identity: "g@example.com",
                    autoPair: true,
                    windows: ["weekly": IncomingWindowPayload(used: 5)]
                )
            ),
            socketURL: sockURL
        )
    }.value
    check(manualGeminiReply?.ok != true && (manualGeminiReply?.error?.contains("Antigravity CLI") == true), "Manual autoPair browser sync should explain Antigravity CLI mode")
    check(store.snapshot(for: id2)?.source == "antigravity-cli", "Antigravity CLI snapshot must remain intact after rejected manual browser sync")

    print("Phase 1 + Phase 2 TokenBoardCore tests passed.")
}

await runAllCoreTests()
