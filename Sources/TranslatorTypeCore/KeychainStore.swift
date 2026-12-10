import Foundation
import Security
import TranslatorTypeContracts

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error (\(status))."
    }
}

struct KeychainStore: KeychainStoring {
    var service = "com.translatortype.app"

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func loadAPIKey(for account: String) throws -> String? {
        var attributes = query(account)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = value as? Data, let key = String(data: data, encoding: .utf8)
        else { throw KeychainError(status: errSecDecode) }
        return key
    }

    func saveAPIKey(_ key: String, for account: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try deleteAPIKey(for: account) }
        var attributes = query(account)
        let data = Data(trimmed.utf8)
        attributes[kSecValueData as String] = data
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func deleteAPIKey(for account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

extension KeychainStoring {
    func resolvedAPIKey(for config: OpenAIConfig) throws -> String {
        let baseURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let host = URLComponents(string: baseURL, encodingInvalidCharacters: false)?.host?.lowercased(),
           ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) {
            return try loadAPIKey(for: OpenAIConfig.keychainAccount)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return try requiredAPIKey()
    }

    func requiredAPIKey() throws -> String {
        guard let key = try loadAPIKey(for: OpenAIConfig.keychainAccount)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { throw TranslationError.missingAPIKey }
        return key
    }
}
