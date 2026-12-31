import CryptoKit
import Foundation
import HindolaEngine
import Security

/// A random key kept in the login Keychain, which other apps can't read
/// without the user's say-so. It signs the crash record, so another program
/// can't hand Hindola a forged one to move windows with, and it turns window
/// titles into fingerprints, so Hindola's files never hold readable titles.
enum LocalKey {
    private static let service = "app.hindola.local-key", account = "hindola"

    static let key: SymmetricKey = {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        let fresh = SymmetricKey(size: .bits256)
        let data = fresh.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: account, kSecAttrLabel as String: "Hindola local key",
                                  kSecValueData as String: data]
        SecItemDelete(add as CFDictionary)
        SecItemAdd(add as CFDictionary, nil)
        return fresh
    }()

    /// A title's fingerprint: equal titles match, but the title can't be read back.
    static func fingerprint(_ title: String) -> String {
        guard !title.isEmpty else { return "" }
        let mac = HMAC<SHA256>.authenticationCode(for: Data(title.utf8), using: key)
        return Data(mac).prefix(16).base64EncodedString()
    }

    private struct Signed: Codable {
        var records: Data
        var mac: Data
    }

    /// The crash record, signed.
    static func seal(_ frames: [OriginalFrame]) -> Data? {
        guard let records = try? JSONEncoder().encode(frames) else { return nil }
        let mac = Data(HMAC<SHA256>.authenticationCode(for: records, using: key))
        return try? JSONEncoder().encode(Signed(records: records, mac: mac))
    }

    /// The crash record, only if Hindola signed it.
    static func open(_ data: Data) -> [OriginalFrame]? {
        guard let signed = try? JSONDecoder().decode(Signed.self, from: data),
              HMAC<SHA256>.isValidAuthenticationCode(signed.mac, authenticating: signed.records, using: key) else { return nil }
        return try? JSONDecoder().decode([OriginalFrame].self, from: signed.records)
    }
}
