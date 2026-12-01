import Foundation
import CommonCrypto

public enum DataDirectory {
    public static func rootURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["TOKEN_BOARD_DATA_DIR"],
           !override.isEmpty, override.hasPrefix("/") {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Token Board", isDirectory: true)
    }

    public static func scopedDirectory(_ component: String, accountID: String) throws -> URL {
        guard TBValidation.isAccountID(accountID) else {
            throw TBError.message("账号标识无效。")
        }
        return rootURL()
            .appendingPathComponent(component, isDirectory: true)
            .appendingPathComponent(accountID, isDirectory: true)
    }

    public static var accountsFileURL: URL {
        rootURL().appendingPathComponent("accounts.json", isDirectory: false)
    }

    public static var notificationsFileURL: URL {
        rootURL().appendingPathComponent("notifications.json", isDirectory: false)
    }

    /// Uses a deterministic short path under /tmp derived from rootURL() so sockaddr_un.sun_path (104 bytes)
    /// is never exceeded even with deep user directories or temporary test directories.
    public static var bridgeSocketURL: URL {
        let canonical = rootURL().standardizedFileURL.path
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        if let data = canonical.data(using: .utf8) {
            data.withUnsafeBytes { raw in
                _ = CC_SHA256(raw.baseAddress, CC_LONG(raw.count), &digest)
            }
        }
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: "/tmp/tokenboard-\(hex).sock", isDirectory: false)
    }

    public static var offlineInboxURL: URL {
        rootURL().appendingPathComponent("pending-incoming.json", isDirectory: false)
    }

    public static func snapshotFileURL(accountID: String) throws -> URL {
        try scopedDirectory("Snapshots", accountID: accountID)
            .appendingPathComponent("snapshot.json", isDirectory: false)
    }

    public static func legacyIncomingFileURL(accountID: String, source: String) throws -> URL {
        try scopedDirectory("Incoming", accountID: accountID)
            .appendingPathComponent("\(source).json", isDirectory: false)
    }

    public static func ensureDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    public static func writeJSON<T: Encodable>(_ payload: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(payload)
        try ensureDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: [.atomic])
    }

    public static func writeRawJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try ensureDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: [.atomic])
    }

    public static func readData(from url: URL, maxBytes: UInt64 = 4 * 1024 * 1024) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize,
              size >= 0,
              UInt64(size) <= maxBytes else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    public static func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = readData(from: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public static func readDictionary(from url: URL) -> [String: Any] {
        guard let data = readData(from: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }
}
