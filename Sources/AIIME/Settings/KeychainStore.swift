import Foundation
import Security

enum AIIMEKeychain {
    private static let service = "com.bluuemp.inputmethod.aiime.ai"
    private static let aiAccount = "provider-api-key"
    private static let twelveDataAccount = "twelve-data-api-key"

    enum KeychainError: LocalizedError {
        case unexpectedStatus(OSStatus)
        case invalidData

        var errorDescription: String? {
            switch self {
            case let .unexpectedStatus(status):
                SecCopyErrorMessageString(status, nil) as String?
                    ?? "钥匙串错误（\(status)）"
            case .invalidData:
                "钥匙串中的 API Key 无法读取"
            }
        }
    }

    static func readAPIKey() throws -> String {
        try readAPIKey(profileID: AIIMEPreferences.activeAIServiceProfileID)
    }

    static func saveAPIKey(_ value: String) throws {
        try saveAPIKey(
            value,
            profileID: AIIMEPreferences.activeAIServiceProfileID
        )
    }

    static func readAPIKey(profileID: UUID) throws -> String {
        let account = aiProfileAccount(profileID)
        let storedValue = try read(account: account)
        guard
            storedValue.isEmpty,
            profileID == AIIMEPreferences.migratedAIProfileID
        else {
            return storedValue
        }

        let legacyValue = try read(account: aiAccount)
        if !legacyValue.isEmpty {
            try save(legacyValue, account: account)
            // Once copied, remove the legacy singleton so deleting the new
            // profile key can never make an old credential reappear.
            try? save("", account: aiAccount)
        }
        return legacyValue
    }

    static func saveAPIKey(_ value: String, profileID: UUID) throws {
        try save(value, account: aiProfileAccount(profileID))
        if profileID == AIIMEPreferences.migratedAIProfileID {
            try? save("", account: aiAccount)
        }
    }

    static func deleteAPIKey(profileID: UUID) throws {
        try save("", account: aiProfileAccount(profileID))
    }

    static func readTwelveDataAPIKey() throws -> String {
        try read(account: twelveDataAccount)
    }

    static func saveTwelveDataAPIKey(_ value: String) throws {
        try save(value, account: twelveDataAccount)
    }

    private static func aiProfileAccount(_ profileID: UUID) -> String {
        "provider-api-key.\(profileID.uuidString.lowercased())"
    }

    private static func read(account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return ""
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard
            let data = result as? Data,
            let value = String(data: data, encoding: .utf8)
        else {
            throw KeychainError.invalidData
        }
        return value
    }

    private static func save(_ value: String, account: String) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty {
            let status = SecItemDelete(baseQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.unexpectedStatus(status)
            }
            return
        }

        let data = Data(normalized.utf8)
        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }
}
