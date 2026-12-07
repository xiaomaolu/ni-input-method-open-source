import Foundation
import Security
import LocalAuthentication
import AIIMEAI

enum AIIMEKeychain {
    private static let service = "com.bluuemp.inputmethod.aiime.ai"
    private static let aiAccount = "provider-api-key"
    private static let jevAccount = "jev-typesafe-api-key"
    private static let twelveDataAccount = "twelve-data-api-key"
    static let credentialsDidLoad = Notification.Name("com.bluuemp.ni.credentialsDidLoad")
    private static let inputCache = AICredentialCache(loader: { profileID in
        // Background reads never show Keychain authorization UI or migrate data.
        do {
            let value = try read(account: aiProfileAccount(profileID), allowInteraction: false)
            if !value.isEmpty || profileID != AIIMEPreferences.migratedAIProfileID { return value }
            return try read(account: aiAccount, allowInteraction: false)
        } catch { return nil }
    }, didLoad: {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: credentialsDidLoad, object: nil)
        }
    })

    static func inputAPIKey(profileID: UUID) throws -> String {
        observeCredentialChangesIfNeeded()
        guard let value = inputCache.value(for: profileID) else {
            throw KeychainError.credentialNotReady
        }
        return value
    }

    private static let credentialsChanged = Notification.Name("com.bluuemp.ni.credentialsChanged")
    private static let processToken = UUID().uuidString
    // NotificationCenter retains this process-lifetime observer. Publish only
    // its initialization marker, not a non-Sendable Objective-C token.
    private static let credentialChangeObserver: Void = {
        _ = DistributedNotificationCenter.default().addObserver(
            forName: credentialsChanged, object: nil, queue: .main
        ) { notification in
            guard notification.object as? String != processToken else { return }
            inputCache.invalidateAll()
            marketInputCache.invalidateAll()
            jevInputCache.invalidateAll()
        }
    }()

    private static func observeCredentialChangesIfNeeded() {
        // Isolated component diagnostics must not interact with the installed IME.
        guard Bundle.main.bundleIdentifier == "com.bluuemp.inputmethod.aiime" else { return }
        _ = credentialChangeObserver
    }

    private static func notifyCredentialChanges() {
        guard Bundle.main.bundleIdentifier == "com.bluuemp.inputmethod.aiime" else { return }
        // No account IDs, credentials or editor text cross this notification.
        DistributedNotificationCenter.default().postNotificationName(
            credentialsChanged, object: processToken, userInfo: nil, deliverImmediately: true
        )
    }

    static func invalidateInputCredentials() {
        inputCache.invalidateAll()
        notifyCredentialChanges()
    }

    private static let marketCredentialID = UUID()
    private static let jevCredentialID = UUID()
    private static let jevInputCache = AICredentialCache(loader: { _ in
        try? read(account: jevAccount, allowInteraction: false)
    })
    private static let marketInputCache = AICredentialCache(loader: { _ in
        try? read(account: twelveDataAccount, allowInteraction: false)
    })

    static func inputMarketAPIKeyWhenReady() async throws -> String {
        observeCredentialChangesIfNeeded()
        guard let value = try await marketInputCache.valueWhenReady(for: marketCredentialID) else {
            throw KeychainError.credentialNotReady
        }
        return value
    }

    static func inputAPIKeyWhenReady(profileID: UUID) async throws -> String {
        observeCredentialChangesIfNeeded()
        guard let value = try await inputCache.valueWhenReady(for: profileID) else {
            throw KeychainError.credentialNotReady
        }
        return value
    }

    static func inputJevAPIKeyWhenReady() async throws -> String {
        observeCredentialChangesIfNeeded()
        guard let value = try await jevInputCache.valueWhenReady(for: jevCredentialID),
              !value.isEmpty else {
            throw KeychainError.credentialNotReady
        }
        return value
    }

    static func readJevAPIKey() throws -> String {
        let value = try read(account: jevAccount)
        jevInputCache.store(value, for: jevCredentialID)
        return value
    }

    static func saveJevAPIKey(_ value: String) throws {
        try save(value, account: jevAccount)
        jevInputCache.store(value.trimmingCharacters(in: .whitespacesAndNewlines), for: jevCredentialID)
        notifyCredentialChanges()
    }

    enum KeychainError: LocalizedError {
        case unexpectedStatus(OSStatus)
        case invalidData
        case credentialNotReady

        var errorDescription: String? {
            switch self {
            case let .unexpectedStatus(status):
                SecCopyErrorMessageString(status, nil) as String?
                    ?? "钥匙串错误（\(status)）"
            case .invalidData:
                "钥匙串中的 API Key 无法读取"
            case .credentialNotReady:
                "AI 凭据正在准备或需要授权；可在设置中展开服务并保存 Key。普通输入不受影响。"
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
        let value = try readStoredAPIKey(profileID: profileID)
        inputCache.store(value, for: profileID)
        return value
    }

    private static func readStoredAPIKey(profileID: UUID) throws -> String {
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
        inputCache.store(value.trimmingCharacters(in: .whitespacesAndNewlines), for: profileID)
        notifyCredentialChanges()
    }

    static func deleteAPIKey(profileID: UUID) throws {
        try saveAPIKey("", profileID: profileID)
    }

    static func readTwelveDataAPIKey() throws -> String {
        let value = try read(account: twelveDataAccount)
        marketInputCache.store(value, for: marketCredentialID)
        return value
    }

    static func saveTwelveDataAPIKey(_ value: String) throws {
        try save(value, account: twelveDataAccount)
        marketInputCache.store(value.trimmingCharacters(in: .whitespacesAndNewlines), for: marketCredentialID)
        notifyCredentialChanges()
    }

    private static func aiProfileAccount(_ profileID: UUID) -> String {
        "provider-api-key.\(profileID.uuidString.lowercased())"
    }

    private static func read(account: String, allowInteraction: Bool = true) throws -> String {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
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
