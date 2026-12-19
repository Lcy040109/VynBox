import CryptoKit
import Foundation
import Security

/// Keep the vault key local to this app and Mac. Absence while reading must
/// never create a replacement key or overwrite an inaccessible resource file.
final class ResourceVault {
    private let queue = DispatchQueue(label: "com.vynbox.client.resource-vault")
    private enum VaultError: Error { case unavailable }

    func transform(_ input: Data, seal: Bool, completion: @escaping (Data?) -> Void) {
        queue.async {
            let output = try? self.process(input, seal: seal)
            DispatchQueue.main.async { completion(output) }
        }
    }

    private func process(_ input: Data, seal: Bool) throws -> Data {
        let key = try loadKey(create: seal)
        return try Self.transform(input, seal: seal, key: key)
    }

    static func transform(_ input: Data, seal: Bool, key: SymmetricKey) throws -> Data {
        let context = Data("vynbox/resource-vault/macos/1".utf8)
        if seal {
            let sealed = try AES.GCM.seal(input, using: key, authenticating: context)
            guard let data = sealed.combined else { throw VaultError.unavailable }
            return data
        }
        let box = try AES.GCM.SealedBox(combined: input)
        return try AES.GCM.open(box, using: key, authenticating: context)
    }

    private func loadKey(create: Bool) throws -> SymmetricKey {
        guard let bundle = Bundle.main.bundleIdentifier else { throw VaultError.unavailable }
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundle + ".resource-vault",
            kSecAttrAccount as String: "storage-key-v1",
            kSecUseDataProtectionKeychain as String: true,
        ]
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard create, status == errSecItemNotFound else { throw VaultError.unavailable }

        let key = SymmetricKey(size: .bits256)
        var record = identity
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        record[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(record as CFDictionary, nil)
        if added == errSecDuplicateItem { return try loadKey(create: false) }
        guard added == errSecSuccess else { throw VaultError.unavailable }
        return key
    }
}
