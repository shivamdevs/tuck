import CryptoKit
import Foundation
import Security

/// Supplies the key that seals secret clips.
public protocol VaultKeyProvider: Sendable {
    func key() throws -> SymmetricKey
}

public enum VaultError: Error, LocalizedError {
    case keychain(OSStatus)
    case corrupt

    public var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let msg = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return "Keychain: \(msg)"
        case .corrupt:
            return "The secret could not be decrypted."
        }
    }
}

/// Keeps a random 256-bit key in the login keychain, readable on this Mac only.
/// The key never leaves the keychain except into this process's memory.
public struct KeychainKeyProvider: VaultKeyProvider {
    public let service: String
    public let account: String

    public init(service: String = "io.github.shivamdevs.tuck.vault", account: String = "secret-clips") {
        self.service = service
        self.account = account
    }

    public func key() throws -> SymmetricKey {
        if let existing = try read() { return SymmetricKey(data: existing) }
        let fresh = SymmetricKey(size: .bits256)
        let data = fresh.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Tuck secret clips",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem, let again = try read() { return SymmetricKey(data: again) }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        return fresh
    }

    private func read() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        return out as? Data
    }
}

/// A fixed key, for tests.
public struct StaticKeyProvider: VaultKeyProvider {
    let data: Data
    public init(_ key: SymmetricKey = SymmetricKey(size: .bits256)) { data = key.withUnsafeBytes { Data($0) } }
    public func key() throws -> SymmetricKey { SymmetricKey(data: data) }
}

/// AES-GCM sealing for secret clips. Touch ID is checked by the caller before
/// `open`; the vault itself only does the cryptography.
public final class Vault: @unchecked Sendable {
    private let provider: VaultKeyProvider
    private var cached: SymmetricKey?
    private let lock = NSLock()

    public init(provider: VaultKeyProvider = KeychainKeyProvider()) {
        self.provider = provider
    }

    private func key() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let k = try provider.key()
        cached = k
        return k
    }

    public func seal(_ value: String) throws -> Data {
        let box = try AES.GCM.seal(Data(value.utf8), using: key())
        guard let combined = box.combined else { throw VaultError.corrupt }
        return combined
    }

    /// A keyed hash of `value`, for spotting duplicate secrets without
    /// storing anything an attacker could brute-force offline.
    public func mac(_ value: String) throws -> String {
        let macKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: try key(), info: Data("tuck-dedupe".utf8), outputByteCount: 32)
        let code = HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: macKey)
        return Data(code).map { String(format: "%02x", $0) }.joined()
    }

    public func open(_ sealed: Data) throws -> String {
        let box = try AES.GCM.SealedBox(combined: sealed)
        let data = try AES.GCM.open(box, using: key())
        guard let s = String(data: data, encoding: .utf8) else { throw VaultError.corrupt }
        return s
    }
}
