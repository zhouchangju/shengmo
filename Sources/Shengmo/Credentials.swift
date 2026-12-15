import Foundation
import LocalAuthentication
import Security
import ShengmoCore

enum CredentialService: String, Sendable {
    case bailian = "qwen"
    case volcengine = "doubao"

    init?(_ provider: Provider) {
        switch provider {
        case .qwen, .fun: self = .bailian
        case .doubao: self = .volcengine
        case .apple: return nil
        }
    }

    func readStoredKey(using readAccount: (String) throws -> String?) throws -> String? {
        let shared = try readAccount(rawValue)
        if self == .bailian { return try shared ?? readAccount(Provider.fun.rawValue) }
        return shared
    }
}

enum CredentialAction: Sendable {
    case unlock
    case save(String)
    case remove
}

enum CredentialResult: Sendable {
    case available(String)
    case missing
    case removed
}

struct CredentialStore: Sendable {
    enum Operation: Sendable {
        case restore
        case interactive(CredentialAction)
    }

    private static let queue = DispatchQueue(label: "com.leozhou.Shengmo.keychain")
    private let perform: @Sendable (CredentialService, Operation) throws -> CredentialResult

    init(perform: @escaping @Sendable (CredentialService, Operation) throws -> CredentialResult) {
        self.perform = perform
    }

    func run(_ operation: Operation, for service: CredentialService) async -> Result<CredentialResult, Error> {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: Result { try perform(service, operation) })
            }
        }
    }

    static let system = Self { service, operation in
        switch operation {
        case .restore:
            return try Secrets.readSilently(service).map(CredentialResult.available) ?? .missing
        case .interactive(.unlock):
            return try Secrets.read(service).map(CredentialResult.available) ?? .missing
        case .interactive(.save(let key)):
            return .available(try Secrets.write(service, key: key))
        case .interactive(.remove):
            try Secrets.remove(service)
            return .removed
        }
    }
}

private enum Secrets {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: applicationID,
         kSecAttrAccount as String: account]
    }

    static func read(_ service: CredentialService) throws -> String? {
        try service.readStoredKey { try readAccount($0) }
    }

    static func readSilently(_ service: CredentialService) throws -> String? {
        try withKeychainInteractionDisabled {
            let context = LAContext()
            context.interactionNotAllowed = true
            return try service.readStoredKey { try readAccount($0, context: context) }
        }
    }

    private static func withKeychainInteractionDisabled<T>(_ read: () throws -> T) throws -> T {
        // The file-based login keychain can display a prompt despite the LAContext setting.
        var previous: DarwinBoolean = false
        guard SecKeychainGetUserInteractionAllowed(&previous) == errSecSuccess else {
            throw VoiceError("无法确认钥匙串交互状态。")
        }
        var restored: OSStatus = errSecSuccess
        let result = Result {
            defer { restored = SecKeychainSetUserInteractionAllowed(previous.boolValue) }
            guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else {
                throw VoiceError("无法关闭钥匙串交互。")
            }
            var allowed: DarwinBoolean = true
            guard SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess, !allowed.boolValue else {
                throw VoiceError("无法确认钥匙串已关闭交互。")
            }
            return try read()
        }
        guard restored == errSecSuccess else { throw VoiceError("无法还原钥匙串交互状态。") }
        return try result.get()
    }

    private static func readAccount(_ account: String, context: LAContext? = nil) throws -> String? {
        var attributes = query(account)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        if let context { attributes[kSecUseAuthenticationContext as String] = context }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data,
              let value = String(data: bytes, encoding: .utf8) else {
            throw VoiceError(failure("读取", status: status))
        }
        return value
    }

    static func write(_ service: CredentialService, key: String) throws -> String {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count < 2048, !value.contains(where: \.isWhitespace) else {
            throw VoiceError("请输入有效的 API Key。")
        }
        var attributes = query(service.rawValue)
        let update = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(attributes as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            attributes.merge(update) { _, new in new }
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VoiceError(failure("保存", status: status)) }
        guard try readAccount(service.rawValue) == value else {
            throw VoiceError("未能确认钥匙串中的密钥。请先保留原密钥。")
        }
        return value
    }

    static func remove(_ service: CredentialService) throws {
        if service == .bailian { try removeAccount(Provider.fun.rawValue) }
        try removeAccount(service.rawValue)
    }

    private static func removeAccount(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VoiceError(failure("删除", status: status))
        }
    }

    private static func failure(_ action: String, status: OSStatus) -> String {
        switch status {
        case errSecUserCanceled, errSecAuthFailed:
            "钥匙串授权已取消或未获允许。可在「识别引擎」重试。"
        default:
            "钥匙串\(action)失败（\(status)）。请在「识别引擎」重试。"
        }
    }
}
