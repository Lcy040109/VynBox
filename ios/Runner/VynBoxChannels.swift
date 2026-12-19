import CryptoKit
import Flutter
import Foundation
import Security

/// This channel accepts only opaque bytes. Key material stays in the app's
/// Keychain access group and never crosses the Flutter or extension boundary.
enum VynBoxChannels {
  private static let vault = ResourceVault()
  private static let queue = DispatchQueue(label: "com.vynbox.client.vault")
  static let unavailable = "本版未内置已验证的静态代理内核。"

  static func register(_ messenger: FlutterBinaryMessenger) {
    let storage = FlutterMethodChannel(name: "vynbox/resource-vault", binaryMessenger: messenger)
    storage.setMethodCallHandler { call, reply in
      guard call.method == "seal" || call.method == "open" else {
        reply(FlutterMethodNotImplemented)
        return
      }
      guard let bytes = call.arguments as? FlutterStandardTypedData else {
        reply(FlutterError(code: "vault_input", message: "资源格式无效。", details: nil))
        return
      }
      let seal = call.method == "seal"
      let input = bytes.data
      queue.async {
        do {
          let data = try vault.transform(input, seal: seal)
          DispatchQueue.main.async { reply(FlutterStandardTypedData(bytes: data)) }
        } catch {
          DispatchQueue.main.async {
            reply(FlutterError(code: "vault_error", message: "请解锁设备并检查资源库完整性。", details: nil))
          }
        }
      }
    }
    let network = FlutterMethodChannel(name: "vynbox/network-extension", binaryMessenger: messenger)
    network.setMethodCallHandler { call, reply in
      switch call.method {
      case "status":
        reply(["available": false, "reason": unavailable, "status": "unavailable"] as [String: Any])
      case "start", "stop":
        reply(FlutterError(code: "extension_unavailable", message: unavailable, details: nil))
      default:
        reply(FlutterMethodNotImplemented)
      }
    }
  }
}

struct ResourceVault {
  private let lookup: [String: Any]
  private let context = Data("vynbox-vault-1:ios".utf8)
  private enum Failure: Error { case inaccessible }

  init(account: String = "resources-v1") {
    lookup = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.vynbox.client.resource-vault",
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: false
    ]
  }

  func transform(_ input: Data, seal: Bool) throws -> Data {
    let key = try loadKey(create: seal)
    if seal {
      let box = try AES.GCM.seal(input, using: key, authenticating: context)
      guard let combined = box.combined else { throw Failure.inaccessible }
      return combined
    }
    let box = try AES.GCM.SealedBox(combined: input)
    return try AES.GCM.open(box, using: key, authenticating: context)
  }

  private func loadKey(create: Bool) throws -> SymmetricKey {
    var query = lookup
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var value: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &value)
    if status == errSecSuccess, let data = value as? Data, data.count == 32 {
      return SymmetricKey(data: data)
    }
    // Never replace a missing or inaccessible key while opening existing data.
    guard create, status == errSecItemNotFound else { throw Failure.inaccessible }
    let key = SymmetricKey(size: .bits256)
    var attributes = lookup
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    let stored = SecItemAdd(attributes as CFDictionary, nil)
    if stored == errSecDuplicateItem { return try loadKey(create: false) }
    guard stored == errSecSuccess else { throw Failure.inaccessible }
    return key
  }
}
