import Foundation
import Security

/// 앱 전용 Keychain 항목 (일반 암호). 값은 절대 로그나 화면에 출력하지 않습니다.
public struct KeychainItem: Sendable {
    public static let geminiKey = KeychainItem(service: "app.maju.Maju.gemini", account: "gemini-api-key")
    /// 이전 이름 '마루' 때의 항목. `LegacyMigration` 이 처음 실행할 때 `geminiKey` 로 옮깁니다.
    public static let legacyGeminiKey = KeychainItem(service: "app.maru.Maru.gemini", account: "gemini-api-key")

    public let service: String
    public let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    public enum Failure: LocalizedError, Equatable {
        case status(OSStatus)
        case empty

        public var errorDescription: String? {
            switch self {
            case .empty: L("빈 키는 저장할 수 없습니다.", "Cannot save an empty key.")
            case .status(let s): L("Keychain 오류 (\(s))", "Keychain error (\(s))")
            }
        }
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func read() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    public var exists: Bool {
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public func save(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.empty }
        let data = Data(trimmed.utf8)
        // 기존 항목을 갱신하지 않고 지운 뒤 새로 추가합니다.
        // 다른 프로세스가 같은 이름의 항목을 미리 만들어 둔 경우에도 현재 앱만 신뢰하는 기본 ACL로 저장합니다.
        try delete()
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = L("Maju – Gemini API 키", "Maju – Gemini API Key")
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    public func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.status(status) }
    }
}
