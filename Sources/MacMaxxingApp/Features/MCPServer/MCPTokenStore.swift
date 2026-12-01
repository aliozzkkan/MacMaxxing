import Foundation
import Security

/// Where the bearer token lives. The app uses the Keychain; tests use memory.
protocol MCPTokenStoring: Sendable {
    func load() -> String?
    @discardableResult func save(_ token: String) -> Bool
}

enum MCPToken {
    /// 32 random bytes, base64url without padding (43 characters).
    static func generate() -> String? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Generic password item: service `io.appnor.MacMaxxing.mcp-server`, account `bearer-token`.
struct MCPKeychainTokenStore: MCPTokenStoring {
    var service = "io.appnor.MacMaxxing.mcp-server"
    var account = "bearer-token"

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ token: String) -> Bool {
        let data = Data(token.utf8)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

final class MCPMemoryTokenStore: MCPTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    init(token: String? = nil) { self.token = token }

    func load() -> String? { lock.lock(); defer { lock.unlock() }; return token }

    func save(_ token: String) -> Bool { lock.lock(); self.token = token; lock.unlock(); return true }
}
