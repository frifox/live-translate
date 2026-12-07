import Foundation
import Security

/// The user's Hugging Face access token: optional, for faster model downloads
/// and higher limits. Kept in the login Keychain, sent only to Hugging Face.
public enum HuggingFace {
    public static let joinPage = URL(string: "https://huggingface.co/join")!
    /// The new-token page, set to a read-only token.
    public static let newTokenPage = URL(string: "https://huggingface.co/settings/tokens/new?tokenType=read")!

    private static let service = "com.frifox.livetranslate.huggingface"
    private static let account = "token"

    public static var token: String? {
        var item: CFTypeRef?
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func save(_ token: String) throws {
        remove()
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Live Translate: Hugging Face token",
            kSecValueData as String: Data(token.utf8),
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw TokenError.keychain(status) }
    }

    public static func remove() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ] as CFDictionary)
    }

    /// What is pasted, cleaned: spaces and line breaks around it dropped.
    /// Hugging Face tokens start with "hf_".
    public static func cleaned(_ pasted: String) -> String? {
        let token = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix("hf_"), token.count >= 20, !token.contains(where: \.isWhitespace) else { return nil }
        return token
    }

    /// "hf_…k3Qz": enough to recognize it, not enough to use it.
    public static func hint(_ token: String) -> String { "hf_…\(token.suffix(4))" }

    /// The account the token belongs to, asking Hugging Face.
    public static func owner(of token: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://huggingface.co/api/whoami-v2")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TokenError.rejected(status) }
        struct Who: Decodable { let name: String }
        return try JSONDecoder().decode(Who.self, from: data).name
    }

    public enum TokenError: LocalizedError {
        case keychain(OSStatus)
        case rejected(Int)

        public var errorDescription: String? {
            switch self {
            case .keychain(let status): "Could not save it in the Keychain (\(status))"
            case .rejected(401): "Hugging Face doesn't accept this token: check it was copied whole, or make a new one"
            case .rejected(let status): "Hugging Face answered \(status): try again later"
            }
        }
    }
}
