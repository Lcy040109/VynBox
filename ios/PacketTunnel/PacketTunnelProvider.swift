import Foundation
import NetworkExtension

/// This extension consumes raw IPv4/IPv6 packets through Apple's public API.
/// The static Go engine owns a bounded gVisor endpoint for this session only.
final class PacketTunnelProvider: NEPacketTunnelProvider {
  private let control = DispatchQueue(label: "com.vynbox.client.tunnel.control")
  private let output = DispatchQueue(label: "com.vynbox.client.tunnel.output")
  private var session: UUID?
  private var inbound: UInt64 = 0
  private var outbound: UInt64 = 0

  private func failure() -> NSError {
    NSError(domain: "com.vynbox.client.PacketTunnel", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "隧道不可用，请从 VynBox 重新连接。"])
  }

  override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
    control.async {
      guard self.session == nil, let config = options?["route"] as? String,
            config.utf8.count <= 524288, !config.utf8.contains(0),
            config.withCString({ VBStart($0) }) == 1 else {
        completionHandler(self.failure())
        return
      }
      let token = UUID()
      self.session = token
      self.inbound = 0
      self.outbound = 0
      self.setTunnelNetworkSettings(self.settings()) { error in
        self.control.async {
          guard token == self.session else { completionHandler(self.failure()); return }
          if let error = error {
            self.shutdown()
            completionHandler(error)
            return
          }
          self.readPackets(token)
          self.output.async { self.sendPackets(token) }
          completionHandler(nil)
        }
      }
    }
  }

  private func settings() -> NEPacketTunnelNetworkSettings {
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.18.0.2")
    let v4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.252"])
    v4.includedRoutes = [NEIPv4Route.default()]
    let v6 = NEIPv6Settings(addresses: ["fd00:76:79::1"], networkPrefixLengths: [126])
    v6.includedRoutes = [NEIPv6Route.default()]
    let dns = NEDNSSettings(servers: ["1.1.1.1"])
    dns.matchDomains = [""]
    settings.ipv4Settings = v4
    settings.ipv6Settings = v6
    settings.dnsSettings = dns
    settings.mtu = 1280
    return settings
  }

  private func readPackets(_ token: UUID) {
    packetFlow.readPackets { packets, _ in
      self.control.async {
        guard self.session == token else { return }
        for packet in packets where packet.count <= 1280 {
          let accepted = packet.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            VBInput(raw.baseAddress, Int32(raw.count))
          }
          if accepted == 1 { self.inbound &+= 1 }
        }
        self.readPackets(token)
      }
    }
  }

  private func sendPackets(_ token: UUID) {
    var bytes = [UInt8](repeating: 0, count: 65535)
    while control.sync(execute: { session == token }) {
      let count = bytes.withUnsafeMutableBytes { VBOutput($0.baseAddress, Int32($0.count)) }
      let keepGoing = control.sync { () -> Bool in
        guard session == token else { return false }
        guard count > 0, bytes[0] >> 4 == 4 || bytes[0] >> 4 == 6 else {
          shutdown()
          cancelTunnelWithError(failure())
          return false
        }
        let family = bytes[0] >> 4 == 6 ? AF_INET6 : AF_INET
        let packet = Data(bytes.prefix(Int(count)))
        guard packetFlow.writePackets([packet], withProtocols: [NSNumber(value: family)]) else {
          shutdown()
          cancelTunnelWithError(failure())
          return false
        }
        outbound &+= 1
        return true
      }
      if !keepGoing { return }
    }
  }

  private func shutdown() {
    if session != nil {
      session = nil
      VBStop()
    }
  }

  override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
    control.async {
      guard messageData == Data("stats".utf8) else { completionHandler?(nil); return }
      completionHandler?(try? JSONSerialization.data(withJSONObject: [
        "inbound": self.inbound, "outbound": self.outbound
      ]))
    }
  }

  override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
    control.async {
      self.shutdown()
      completionHandler()
    }
  }
}
