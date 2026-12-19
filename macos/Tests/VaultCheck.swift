import CryptoKit
import Foundation

/// Exercise the production envelope in CI without touching the runner's keychain.
@main
struct VaultCheck {
    static func main() throws {
        let key = SymmetricKey(size: .bits256)
        let bytes = Data(UUID().uuidString.utf8)
        let first = try ResourceVault.transform(bytes, seal: true, key: key)
        let second = try ResourceVault.transform(bytes, seal: true, key: key)
        precondition(first != second)
        let plain = try ResourceVault.transform(first, seal: false, key: key)
        precondition(plain == bytes)
        var changed = first
        changed[changed.startIndex] ^= 1
        let invalid = try? ResourceVault.transform(changed, seal: false, key: key)
        precondition(invalid == nil)
        let otherKey = SymmetricKey(size: .bits256)
        let wrong = try? ResourceVault.transform(first, seal: false, key: otherKey)
        precondition(wrong == nil)
    }
}
