import Foundation
import Darwin

public struct ProcessResult: Sendable {
    public let terminationStatus: Int32
    public let stdout: Data
    public let timedOut: Bool
}

public enum ProcessRunner {
    public static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    public static func findExecutable(_ name: String, extraPaths: [String] = []) -> URL? {
        var candidates = extraPaths
        let home = NSHomeDirectory()
        candidates.append((home as NSString).appendingPathComponent(".local/bin/\(name)"))
        candidates.append("/opt/homebrew/bin/\(name)")
        candidates.append("/usr/local/bin/\(name)")
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for root in pathEnv.split(separator: ":").map(String.init) where root.hasPrefix("/") {
                candidates.append((root as NSString).appendingPathComponent(name))
            }
        }
        let fm = FileManager.default
        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    /// Runs a child process asynchronously with pipe drainage and SIGTERM -> SIGKILL timeout enforcement.
    public static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        currentDirectoryURL: URL? = nil,
        timeoutSeconds: TimeInterval = 12
    ) async throws -> ProcessResult {
        let task = Process()
        task.executableURL = executableURL
        task.arguments = arguments
        task.environment = environment
        if let currentDirectoryURL { task.currentDirectoryURL = currentDirectoryURL }
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice

        let outputPipe = Pipe()
        task.standardOutput = outputPipe

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var data = Data()
            var timedOut = false
            var resumed = false

            func append(_ chunk: Data) {
                lock.lock()
                if data.count < 2 * 1024 * 1024 {
                    data.append(chunk)
                }
                lock.unlock()
            }

            func markTimedOut() {
                lock.lock()
                timedOut = true
                lock.unlock()
            }

            func claimResume() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if resumed { return false }
                resumed = true
                return true
            }

            func snapshot() -> (Data, Bool) {
                lock.lock()
                defer { lock.unlock() }
                return (data, timedOut)
            }
        }

        let collector = Collector()
        let reader = outputPipe.fileHandleForReading
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                collector.append(chunk)
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            task.terminationHandler = { exited in
                reader.readabilityHandler = nil
                let remaining = reader.readDataToEndOfFile()
                if !remaining.isEmpty { collector.append(remaining) }
                try? reader.close()
                guard collector.claimResume() else { return }
                let (data, timedOut) = collector.snapshot()
                continuation.resume(returning: ProcessResult(
                    terminationStatus: exited.terminationStatus,
                    stdout: data,
                    timedOut: timedOut
                ))
            }

            do {
                try task.run()
            } catch {
                reader.readabilityHandler = nil
                try? reader.close()
                if collector.claimResume() {
                    continuation.resume(throwing: error)
                }
                return
            }

            let pid = task.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                guard task.isRunning else { return }
                collector.markTimedOut()
                task.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                    if task.isRunning {
                        kill(pid, SIGKILL)
                    }
                }
            }
        }
    }
}
