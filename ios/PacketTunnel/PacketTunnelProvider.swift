import Foundation
import NetworkExtension

/// The operating system can invoke an extension independently of the app.
/// Refuse before taking routes, DNS, or any packets until an in-process
/// engine has passed tunnel and leak tests on a provisioned device.
final class PacketTunnelProvider: NEPacketTunnelProvider {
  override func startTunnel(
    options: [String: NSObject]?,
    completionHandler: @escaping (Error?) -> Void
  ) {
    completionHandler(NSError(
      domain: "com.vynbox.client.PacketTunnel",
      code: 1,
      userInfo: [NSLocalizedDescriptionKey: "本版未内置已验证的静态代理内核，未接管网络。"]
    ))
  }

  override func stopTunnel(
    with reason: NEProviderStopReason,
    completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }
}
