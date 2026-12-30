import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/providers/app.dart';
import 'package:bett_box/views/dashboard/widgets/vynbox_exit_ip_card.dart';
import 'package:bett_box/views/diagnostics/node_quality_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FixedViewSize extends ViewSize {
  @override
  Size build() => const Size(900, 700);
}

void main() {
  group('OneIpProfile parsing & honesty invariants', () {
    test('classifies native vs broadcast IP strictly from countryCode and registered_country_code', () {
      final nativeProfile = OneIpProfile.fromProfileJson({
        'ip': '1.1.1.1',
        'country': 'Australia',
        'countryCode': 'au',
        'registered_country_code': 'au',
        'asn': 13335,
        'isp': 'Cloudflare, Inc.',
        'asn_kind': 'cdn',
        'is_datacenter': true,
        'risk': {'score': 10},
        'purity': {'score': 100},
        'trust_score': 100,
      });
      expect(nativeProfile.broadcastKind, IpBroadcastKind.nativeIp);
      expect(nativeProfile.networkClass, IpNetworkClass.cdn);
      expect(nativeProfile.isStaticIsp, isFalse);
      expect(nativeProfile.riskLevel, DiagnosticRiskLevel.low);

      final broadcastProfile = OneIpProfile.fromProfileJson({
        'ip': '203.0.113.10',
        'country': 'Japan',
        'countryCode': 'jp',
        'registered_country_code': 'us',
        'isResidential': true,
        'asn_kind': 'isp',
        'network_type': 'isp',
        'risk': {'score': 35},
      });
      expect(broadcastProfile.broadcastKind, IpBroadcastKind.broadcastIp);
      expect(broadcastProfile.networkClass, IpNetworkClass.residential);
      expect(broadcastProfile.isStaticIsp, isTrue);
      expect(broadcastProfile.riskLevel, DiagnosticRiskLevel.medium);

      final unknownProfile = OneIpProfile.fromProfileJson({
        'ip': '198.51.100.5',
        'countryCode': 'sg',
      });
      expect(unknownProfile.broadcastKind, IpBroadcastKind.unknown);
      expect(unknownProfile.networkClass, IpNetworkClass.unknown);
      expect(unknownProfile.isStaticIsp, isNull);
      expect(unknownProfile.riskScore, isNull);
      expect(unknownProfile.riskLevel, DiagnosticRiskLevel.unknown);
    });

    test('masks IPv4 and IPv6 addresses and validates custom service URLs', () {
      expect(maskIpAddress('172.64.217.73'), '172.64.*.*');
      expect(maskIpAddress('2001:db8:85a3::8a2e:370:7334'), '2001:db8:****:****');
      expect(
        normalizeDiagnosticsBaseUrl('https://ip.040130.xyz/'),
        'https://ip.040130.xyz',
      );
      expect(
        normalizeDiagnosticsBaseUrl('https://diag.example.com:8443/sub/'),
        'https://diag.example.com:8443/sub',
      );
      expect(
        normalizeDiagnosticsBaseUrl('javascript:alert(1)'),
        defaultDiagnosticsServiceUrl,
      );
      expect(
        normalizeDiagnosticsBaseUrl(''),
        defaultDiagnosticsServiceUrl,
      );
    });

    test('DiagnosticsSettings defaults to privacy-first (no background polling)', () {
      const defaults = DiagnosticsSettings();
      expect(defaults.serviceBaseUrl, defaultDiagnosticsServiceUrl);
      expect(defaults.privacyNoticeAccepted, isFalse);
      expect(defaults.autoPeriodicCheck, isFalse);
      expect(defaults.maskSensitiveIp, isFalse);
    });
  });

  group('Five-core diagnostics adapter & chain path builder', () {
    test('reports honest capabilities across all 5 cores', () {
      for (final core in CoreKind.values) {
        final cap = CoreDiagnosticsCapability.forCore(core);
        expect(cap.supportsLocalDirect, isTrue);
        expect(cap.supportsCurrentProxy, isTrue);
        expect(cap.supportsChainFinalExitProbe, isTrue);
      }
      expect(
        CoreDiagnosticsCapability.forCore(CoreKind.mihomo).supportsIsolatedNodeProbe,
        isTrue,
      );
      expect(
        CoreDiagnosticsCapability.forCore(CoreKind.mihomoSmart).supportsIsolatedNodeProbe,
        isTrue,
      );
      expect(
        CoreDiagnosticsCapability.forCore(CoreKind.concord).supportsIsolatedNodeProbe,
        isFalse,
      );
      expect(
        CoreDiagnosticsCapability.forCore(CoreKind.singBox).supportsIsolatedNodeProbe,
        isFalse,
      );
      expect(
        CoreDiagnosticsCapability.forCore(CoreKind.xray).supportsIsolatedNodeProbe,
        isFalse,
      );
    });

    test('standalone cores never silently probe an unselected node', () async {
      final lease = await CoreDiagnosticsAdapter.acquireRoute(
        activeCore: CoreKind.concord,
        coreRunning: true,
        mixedPort: 7890,
        mode: DiagnosticRouteMode.specificNode,
        targetNodeName: 'US-Static-ISP',
        activeOutboundNodeName: 'HK-Relay',
      );
      expect(lease.supported, isFalse);
      expect(lease.unsupportedReason, contains('Concord'));
      await lease.dispose();

      // Active outbound node on Concord IS honestly supported via mixedPort
      final activeLease = await CoreDiagnosticsAdapter.acquireRoute(
        activeCore: CoreKind.concord,
        coreRunning: true,
        mixedPort: 7890,
        mode: DiagnosticRouteMode.specificNode,
        targetNodeName: 'HK-Relay',
        activeOutboundNodeName: 'HK-Relay',
      );
      expect(activeLease.supported, isTrue);
      expect(activeLease.proxyDirective, 'PROXY 127.0.0.1:7890');
      await activeLease.dispose();

      // Direct mode works even when core is stopped
      final directLease = await CoreDiagnosticsAdapter.acquireRoute(
        activeCore: CoreKind.concord,
        coreRunning: false,
        mixedPort: 7890,
        mode: DiagnosticRouteMode.localDirect,
      );
      expect(directLease.supported, isTrue);
      expect(directLease.proxyDirective, 'DIRECT');
      await directLease.dispose();
    });

    test('buildConfiguredChain orders relay -> landing and marks intermediate hops configured-only', () {
      const yaml = '''
proxies:
  - name: "HK-Relay"
    type: vless
    server: 198.51.100.1
    port: 443
  - name: "US-Static-ISP"
    type: socks5
    server: 203.0.113.88
    port: 1080
    dialer-proxy: "HK-Relay"
''';
      final hops = CoreDiagnosticsAdapter.buildConfiguredChain(
        landingNodeName: 'US-Static-ISP',
        profileYaml: yaml,
      );
      expect(hops.length, 4);
      expect(hops[0].role, '本地网络');
      expect(hops[1].role, '前置中转节点');
      expect(hops[1].name, 'HK-Relay');
      expect(hops[1].isConfiguredPathOnly, isTrue);
      expect(hops[2].role, '最终落地节点');
      expect(hops[2].name, 'US-Static-ISP');
      expect(hops[2].protocol, 'SOCKS5');
      expect(hops[2].isConfiguredPathOnly, isFalse);
      expect(hops[3].role, '目标网站');
    });
  });

  group('Network Diagnostics widgets', () {
    testWidgets('VynBoxExitIpCard renders cleanly with core, node and controls', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [viewSizeProvider.overrideWith(_FixedViewSize.new)],
          child: const MaterialApp(
            locale: Locale('zh', 'CN'),
            home: Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: VynBoxExitIpCard(
                  activeCore: CoreKind.concord,
                  activeNodeName: 'US-Static-ISP',
                  nodeDelayMs: 128,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Concord'), findsOneWidget);
      expect(find.textContaining('US-Static-ISP'), findsOneWidget);
      expect(find.textContaining('128ms'), findsOneWidget);
    });

    testWidgets('ChainProxyPathCard distinguishes configured hops from verified landing IP', (tester) async {
      final report = ChainProxyInspectionReport(
        activeCore: CoreKind.concord,
        checkedAt: DateTime.now(),
        hops: const [
          ChainHopNode(role: '本地网络', name: '本机设备', isConfiguredPathOnly: false),
          ChainHopNode(
            role: '前置中转节点',
            name: 'HK-Relay',
            protocol: 'VLESS',
            isConfiguredPathOnly: true,
          ),
          ChainHopNode(
            role: '最终落地节点',
            name: 'US-Static-ISP',
            protocol: 'SOCKS5',
            isConfiguredPathOnly: false,
            verifiedExitIp: '203.0.113.88',
            countryCode: 'US',
            isp: 'Residential ISP',
            latencyMs: 142,
          ),
          ChainHopNode(role: '目标网站', name: 'ip.040130.xyz', isConfiguredPathOnly: false),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [viewSizeProvider.overrideWith(_FixedViewSize.new)],
          child: MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ChainProxyPathCard(report: report, maskIp: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('配置路径'), findsOneWidget);
      expect(find.textContaining('203.0.*.*'), findsOneWidget);
      expect(find.textContaining('203.0.113.88'), findsNothing);
    });
  });
}
