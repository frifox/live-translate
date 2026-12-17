import Foundation
import Security

/// The user's API keys for the cloud engines, one a company: kept in the
/// login Keychain, given only to the worker that asks that company.
public enum APIKeys {
    private static func query(_ company: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.frifox.livetranslate.apikey",
            kSecAttrAccount as String: company,
        ]
    }

    /// The key itself. Reading it may make macOS ask to allow the Keychain
    /// access, so it is read only to load the translator.
    public static func key(_ company: String) -> String? {
        var item: CFTypeRef?
        var query = query(company)
        query[kSecReturnData as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The saved key's hint ("…k3Qz"), or nil for none. Only the item's
    /// attributes are read, so macOS doesn't ask for Keychain access.
    public static func savedHint(_ company: String) -> String? {
        var item: CFTypeRef?
        var query = query(company)
        query[kSecReturnAttributes as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let attributes = item as? [String: Any] else { return nil }
        return (attributes[kSecAttrGeneric as String] as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? "…"
    }

    public static func save(_ key: String, for company: String, name: String) throws {
        remove(company)
        var item = query(company)
        item[kSecAttrLabel as String] = "Live Translate: \(name) API key"
        item[kSecAttrGeneric as String] = Data(hint(key).utf8)
        item[kSecValueData as String] = Data(key.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
    }

    public static func remove(_ company: String) { SecItemDelete(query(company) as CFDictionary) }

    /// What is pasted, without the spaces and line breaks around it; nil if
    /// it can't be a key: one beginning with `prefix`, if its company says.
    public static func cleaned(_ pasted: String, prefix: String? = "sk-") -> String? {
        let key = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard prefix.map(key.hasPrefix) ?? true, key.count >= 20, !key.contains(where: \.isWhitespace) else { return nil }
        return key
    }

    /// "…k3Qz": enough to recognize it, not enough to use it.
    public static func hint(_ key: String) -> String { "…\(key.suffix(4))" }

    public enum KeyError: LocalizedError {
        case keychain(OSStatus)
        public var errorDescription: String? {
            switch self { case .keychain(let status): "Could not save it in the Keychain (\(status))" }
        }
    }
}
