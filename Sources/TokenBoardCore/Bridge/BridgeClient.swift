import Foundation
import CommonCrypto
import Darwin

/// Thin CLI bridge used by Chrome Native Messaging (`chrome-extension://...`) and `--claude-statusline`.
/// Runs without starting AppKit/SwiftUI so cold-start latency stays in milliseconds.
public enum BridgeClient {
    public static let nativeHostName = "app.tokenboard.bridge"

    public static func extensionOrigin(bundle: Bundle = .main) -> String {
        guard let resourceURL = bundle.resourceURL else { return "" }
        let manifestURL = resourceURL.appendingPathComponent("Browser Extension/manifest.json")
        let manifest = DataDirectory.readDictionary(from: manifestURL)
        guard let keyString = manifest["key"] as? String,
              let keyData = Data(base64Encoded: keyString),
              !keyData.isEmpty else {
            return ""
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        keyData.withUnsafeBytes { raw in
            _ = CC_SHA256(raw.baseAddress, CC_LONG(raw.count), &digest)
        }
        var extensionID = ""
        extensionID.reserveCapacity(32)
        for index in 0..<16 {
            let byte = digest[index]
            let high = UnicodeScalar(97 + Int(byte >> 4))!
            let low = UnicodeScalar(97 + Int(byte & 0x0F))!
            extensionID.append(Character(high))
            extensionID.append(Character(low))
        }
        return "chrome-extension://\(extensionID)/"
    }

    public static func chromeStoreURL(bundle: Bundle = .main) -> URL? {
        guard let enabled = bundle.object(forInfoDictionaryKey: "TBChromeWebStoreEnabled") as? Bool,
              enabled else { return nil }
        let origin = extensionOrigin(bundle: bundle)
        guard let host = URL(string: origin)?.host, !host.isEmpty else { return nil }
        return URL(string: "https://chromewebstore.google.com/detail/\(host)")
    }

    public static func installBrowserHostManifest(bundle: Bundle = .main) throws {
        let origin = extensionOrigin(bundle: bundle)
        guard !origin.isEmpty else {
            throw TBError.message("安装包缺少 Token Board 浏览器扩展。")
        }
        guard let executablePath = bundle.executablePath, !executablePath.isEmpty else {
            throw TBError.message("无法定位 Token Board 可执行文件路径。")
        }
        let folder = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts", isDirectory: true)
        let manifest: [String: Any] = [
            "name": nativeHostName,
            "description": "Token Board 本地额度读取",
            "path": executablePath,
            "type": "stdio",
            "allowed_origins": [origin]
        ]
        try DataDirectory.writeRawJSON(manifest, to: folder.appendingPathComponent("\(nativeHostName).json"))
    }

    // MARK: - Socket Transport

    public static func connectSocket(url: URL = DataDirectory.bridgeSocketURL) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = url.path.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            pathBytes.withUnsafeBytes { src in
                dest.copyBytes(from: src)
            }
        }
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            Darwin.close(fd)
            return nil
        }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    public static func send(envelope: BridgeEnvelope, socketURL: URL = DataDirectory.bridgeSocketURL) -> BridgeReply? {
        guard let fd = connectSocket(url: socketURL) else { return nil }
        defer { Darwin.close(fd) }
        guard let packet = try? FrameCodec.encodeFrame(envelope),
              FrameCodec.writeAll(fd: fd, data: packet),
              let responseData = FrameCodec.readFrame(fd: fd, timeoutMs: 8_000),
              let reply = try? JSONDecoder().decode(BridgeReply.self, from: responseData) else {
            return nil
        }
        return reply
    }

    // MARK: - Chrome Native Messaging Entrypoint

    public static func runNativeMessagingHost(origin: String, bundle: Bundle = .main) -> Int32 {
        let expected = extensionOrigin(bundle: bundle)
        guard !expected.isEmpty, origin == expected else { return 1 }

        guard let frame = FrameCodec.readFrame(fd: STDIN_FILENO, timeoutMs: 10_000) else { return 1 }
        guard let payload = try? JSONDecoder().decode(BrowserMessagePayload.self, from: frame) else {
            writeNativeReply(.failure("消息格式无法识别。"))
            return 0
        }

        // Long-lived port mode: extension watches refresh push commands from the main app.
        if payload.kind == "watchRefresh" || payload.kind == "watchCursorRefresh" {
            guard let profile = payload.profile, TBValidation.isAccountID(profile) else { return 1 }
            return runLongLivedProxy(profile: profile)
        }

        if payload.kind == "refreshResult" || payload.kind == "cursorRefreshResult" {
            let envelope = BridgeEnvelope(
                kind: .refreshResult,
                profile: payload.profile,
                accountID: payload.accountID,
                requestID: payload.requestID,
                state: payload.state
            )
            let reply = send(envelope: envelope) ?? BridgeReply(ok: false)
            return writeNativeReply(reply) ? 0 : 1
        }

        // Normal one-shot browser message (pairing state or quota reading)
        let envelope = BridgeEnvelope(kind: .browserMessage, browser: payload)
        if let reply = send(envelope: envelope) {
            return writeNativeReply(reply) ? 0 : 1
        }

        // Offline fallback when main app is not running: verify & persist directly for already paired accounts.
        let offlineReply = handleOfflineBrowserMessage(payload)
        return writeNativeReply(offlineReply) ? 0 : 1
    }

    private static func runLongLivedProxy(profile: String) -> Int32 {
        guard let sockFD = connectSocket() else {
            return 1
        }
        defer { Darwin.close(sockFD) }

        let register = BridgeEnvelope(kind: .registerProfile, profile: profile)
        guard let packet = try? FrameCodec.encodeFrame(register),
              FrameCodec.writeAll(fd: sockFD, data: packet) else {
            return 1
        }

        while true {
            var pfds = [
                pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
                pollfd(fd: sockFD, events: Int16(POLLIN), revents: 0)
            ]
            let ready = poll(&pfds, 2, -1)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }

            // Chrome disconnected or sent a message over the port
            if (pfds[0].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                break
            }
            if (pfds[0].revents & Int16(POLLIN)) != 0 {
                guard let chromeFrame = FrameCodec.readFrame(fd: STDIN_FILENO, timeoutMs: 2_000) else {
                    break
                }
                if let msg = try? JSONDecoder().decode(BrowserMessagePayload.self, from: chromeFrame),
                   msg.kind == "refreshResult" || msg.kind == "cursorRefreshResult" {
                    let forward = BridgeEnvelope(
                        kind: .refreshResult,
                        profile: msg.profile ?? profile,
                        accountID: msg.accountID,
                        requestID: msg.requestID,
                        state: msg.state
                    )
                    if let out = try? FrameCodec.encodeFrame(forward) {
                        _ = FrameCodec.writeAll(fd: sockFD, data: out)
                    }
                }
            }

            // Main app pushed a refresh command down to Chrome
            if (pfds[1].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                break
            }
            if (pfds[1].revents & Int16(POLLIN)) != 0 {
                guard let serverFrame = FrameCodec.readFrame(fd: sockFD, timeoutMs: 2_000) else {
                    break
                }
                var length = UInt32(serverFrame.count).littleEndian
                var packet = Data(bytes: &length, count: 4)
                packet.append(serverFrame)
                if !FrameCodec.writeAll(fd: STDOUT_FILENO, data: packet) {
                    break
                }
            }
        }
        return 0
    }

    @discardableResult
    private static func writeNativeReply(_ reply: BridgeReply) -> Bool {
        guard let packet = try? FrameCodec.encodeFrame(reply) else { return false }
        return FrameCodec.writeAll(fd: STDOUT_FILENO, data: packet)
    }

    private static func handleOfflineBrowserMessage(_ payload: BrowserMessagePayload) -> BridgeReply {
        if payload.flowID != nil || payload.autoPair == true {
            return .failure("请先打开 Token Board 应用，再完成账号连接。")
        }
        guard let accountID = payload.accountID,
              let pairCode = payload.pairCode,
              let profile = payload.profile,
              let source = payload.source,
              TBValidation.isAccountID(accountID),
              TBValidation.isAccountID(pairCode),
              TBValidation.isAccountID(profile),
              let provider = BrowserReadingConverter.provider(forSource: source) else {
            return .failure("配对码无效。")
        }

        let accountsData = DataDirectory.readDictionary(from: DataDirectory.accountsFileURL)
        guard let rawAccounts = accountsData["accounts"] as? [[String: Any]],
              let matched = rawAccounts.first(where: { ($0["id"] as? String) == accountID }),
              let jsonData = try? JSONSerialization.data(withJSONObject: matched),
              let account = try? JSONDecoder().decode(Account.self, from: jsonData) else {
            return .failure("该配对已失效。")
        }

        guard account.provider == provider, account.pairCode == pairCode, !account.usesAntigravityCLI else {
            return .failure("该配对已失效。")
        }

        let identity = TBValidation.normalizedIdentity(payload.identity ?? "")
        let expectedIdentity = TBValidation.normalizedIdentity(account.identity)
        guard !expectedIdentity.isEmpty, expectedIdentity == identity else {
            return .failure("网页当前账号未通过核验。请打开用量页的头像菜单并核对账号标识。")
        }
        if !account.browserProfile.isEmpty && account.browserProfile != profile {
            return .failure("此账号已绑定另一个 Chrome 个人资料。")
        }

        do {
            var snapshot = try BrowserReadingConverter.buildSnapshot(from: payload, identity: identity)
            if provider == .gemini {
                let snapURL = try DataDirectory.snapshotFileURL(accountID: accountID)
                let existing = DataDirectory.readJSON(QuotaSnapshot.self, from: snapURL)
                snapshot = BrowserReadingConverter.mergeGemini(existing: existing, incoming: snapshot, incomingSource: source)
            }
            let snapURL = try DataDirectory.snapshotFileURL(accountID: accountID)
            try DataDirectory.writeJSON(snapshot, to: snapURL)
            return .success()
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: - Claude StatusLine Entrypoint

    public static func runClaudeStatusLine(accountID: String) -> Int32 {
        guard TBValidation.isAccountID(accountID) else { return 1 }

        // Verify the account exists and belongs to Claude
        let accountsDict = DataDirectory.readDictionary(from: DataDirectory.accountsFileURL)
        let accounts = accountsDict["accounts"] as? [[String: Any]] ?? []
        guard accounts.contains(where: { ($0["id"] as? String) == accountID && ($0["provider"] as? String) == "claude" }) else {
            return 1
        }

        var input = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = Darwin.read(STDIN_FILENO, &chunk, chunk.count)
            if n < 0 {
                if errno == EINTR { continue }
                return 1
            }
            if n == 0 { break }
            if input.count + n > 256 * 1024 { return 1 }
            input.append(chunk, count: n)
        }
        guard !input.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else {
            return 1
        }

        guard let snapshot = try? ClaudeProvider.parseStatusLine(json) else {
            return 0
        }

        // Deliver immediately to main app via Unix socket if running; otherwise save snapshot directly.
        let envelope = BridgeEnvelope(kind: .claudeStatusLine, accountID: accountID, snapshot: snapshot)
        if let reply = send(envelope: envelope), reply.ok == true {
            return 0
        }
        if let snapURL = try? DataDirectory.snapshotFileURL(accountID: accountID) {
            do {
                try DataDirectory.writeJSON(snapshot, to: snapURL)
                return 0
            } catch {
                return 1
            }
        }
        return 1
    }
}
