import 'dart:convert';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/tailscale/tailscale_config.dart';
import 'package:bett_box/features/tailscale/tailscale_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VynBoxTailscaleConfig 5-core compatibility & safety', () {
    const sampleSecret = 'tskey-auth-k1234567890CNTRL-secretXYZ9999';

    test('reports honest compatibility across all 5 cores (Xray unsupported)', () {
      expect(
        VynBoxTailscaleConfig.compatibilityFor(CoreKind.concord).mode,
        TailscaleCoreSupportMode.concordMesh,
      );
      expect(
        VynBoxTailscaleConfig.compatibilityFor(CoreKind.mihomo).mode,
        TailscaleCoreSupportMode.mihomoOverlayNode,
      );
      expect(
        VynBoxTailscaleConfig.compatibilityFor(CoreKind.mihomoSmart).mode,
        TailscaleCoreSupportMode.mihomoOverlayNode,
      );
      expect(
        VynBoxTailscaleConfig.compatibilityFor(CoreKind.singBox).mode,
        TailscaleCoreSupportMode.singBoxEndpoint,
      );
      final xray = VynBoxTailscaleConfig.compatibilityFor(CoreKind.xray);
      expect(xray.supported, isFalse);
      expect(xray.mode, TailscaleCoreSupportMode.unsupported);
    });

    test('validates hostname and Headscale control_url schemes strictly', () {
      const badHost = VynBoxTailscaleConfig(hostname: '-bad host!');
      expect(badHost.isValid, isFalse);

      const badUrl = VynBoxTailscaleConfig(controlUrl: 'ftp://headscale.local');
      expect(badUrl.isValid, isFalse);

      const goodHeadscale = VynBoxTailscaleConfig(
        enabled: true,
        hostname: 'vynbox-node-01',
        controlUrl: 'https://headscale.example.com',
        authKey: sampleSecret,
      );
      expect(goodHeadscale.isValid, isTrue);
    });

    test('never leaks raw authKey in public map or default preview snippets', () {
      const cfg = VynBoxTailscaleConfig(
        enabled: true,
        hostname: 'vynbox-home',
        authKey: sampleSecret,
        controlUrl: 'https://headscale.example.com',
        exitNode: '100.64.0.1',
        exitNodeAllowLanAccess: true,
      );

      final safeMapJson = jsonEncode(cfg.toSafePublicMap());
      expect(safeMapJson, isNot(contains(sampleSecret)));
      expect(cfg.toSafePublicMap()['authKeyConfigured'], isTrue);

      for (final core in CoreKind.values) {
        final preview = cfg.previewSnippetFor(core);
        expect(preview, isNot(contains(sampleSecret)));
      }
    });

    test('generates valid sing-box endpoint + MagicDNS JSON', () {
      const cfg = VynBoxTailscaleConfig(
        enabled: true,
        hostname: 'vynbox-sb',
        controlUrl: 'https://hs.example.org',
        magicDns: true,
      );
      final decoded = jsonDecode(cfg.toSingBoxEndpointJson()) as Map<String, dynamic>;
      final endpoints = (decoded['endpoints'] as List).cast<Map<String, dynamic>>();
      final dns = decoded['dns'] as Map<String, dynamic>;
      final dnsServers = (dns['servers'] as List).cast<Map<String, dynamic>>();
      expect(endpoints.length, 1);
      expect(endpoints.first['type'], 'tailscale');
      expect(endpoints.first['control_url'], 'https://hs.example.org');
      expect(dnsServers.first['type'], 'tailscale');
    });

    test('ConcordAdapter.prepareRuntimeYaml promotes type: tailscale to mesh.tailscale', () {
      const rawYaml = '''
mixed-port: 7890
proxies:
  - name: Tailscale
    type: tailscale
    hostname: vynbox-concord
    control-url: https://headscale.example.com
    accept-routes: true
  - name: HK-01
    type: socks5
    server: 1.2.3.4
    port: 1080
proxy-groups:
  - name: Proxy
    type: select
    proxies:
      - HK-01
rules:
  - MATCH,Proxy
''';
      final result = ConcordAdapter.prepareRuntimeYaml(rawYaml);
      expect(result.success, isTrue);
      expect(result.outputContent, contains('mesh:'));
      expect(result.outputContent, contains('tailscale:'));
      expect(result.outputContent, contains('vynbox-concord'));
      expect(result.outputContent, contains('https://headscale.example.com'));
      // Regular proxies remain intact.
      expect(result.translatedNodes, contains('HK-01'));
      expect(result.translatedNodes, isNot(contains('Tailscale')));
    });

    test('parses real tailscale status --json CLI snapshot accurately', () {
      const cliOutput = '''
{
  "BackendState": "Running",
  "AuthURL": "",
  "CurrentTailnet": { "Name": "example.ts.net" },
  "Self": {
    "HostName": "vynbox-win",
    "TailscaleIPs": ["100.64.0.10", "fd7a:115c:a1e0::10"]
  },
  "Peer": {
    "nodekey:abc": {
      "HostName": "router-tr3000",
      "TailscaleIPs": ["100.64.0.1"],
      "Online": true,
      "CurAddr": "192.168.1.1:41641",
      "Relay": "hkg"
    },
    "nodekey:def": {
      "HostName": "nas-box",
      "TailscaleIPs": ["100.64.0.2"],
      "Online": false,
      "CurAddr": "",
      "Relay": "sin"
    }
  }
}
''';
      final snap = TailscaleLiveSnapshot.tryParseCliJson(cliOutput);
      expect(snap, isNotNull);
      expect(snap!.source, TailscaleLiveSource.localDaemonCli);
      expect(snap.phase, OverlayPhase.connected);
      expect(snap.networkName, 'example.ts.net');
      expect(snap.ips, contains('100.64.0.10'));
      expect(snap.peers.length, 2);
      expect(snap.peers.where((p) => p.online).length, 1);
      expect(snap.peers.firstWhere((p) => p.name == 'router-tr3000').direct, isTrue);
    });
  });
}
