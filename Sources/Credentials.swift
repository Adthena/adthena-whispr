import Foundation
import Security

enum KeySource: Equatable {
    case loading, missing, keychain, environment, unavailable

    var configured: Bool { self == .keychain || self == .environment }
}

struct OpenAICredential: Sendable {
    let key: String
    let source: KeySource
}

protocol CredentialStorage: Sendable {
    var prefersSavedKey: Bool { get }
    func read() throws -> String?
    func save(_ key: String) throws
    func remove() throws
}

// This locally signed, non-sandboxed Mac app uses the default login keychain.
// The credentials are never written to the bundle, preferences or a project file.
struct LoginKeychain: CredentialStorage {
    // Existing developer setups use their configured key until the user selects a
    // personal key. Preferences contain only this choice, never the credential.
    private let preference = "usePersonalOpenAIKey"
    var prefersSavedKey: Bool { UserDefaults.standard.bool(forKey: preference) }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.adthena.whispr.openai",
         kSecAttrAccount as String: "OpenAI API key"]
    }

    private func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        switch status {
        case errSecUserCanceled: throw VoiceError("Keychain access was cancelled. Click Retry to try again.")
        case errSecAuthFailed, errSecInteractionNotAllowed:
            throw VoiceError("Unlock your login keychain and allow Adthena Whispr access, then try again.")
        default: throw VoiceError("Adthena Whispr couldn’t access your login keychain (\(status)). Try again.")
        }
    }

    func read() throws -> String? {
        var lookup = query
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { throw VoiceError("The saved key could not be read. Replace it in Setup.") }
        UserDefaults.standard.set(true, forKey: preference)
        return key
    }

    func save(_ key: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrLabel as String: "Adthena Whispr — OpenAI API key"
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil))
        } else {
            try check(status)
        }
        UserDefaults.standard.set(true, forKey: preference)
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
        UserDefaults.standard.removeObject(forKey: preference)
    }
}

// Keep potentially blocking Keychain calls off the main thread. A locked or
// denied item must never silently switch to a different billing account.
actor Credentials {
    private let storage: any CredentialStorage
    private let environment: @Sendable () -> String?

    init(storage: any CredentialStorage = LoginKeychain(),
         environment: @escaping @Sendable () -> String? = { Configuration.key }) {
        self.storage = storage
        self.environment = environment
    }

    func load() throws -> OpenAICredential? {
        if !storage.prefersSavedKey, let existing = environment() {
            return OpenAICredential(key: existing, source: .environment)
        }
        if let key = try storage.read() { return OpenAICredential(key: key, source: .keychain) }
        return environment().map { OpenAICredential(key: $0, source: .environment) }
    }

    static func validated(_ input: String) throws -> String {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), key.utf8.count >= 20, key.utf8.count <= 1024,
              key.utf8.allSatisfy({ (33...126).contains($0) }),
              !key.hasPrefix("sk-admin-") else {
            throw VoiceError("Paste the full OpenAI project key starting with sk- without quotes or a variable name.")
        }
        return key
    }

    func testAndSave(_ input: String, test: @Sendable (String) async throws -> Void = LiveStream.testConnection) async throws -> OpenAICredential {
        let key = try Self.validated(input)
        try await test(key)
        try Task.checkCancellation()
        try storage.save(key)
        return OpenAICredential(key: key, source: .keychain)
    }

    func remove() throws -> OpenAICredential? {
        try storage.remove()
        return environment().map { OpenAICredential(key: $0, source: .environment) }
    }
}
