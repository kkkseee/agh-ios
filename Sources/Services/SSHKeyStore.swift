import CryptoKit
import Foundation
import Security

// MARK: - Ключ SSH в Keychain

/// Ed25519-ключ для SSH: генерируется на телефоне, приватная часть живёт только
/// в Keychain, публичную можно скопировать и добавить на роутер одной кнопкой.
@MainActor
final class SSHKeyStore: ObservableObject {
    static let shared = SSHKeyStore()

    @Published private(set) var publicKeyLine: String = ""
    @Published private(set) var hasKey = false

    private let service = "com.fibeo.aghmanager.sshkey"
    private let account = "flint4-ed25519"

    private init() {
        reload()
    }

    private func reload() {
        if let data = load(), data.count == 32,
           let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) {
            publicKeyLine = SSHKeyStore.sshPublicKeyLine(key.publicKey.rawRepresentation)
            hasKey = true
        } else {
            publicKeyLine = ""
            hasKey = false
        }
    }

    @discardableResult
    func generate() -> Bool {
        let key = Curve25519.Signing.PrivateKey()
        guard save(key.rawRepresentation) else { return false }
        reload()
        return true
    }

    func privateKey() -> Curve25519.Signing.PrivateKey? {
        guard let data = load() else { return nil }
        return try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
    }

    func forget() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        hasKey = false
        publicKeyLine = ""
    }

    private func save(_ data: Data) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private func load() -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    /// Формат OpenSSH: base64(string "ssh-ed25519" + string 32 байта ключа)
    static func sshPublicKeyLine(_ raw: Data) -> String {
        var blob = Data()
        func append(_ bytes: Data) {
            var len = UInt32(bytes.count).bigEndian
            withUnsafeBytes(of: &len) { blob.append(contentsOf: $0) }
            blob.append(bytes)
        }
        append(Data("ssh-ed25519".utf8))
        append(raw)
        return "ssh-ed25519 " + blob.base64EncodedString() + " iphone-fibeo"
    }
}
