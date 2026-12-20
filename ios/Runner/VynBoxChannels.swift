import CryptoKit
import Flutter
import Foundation
import Security
import NetworkExtension

/// This channel accepts only opaque bytes. Key material stays in the app's
/// Keychain access group and never crosses the Flutter or extension boundary.
enum VynBoxChannels {
  private static let vault = ResourceVault()
  private static let queue = DispatchQueue(label: "com.vynbox.client.vault")
  private static let vpn = LocalTunnel()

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
      if call.method == "parse" {
        guard let args = call.arguments as? [String: Any], let text = args["text"] as? String,
              text.utf8.count <= 524288, !text.utf8.contains(0) else {
          reply(FlutterError(code: "bad_links", message: "链接无效或过长。", details: nil))
          return
        }
        queue.async {
          let parsed = text.withCString { VBParse($0) }
          let json = parsed.map { String(cString: $0) }
          if let ptr = parsed { free(ptr) }
          DispatchQueue.main.async { reply(json) }
        }
        return
      }
      if call.method == "validate" {
        guard let args = call.arguments as? [String: Any], let config = args["config"] as? String,
              config.utf8.count <= 524288, !config.utf8.contains(0) else {
          reply(false)
          return
        }
        queue.async {
          let valid = config.withCString { VBCheck($0) } == 1
          DispatchQueue.main.async { reply(valid) }
        }
        return
      }
      if call.method == "probe" {
        guard let args = call.arguments as? [String: Any], let route = args["config"] as? String,
              route.utf8.count <= 524288, !route.utf8.contains(0) else {
          reply(FlutterError(code: "bad_path", message: "请选择有效节点。", details: nil))
          return
        }
        DispatchQueue.global(qos: .utility).async {
          let elapsed = route.withCString { VBProbe($0) }
          DispatchQueue.main.async {
            if elapsed > 0 {
              reply(Int(elapsed))
            } else {
              reply(FlutterError(code: "probe_failed", message: "未能通过所选路径完成检测。", details: nil))
            }
          }
        }
        return
      }
      vpn.handle(call, reply)
    }
  }
}

/// Only this app's extension may be controlled. Node secrets travel in the
/// per-start options, never in persistent preferences or a shared file.
private final class LocalTunnel {
  private var changing = false
  private var manager: NETunnelProviderManager?
  private let identifier = "com.vynbox.client.PacketTunnel"

  func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    guard ["status", "start", "stop"].contains(call.method) else {
      reply(FlutterMethodNotImplemented)
      return
    }
    guard !changing else {
      reply(FlutterError(code: "busy", message: "VPN 正在切换，请稍后重试。", details: nil))
      return
    }
    changing = true
    let done: FlutterResult = { value in
      self.changing = false
      reply(value)
    }
    NETunnelProviderManager.loadAllFromPreferences { managers, error in
      guard error == nil else {
        if call.method == "status" {
          done(["available": false, "status": "unavailable"] as [String: Any])
        } else { done(self.failure()) }
        return
      }
      let existing = managers?.first {
        ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == self.identifier
      }
      self.manager = existing
      if call.method == "status" {
        done(["available": true, "status": self.state(existing)] as [String: Any])
      } else if call.method == "stop" {
        existing?.connection.stopVPNTunnel()
        done(nil)
      } else {
        self.start(existing, call.arguments, done)
      }
    }
  }

  private func state(_ item: NETunnelProviderManager?) -> String {
    switch item?.connection.status {
    case .connected: return "connected"
    case .connecting, .reasserting: return "connecting"
    case .disconnecting: return "disconnecting"
    default: return "disconnected"
    }
  }

  private func failure() -> FlutterError {
    FlutterError(code: "vpn_unavailable", message: "无法使用 VPN，请检查主应用和扩展的签名、权限与系统授权。", details: nil)
  }

  private func start(_ existing: NETunnelProviderManager?, _ arguments: Any?, _ done: @escaping FlutterResult) {
    guard state(existing) == "disconnected",
          let args = arguments as? [String: Any], let config = args["config"] as? String,
          config.utf8.count <= 524288, !config.utf8.contains(0),
          config.withCString({ VBCheck($0) }) == 1 else {
      done(FlutterError(code: "vpn_preflight", message: "请先断开 VPN，并检查节点格式、证书校验与前置代理。", details: nil))
      return
    }
    let item = existing ?? NETunnelProviderManager()
    let settings = NETunnelProviderProtocol()
    settings.providerBundleIdentifier = identifier
    settings.serverAddress = "VynBox"
    settings.disconnectOnSleep = false
    item.protocolConfiguration = settings
    item.localizedDescription = "VynBox"
    item.isEnabled = true
    manager = item
    item.saveToPreferences { error in
      guard error == nil else { done(self.failure()); return }
      item.loadFromPreferences { error in
        guard error == nil else { done(self.failure()); return }
        do {
          try item.connection.startVPNTunnel(options: ["route": config as NSString])
          done(nil)
        } catch { done(self.failure()) }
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
