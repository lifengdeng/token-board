import Foundation
import Darwin

public struct BridgeHandlers: Sendable {
    public var onBrowserMessage: @Sendable (BrowserMessagePayload) async -> BridgeReply
    public var onClaudeStatusLine: @Sendable (String, QuotaSnapshot) async -> BridgeReply

    public init(
        onBrowserMessage: @escaping @Sendable (BrowserMessagePayload) async -> BridgeReply,
        onClaudeStatusLine: @escaping @Sendable (String, QuotaSnapshot) async -> BridgeReply
    ) {
        self.onBrowserMessage = onBrowserMessage
        self.onClaudeStatusLine = onClaudeStatusLine
    }
}

/// Asynchronous Unix Domain Socket server (0600) replacing file-lock polling and kqueue watchers.
public final class LocalBridgeServer: @unchecked Sendable {
    private let socketURL: URL
    private let handlers: BridgeHandlers
    private let queue = DispatchQueue(label: "app.tokenboard.bridge.server", qos: .utility)
    private let stateLock = NSLock()

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var activePorts: [String: Int32] = [:]
    private var pendingRefreshes: [String: CheckedContinuation<String, Never>] = [:]

    public init(socketURL: URL = DataDirectory.bridgeSocketURL, handlers: BridgeHandlers) {
        self.socketURL = socketURL
        self.handlers = handlers
    }

    deinit {
        stop()
    }

    public func start() throws {
        try DataDirectory.ensureDirectory(socketURL.deletingLastPathComponent())
        let path = socketURL.path
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw TBError.message("无法创建本地通信套接字。")
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = path.utf8CString
        guard pathBytes.count <= maxPathLen else {
            Darwin.close(fd)
            throw TBError.message("套接字路径过长。")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            pathBytes.withUnsafeBytes { src in
                dest.copyBytes(from: src)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            throw TBError.message("无法绑定本地通信套接字（errno=\(errno)）。")
        }

        chmod(path, 0o600)
        guard Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            unlink(path)
            throw TBError.message("无法监听本地通信套接字。")
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        self.listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        self.acceptSource = source
        source.resume()
    }

    public func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        listenFD = -1

        stateLock.lock()
        let fds = Array(activePorts.values)
        activePorts.removeAll()
        let continuations = Array(pendingRefreshes.values)
        pendingRefreshes.removeAll()
        stateLock.unlock()

        for fd in fds { Darwin.close(fd) }
        for cont in continuations { cont.resume(returning: "browser") }
        unlink(socketURL.path)
    }

    public func hasConnectedProfile(_ profile: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activePorts[profile] != nil
    }

    private func activePort(for profile: String) -> Int32? {
        stateLock.withLock { activePorts[profile] }
    }

    private func storePendingRefresh(_ continuation: CheckedContinuation<String, Never>, for requestID: String) {
        stateLock.withLock { pendingRefreshes[requestID] = continuation }
    }

    /// Sends an immediate refresh command over the registered Chrome extension socket and awaits its result.
    public func requestBrowserRefresh(
        profile: String,
        source: ProviderID,
        accountID: String,
        timeoutSeconds: TimeInterval = 22
    ) async -> String {
        let requestID = UUID().uuidString
        guard let fd = activePort(for: profile) else {
            return "offline"
        }

        let command = BridgePushCommand(source: source.rawValue, accountID: accountID, requestID: requestID)
        guard let packet = try? FrameCodec.encodeFrame(command) else {
            return "browser"
        }

        return await withCheckedContinuation { continuation in
            storePendingRefresh(continuation, for: requestID)

            if !FrameCodec.writeAll(fd: fd, data: packet) {
                self.removeProfileIfMatches(profile: profile, fd: fd)
                self.resolveRefresh(requestID: requestID, state: "offline")
                return
            }

            let timeout = max(1, timeoutSeconds)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.resolveRefresh(requestID: requestID, state: "timeout")
            }
        }
    }

    private func resolveRefresh(requestID: String, state: String) {
        stateLock.lock()
        let cont = pendingRefreshes.removeValue(forKey: requestID)
        stateLock.unlock()
        cont?.resume(returning: state)
    }

    private func removeProfileIfMatches(profile: String, fd: Int32) {
        stateLock.lock()
        if activePorts[profile] == fd {
            activePorts.removeValue(forKey: profile)
        }
        stateLock.unlock()
    }

    private func acceptPendingConnections() {
        while true {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                if errno == EINTR { continue }
                break
            }
            _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == geteuid() else {
                Darwin.close(clientFD)
                continue
            }
            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func handleClient(fd: Int32) {
        guard let frame = FrameCodec.readFrame(fd: fd, timeoutMs: 8_000),
              let envelope = try? JSONDecoder().decode(BridgeEnvelope.self, from: frame) else {
            Darwin.close(fd)
            return
        }

        switch envelope.kind {
        case .registerProfile:
            guard let profile = envelope.profile, TBValidation.isAccountID(profile) else {
                Darwin.close(fd)
                return
            }
            registerLongLivedPort(profile: profile, fd: fd)

        case .refreshResult:
            if let reqID = envelope.requestID, let state = envelope.state {
                resolveRefresh(requestID: reqID, state: state)
            }
            if let packet = try? FrameCodec.encodeFrame(BridgeReply.success()) {
                _ = FrameCodec.writeAll(fd: fd, data: packet)
            }
            Darwin.close(fd)

        case .browserMessage:
            let payload = envelope.browser ?? BrowserMessagePayload()
            Task {
                let reply = await self.handlers.onBrowserMessage(payload)
                if let packet = try? FrameCodec.encodeFrame(reply) {
                    _ = FrameCodec.writeAll(fd: fd, data: packet)
                }
                Darwin.close(fd)
            }

        case .claudeStatusLine:
            guard let accountID = envelope.accountID, let snapshot = envelope.snapshot else {
                Darwin.close(fd)
                return
            }
            Task {
                let reply = await self.handlers.onClaudeStatusLine(accountID, snapshot)
                if let packet = try? FrameCodec.encodeFrame(reply) {
                    _ = FrameCodec.writeAll(fd: fd, data: packet)
                }
                Darwin.close(fd)
            }
        }
    }

    private func registerLongLivedPort(profile: String, fd: Int32) {
        stateLock.lock()
        let previous = activePorts.updateValue(fd, forKey: profile)
        stateLock.unlock()
        if let previous, previous != fd {
            Darwin.close(previous)
        }

        // Keep reading until peer disconnects (or sends inline refresh results)
        while true {
            guard let frame = FrameCodec.readFrame(fd: fd, timeoutMs: -1) else {
                break
            }
            if let envelope = try? JSONDecoder().decode(BridgeEnvelope.self, from: frame),
               envelope.kind == .refreshResult,
               let reqID = envelope.requestID,
               let state = envelope.state {
                resolveRefresh(requestID: reqID, state: state)
            }
        }

        removeProfileIfMatches(profile: profile, fd: fd)
        Darwin.close(fd)
    }
}
