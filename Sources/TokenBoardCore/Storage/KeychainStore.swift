import Foundation
import Security

public enum KeychainStore {
    private static let service = "app.tokenboard.deepseek"

    private static func baseQuery(accountID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID,
            kSecAttrSynchronizable as String: false
        ]
    }

    public static func save(accountID: String, secret: String) throws {
        guard let data = secret.data(using: .utf8) else {
            throw TBError.message("密钥编码失败。")
        }
        let query = baseQuery(accountID: accountID)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw TBError.message("系统钥匙串未保存密钥（\(status)）。")
        }
    }

    public static func read(accountID: String) -> String {
        var query = baseQuery(accountID: accountID)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return ""
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    public static func remove(accountID: String) {
        SecItemDelete(baseQuery(accountID: accountID) as CFDictionary)
    }
}
