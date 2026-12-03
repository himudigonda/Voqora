import Foundation
import Security

nonisolated struct KeychainKey: Hashable, Sendable {
    let rawValue: String

    static let sessionToken = KeychainKey(rawValue: "com.himudigonda.Voqora.session_token")
    static let refreshToken = KeychainKey(rawValue: "com.himudigonda.Voqora.refresh_token")
    static let localAPIKey = KeychainKey(rawValue: "com.himudigonda.Voqora.local_api_key")
    static let audiobookshelfToken = KeychainKey(rawValue: "com.himudigonda.Voqora.audiobookshelf_token")
    static let runtimeValidationKey = KeychainKey(rawValue: "com.himudigonda.Voqora.runtime_validation_key")

    static func llmAPIKey(_ provider: LLMProvider) -> KeychainKey {
        if provider == .google {
            return KeychainKey(rawValue: "com.himudigonda.Voqora.gemini_api_key")
        }
        return KeychainKey(rawValue: "com.himudigonda.Voqora.llm_api_key.\(provider.rawValue)")
    }

    static var allCases: [KeychainKey] {
        [.sessionToken, .refreshToken, .localAPIKey, .audiobookshelfToken, .runtimeValidationKey] + LLMProvider.allCases.map(llmAPIKey)
    }
}

nonisolated enum KeychainService {
    private static func baseQuery(_ key: KeychainKey, service: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key.rawValue,
        ]
        if let service {
            query[kSecAttrService as String] = service
        }
        return query
    }

    @discardableResult
    static func set(_ value: String, for key: KeychainKey, service: String? = nil) -> Bool {
        let query = baseQuery(key, service: service)
        let data = Data(value.utf8)
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard updated == errSecItemNotFound else { return updated == errSecSuccess }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: KeychainKey, service: String? = nil) -> String? {
        guard readsEnabled else { return nil }
        var query = baseQuery(key, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static var readsEnabled: Bool {
        #if DEBUG
            ProcessInfo.processInfo.environment["VOQORA_SNAPSHOT_DIR"]?.isEmpty ?? true
        #else
            true
        #endif
    }

    @discardableResult
    static func delete(_ key: KeychainKey, service: String? = nil) -> Bool {
        let status = SecItemDelete(baseQuery(key, service: service) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    static func has(_ key: KeychainKey, service: String? = nil) -> Bool {
        var query = baseQuery(key, service: service)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}
