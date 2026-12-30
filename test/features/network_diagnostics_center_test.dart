import 'dart:convert';
import 'dart:io';

import 'package:bett_box/common/constant.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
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

class _StubHomeExitNotifier extends HomeExitCardNotifier {
  final HomeExitCardState initial;
  _StubHomeExitNotifier(this.initial);

  @override
  HomeExitCardState build() => initial;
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
      expect(nativeProfile.purityScore, 100);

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
      expect(unknownProfile.purityScore, isNull);
      expect(unknownProfile.riskLevel, DiagnosticRiskLevel.unknown);
    });

    test('Rule 9: strict 1:1 IP binding rejects mismatched profile JSON', () {
      final base = OneIpProfile(
        ip: '198.51.100.42',
        country: 'China',
        countryCode: 'CN',
        isp: 'Local Broadband',
        checkedAt: DateTime(2026, 12, 30),
      );
      final mismatched = OneIpProfile.fromProfileJson({
        'ip': '203.0.113.99',
        'country': 'United States',
        'countryCode': 'US',
        'risk': {'score': 5},
        'purity': {'score': 98},
      }, base: base);
      expect(mismatched.ip, '198.51.100.42');
      expect(mismatched.countryCode, 'CN');
      expect(mismatched.riskScore, isNull);
      expect(mismatched.purityScore, isNull);

      final matched = OneIpProfile.fromProfileJson({
        'ip': '198.51.100.42',
        'country': 'China',
        'countryCode': 'CN',
        'risk': {'score': 18},
        'purity': {'score': 91},
      }, base: base);
      expect(matched.ip, '198.51.100.42');
      expect(matched.riskScore, 18);
      expect(matched.purityScore, 91);
    });

    test('isPublicRoutableIp & parseCloudflareTraceEcho validate real public IPs without filtering public ASNs', () {
      expect(isPublicRoutableIp('64.81.38.83'), isTrue);
      expect(isPublicRoutableIp('36.213.203.232'), isTrue);
      // Never blocklist public Cloudflare IPs (e.g. legitimate WARP exits)
      expect(isPublicRoutableIp('104.28.1.1'), isTrue);
      expect(isPublicRoutableIp('2606:4700:4700::1111'), isTrue);
      // Reject private / loopback / CGNAT / doc ranges
      expect(isPublicRoutableIp('127.0.0.1'), isFalse);
      expect(isPublicRoutableIp('10.0.0.1'), isFalse);
      expect(isPublicRoutableIp('172.16.0.1'), isFalse);
      expect(isPublicRoutableIp('192.168.1.1'), isFalse);
      expect(isPublicRoutableIp('100.64.0.1'), isFalse);
      expect(isPublicRoutableIp('169.254.1.1'), isFalse);
      expect(isPublicRoutableIp('::1'), isFalse);
      expect(isPublicRoutableIp('2001:db8::1'), isFalse);

      final parsed = parseCloudflareTraceEcho(
        'fl=445f277\nh=ip.040130.xyz\nip=64.81.38.83\ncolo=LAX\nloc=US\n',
      );
      expect(parsed, isNotNull);
      expect(parsed!.ip, '64.81.38.83');
      expect(parsed.countryCode, 'US');
      expect(parsed.colo, 'LAX');
    });

    test('Regression: prefers Cloudflare edge trace IP (64.81.38.83) over reverse-proxy /api/me IP (172.64.217.73)', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var meCalled = false;
      String? requestedProfilePath;
      server.listen((req) async {
        if (req.uri.path == '/cdn-cgi/trace') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.text
            ..write('fl=445f277\nh=ip.040130.xyz\nip=64.81.38.83\ncolo=LAX\nloc=US\n');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/me') {
          meCalled = true;
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'ip': '172.64.217.73',
              'isp': 'Cloudflare, Inc.',
              'asn': 13335,
            }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/ip/profile/64.81.38.83') {
          requestedProfilePath = req.uri.path;
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'ip': '64.81.38.83',
              'country': 'United States',
              'countryCode': 'us',
              'registered_country_code': 'us',
              'region': 'California',
              'city': 'Los Angeles',
              'isp': 'GTT Communications Inc.',
              'asn': 3257,
              'asn_kind': 'transit',
              'network_type': 'unknown',
              'risk': {'score': 0},
              'purity': {'score': null},
              'trust_score': 100,
            }));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = prevOverrides;
      });

      final client = OneIpDiagnosticsClient();
      final result = await client.fetchCurrentExit(
        baseUrl: 'http://127.0.0.1:${server.port}',
        proxyDirective: 'DIRECT',
        coreKind: CoreKind.concord,
        routeMode: DiagnosticRouteMode.currentProxy,
        routeLabel: 'Concord · US',
        includeDualStack: false,
        forceRefresh: true,
      );
      expect(meCalled, isFalse);
      expect(requestedProfilePath, '/api/ip/profile/64.81.38.83');
      expect(result.ip, '64.81.38.83');
      expect(result.asn, 3257);
      expect(result.isp, 'GTT Communications Inc.');
      expect(result.broadcastKind, IpBroadcastKind.nativeIp);
      expect(result.networkClass, IpNetworkClass.business);
      expect(result.riskScore, 0);
      expect(result.purityScore, isNull);
    });

    test('Custom non-Cloudflare server without /cdn-cgi/trace uses /api/me cleanly', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/cdn-cgi/trace') {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/me') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ip': '8.8.8.8', 'country_code': 'US'}));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/ip/profile/8.8.8.8') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'ip': '8.8.8.8',
              'country': 'United States',
              'countryCode': 'US',
              'registered_country_code': 'US',
              'isp': 'Google LLC',
              'asn': 15169,
              'is_public_service': true,
              'risk': {'score': 5},
              'purity': {'score': 96},
            }));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = prevOverrides;
      });

      final client = OneIpDiagnosticsClient();
      final result = await client.fetchCurrentExit(
        baseUrl: 'http://127.0.0.1:${server.port}',
        proxyDirective: 'DIRECT',
        coreKind: CoreKind.mihomo,
        routeMode: DiagnosticRouteMode.localDirect,
        routeLabel: '本地直连',
        includeDualStack: false,
        forceRefresh: true,
      );
      expect(result.ip, '8.8.8.8');
      expect(result.asn, 15169);
      expect(result.isp, 'Google LLC');
      expect(result.purityScore, 96);
    });

    test('selectConsensusPublicIp picks consensus across independent echoes and ignores private IPs', () {
      final consensus = selectConsensusPublicIp(const [
        IpEchoObservation(ip: '127.0.0.1', sourceName: 'loopback', priority: 0),
        IpEchoObservation(ip: '172.70.206.29', sourceName: 'broken-origin', priority: 0),
        IpEchoObservation(ip: '64.81.38.83', countryCode: 'US', sourceName: 'cdn-cgi/trace', priority: 0),
        IpEchoObservation(ip: '64.81.38.83', sourceName: 'api4.ipbot.net', priority: 1),
        IpEchoObservation(ip: '64.81.38.83', sourceName: 'api.ip.sb', priority: 2),
      ]);
      expect(consensus, isNotNull);
      expect(consensus!.ip, '64.81.38.83');
      expect(consensus.countryCode, 'US');
      expect(consensus.agreedCount, 3);
      expect(consensus.totalValidCount, 4);
    });

    test('DualEgressComparison reports 代理未启用 when only direct exit exists (never 出口相同)', () {
      final direct = OneIpProfile(
        ip: '36.213.203.232',
        countryCode: 'CN',
        checkedAt: DateTime(2026, 12, 30),
      );
      final proxy = OneIpProfile(
        ip: '64.81.38.83',
        countryCode: 'US',
        checkedAt: DateTime(2026, 12, 30),
      );
      final proxyOff = DualEgressComparison(
        directExit: direct,
        proxyExit: null,
        proxyEnabled: false,
        proxyError: '代理未启用',
        checkedAt: DateTime(2026, 12, 30),
      );
      expect(proxyOff.isSplitExit, isFalse);
      expect(proxyOff.conclusionLabel(isZh: true), '代理未启用');

      final split = DualEgressComparison(
        directExit: direct,
        proxyExit: proxy,
        proxyEnabled: true,
        checkedAt: DateTime(2026, 12, 30),
      );
      expect(split.isSplitExit, isTrue);
      expect(split.conclusionLabel(isZh: true), contains('已隔离'));

      final same = DualEgressComparison(
        directExit: direct,
        proxyExit: direct,
        proxyEnabled: true,
        checkedAt: DateTime(2026, 12, 30),
      );
      expect(same.isSplitExit, isFalse);
      expect(same.conclusionLabel(isZh: true), contains('出口相同'));
    });

    test('All-platform & 5-core local-direct VPN/TUN isolation fails closed when bypass is unavailable', () async {
      for (final core in CoreKind.values) {
        // Android with active VPN -> native physical network / VpnService.protect() bypass
        final androidVpn = await CoreDiagnosticsAdapter.acquireRoute(
          activeCore: core,
          coreRunning: true,
          mixedPort: 7890,
          mode: DiagnosticRouteMode.localDirect,
          isTunOrVpnActive: true,
          isAndroidOverride: true,
          isIOSOverride: false,
          isMacOSOverride: false,
          isLinuxOverride: false,
          isWindowsOverride: false,
        );
        expect(androidVpn.supported, isTrue);
        expect(
          androidVpn.directTransport,
          DiagnosticDirectTransport.androidPhysicalBypass,
        );
        await androidVpn.dispose();

        // Windows System Proxy mode (TUN OFF) -> standard DIRECT bypasses system proxy
        final winSysProxy = await CoreDiagnosticsAdapter.acquireRoute(
          activeCore: core,
          coreRunning: true,
          mixedPort: 7890,
          mode: DiagnosticRouteMode.localDirect,
          isTunOrVpnActive: false,
          isAndroidOverride: false,
          isIOSOverride: false,
          isMacOSOverride: false,
          isLinuxOverride: false,
          isWindowsOverride: true,
        );
        expect(winSysProxy.supported, isTrue);
        expect(
          winSysProxy.directTransport,
          DiagnosticDirectTransport.standardDirect,
        );
        await winSysProxy.dispose();

        // iOS with active VPN -> fails closed explicitly (never returns VPN IP as direct)
        final iosVpn = await CoreDiagnosticsAdapter.acquireRoute(
          activeCore: core,
          coreRunning: true,
          mixedPort: 7890,
          mode: DiagnosticRouteMode.localDirect,
          isTunOrVpnActive: true,
          isAndroidOverride: false,
          isIOSOverride: true,
          isMacOSOverride: false,
          isLinuxOverride: false,
          isWindowsOverride: false,
        );
        expect(iosVpn.supported, isFalse);
        expect(iosVpn.unsupportedReason, contains('iOS'));
        await iosVpn.dispose();
      }

      // Windows TUN ON + standalone Concord/sing-box/Xray -> fails closed explicitly
      for (final core in const [CoreKind.concord, CoreKind.singBox, CoreKind.xray]) {
        final winTun = await CoreDiagnosticsAdapter.acquireRoute(
          activeCore: core,
          coreRunning: true,
          mixedPort: 7890,
          mode: DiagnosticRouteMode.localDirect,
          isTunOrVpnActive: true,
          isAndroidOverride: false,
          isIOSOverride: false,
          isMacOSOverride: false,
          isLinuxOverride: false,
          isWindowsOverride: true,
        );
        expect(winTun.supported, isFalse);
        expect(winTun.unsupportedReason, contains('TUN'));
        await winTun.dispose();

        // macOS TUN ON + physical en0 -> kernel --interface en0 bypass
        final macTun = await CoreDiagnosticsAdapter.acquireRoute(
          activeCore: core,
          coreRunning: true,
          mixedPort: 7890,
          mode: DiagnosticRouteMode.localDirect,
          isTunOrVpnActive: true,
          isAndroidOverride: false,
          isIOSOverride: false,
          isMacOSOverride: true,
          isLinuxOverride: false,
          isWindowsOverride: false,
          posixInterfaceLookup: () async => 'en0',
        );
        expect(macTun.supported, isTrue);
        expect(
          macTun.directTransport,
          DiagnosticDirectTransport.posixPhysicalInterface,
        );
        expect(macTun.physicalInterfaceName, 'en0');
        await macTun.dispose();
      }
    });

    test('masks IPv4 and IPv6 addresses and validates custom / VynIP service URLs', () {
      expect(maskIpAddress('172.64.217.73'), '172.64.*.*');
      expect(maskIpAddress('2001:db8:85a3::8a2e:370:7334'), '2001:db8:****:****');
      expect(
        normalizeDiagnosticsBaseUrl('https://ip.040130.xyz/'),
        'https://ip.040130.xyz',
      );
      expect(
        normalizeDiagnosticsBaseUrl('https://vynip.example.com:8443/sub/'),
        'https://vynip.example.com:8443/sub',
      );
      expect(
        normalizeDiagnosticsBaseUrl('javascript:alert(1)'),
        defaultDiagnosticsServiceUrl,
      );
      expect(
        normalizeDiagnosticsBaseUrl(''),
        defaultDiagnosticsServiceUrl,
      );

      const defaultSettings = DiagnosticsSettings();
      expect(defaultSettings.servicePreset, DiagnosticsServicePreset.defaultOneIp);
      final vynIpSettings = defaultSettings.copyWith(
        serviceBaseUrl: 'https://vynip.vynbox.dev',
      );
      expect(vynIpSettings.servicePreset, DiagnosticsServicePreset.vynIpCustom);
    });

    test('DiagnosticsSettings defaults to privacy-first (no background polling)', () {
      const defaults = DiagnosticsSettings();
      expect(defaults.serviceBaseUrl, defaultDiagnosticsServiceUrl);
      expect(defaults.privacyNoticeAccepted, isFalse);
      expect(defaults.autoPeriodicCheck, isFalse);
      expect(defaults.maskSensitiveIp, isFalse);
    });
  });

  group('Home Actual Public Egress IP rules (Rules 1-10)', () {
    test('Rules 1, 2, 3, 4, 10: decideHomeEgressPlan across all 5 cores', () {
      for (final core in CoreKind.values) {
        // Rule 1 & 2: proxy NOT running (even if a node is selected) -> local DIRECT only
        final stopped = decideHomeEgressPlan(
          isProxyRunning: false,
          isCoreBusy: false,
          outboundMode: Mode.rule,
          activeCore: core,
          activeNodeName: 'US-Static-ISP',
          isIOS: false,
        );
        expect(stopped.targetMode, DiagnosticRouteMode.localDirect);
        expect(stopped.shouldWait, isFalse);
        expect(stopped.requiresProxyPortVerification, isFalse);

        // Rule 4: core switching busy -> wait until switch succeeds
        final switching = decideHomeEgressPlan(
          isProxyRunning: true,
          isCoreBusy: true,
          outboundMode: Mode.rule,
          activeCore: core,
          activeNodeName: 'US-Static-ISP',
          isIOS: false,
        );
        expect(switching.shouldWait, isTrue);

        // Direct mode while running -> still local DIRECT
        final directMode = decideHomeEgressPlan(
          isProxyRunning: true,
          isCoreBusy: false,
          outboundMode: Mode.direct,
          activeCore: core,
          activeNodeName: 'US-Static-ISP',
          isIOS: false,
        );
        expect(directMode.targetMode, DiagnosticRouteMode.localDirect);
        expect(directMode.requiresProxyPortVerification, isFalse);

        // Rule 3: proxy running in rule/global mode -> verify real proxy socket + egress
        final runningDesktop = decideHomeEgressPlan(
          isProxyRunning: true,
          isCoreBusy: false,
          outboundMode: Mode.rule,
          activeCore: core,
          activeNodeName: 'US-Static-ISP',
          isIOS: false,
        );
        expect(runningDesktop.targetMode, DiagnosticRouteMode.currentProxy);
        expect(runningDesktop.shouldWait, isFalse);
        expect(runningDesktop.requiresProxyPortVerification, isTrue);

        // iOS uses system PacketTunnel VPN rather than localhost mixedPort
        final runningIos = decideHomeEgressPlan(
          isProxyRunning: true,
          isCoreBusy: false,
          outboundMode: Mode.global,
          activeCore: core,
          activeNodeName: 'US-Static-ISP',
          isIOS: true,
        );
        expect(runningIos.targetMode, DiagnosticRouteMode.currentProxy);
        expect(runningIos.requiresProxyPortVerification, isFalse);
      }
    });

    test('Rule 5: detectChainRelayLeakWarning flags relay IP but accepts final landing IP', () {
      const hops = [
        ChainHopNode(role: '本地网络', name: '本机设备', isConfiguredPathOnly: false),
        ChainHopNode(
          role: '前置中转节点',
          name: 'HK-Relay',
          protocol: 'VLESS',
          server: '198.51.100.1',
          isConfiguredPathOnly: true,
        ),
        ChainHopNode(
          role: '最终落地节点',
          name: 'US-Static-ISP',
          protocol: 'SOCKS5',
          server: '203.0.113.88',
          isConfiguredPathOnly: false,
        ),
        ChainHopNode(role: '目标网站', name: 'ip.040130.xyz', isConfiguredPathOnly: false),
      ];

      final leaked = detectChainRelayLeakWarning(
        detectedExitIp: '198.51.100.1',
        chainHops: hops,
      );
      expect(leaked, isNotNull);
      expect(leaked, contains('HK-Relay'));

      final landed = detectChainRelayLeakWarning(
        detectedExitIp: '203.0.113.88',
        chainHops: hops,
      );
      expect(landed, isNull);
    });

    test('Isolation invariant: manual node quality cache never mutates home actual egress', () {
      final localProfile = OneIpProfile(
        ip: '114.114.114.114',
        country: 'China',
        countryCode: 'CN',
        isp: 'China Telecom',
        purityScore: 86,
        riskScore: 14,
        checkedAt: DateTime(2026, 12, 30),
      );
      final manualNodeProfile = OneIpProfile(
        ip: '203.0.113.88',
        country: 'United States',
        countryCode: 'US',
        isp: 'Residential ISP',
        purityScore: 95,
        riskScore: 6,
        checkedAt: DateTime(2026, 12, 30),
      );
      final container = ProviderContainer(
        overrides: [
          homeExitCardProvider.overrideWith(
            () => _StubHomeExitNotifier(
              HomeExitCardState(
                actualMode: ActualEgressMode.localDirect,
                profile: localProfile,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(nodeQualityCacheProvider.notifier).put(
        NodeQualityReport(
          nodeName: 'US-Static-ISP',
          nodeType: 'socks5',
          activeCore: CoreKind.mihomo,
          routeMode: DiagnosticRouteMode.specificNode,
          checkedAt: DateTime.now(),
          profile: manualNodeProfile,
        ),
      );

      final homeAfter = container.read(homeExitCardProvider);
      expect(homeAfter.actualMode, ActualEgressMode.localDirect);
      expect(homeAfter.profile?.ip, '114.114.114.114');
      expect(homeAfter.verifiedNodeName, isNull);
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
    testWidgets('Rule 2: disconnected VynBoxExitIpCard shows local IP and NEVER shows selected node as active exit', (tester) async {
      final localProfile = OneIpProfile(
        ip: '114.114.114.114',
        country: 'China',
        countryCode: 'CN',
        city: 'Shanghai',
        isp: 'China Telecom',
        asn: 4134,
        networkClass: IpNetworkClass.residential,
        purityScore: 88,
        riskScore: 12,
        latencyMs: 36,
        checkedAt: DateTime(2026, 12, 30),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            viewSizeProvider.overrideWith(_FixedViewSize.new),
            homeExitCardProvider.overrideWith(
              () => _StubHomeExitNotifier(
                HomeExitCardState(
                  actualMode: ActualEgressMode.localDirect,
                  profile: localProfile,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(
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
      expect(find.text('本地网络实际出口'), findsOneWidget);
      expect(find.text('实际路径: 本地网络直连'), findsOneWidget);
      expect(find.text('114.114.114.114'), findsOneWidget);
      expect(find.text('纯净度 88'), findsOneWidget);
      expect(find.textContaining('风险 12'), findsOneWidget);
      expect(find.textContaining('US-Static-ISP'), findsNothing);
      expect(find.textContaining('128ms'), findsNothing);
    });

    testWidgets('Rules 3 & 5: verified proxy VynBoxExitIpCard shows core, verified node, purity, risk and landing IP', (tester) async {
      final proxyProfile = OneIpProfile(
        ip: '203.0.113.88',
        country: 'United States',
        countryCode: 'US',
        city: 'Los Angeles',
        isp: 'Residential ISP',
        asn: 64500,
        networkClass: IpNetworkClass.residential,
        purityScore: 95,
        riskScore: 8,
        latencyMs: 118,
        checkedAt: DateTime(2026, 12, 30),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            viewSizeProvider.overrideWith(_FixedViewSize.new),
            homeExitCardProvider.overrideWith(
              () => _StubHomeExitNotifier(
                HomeExitCardState(
                  actualMode: ActualEgressMode.verifiedProxy,
                  profile: proxyProfile,
                  verifiedCoreName: 'Concord',
                  verifiedNodeName: 'US-Static-ISP',
                  activeChain: [
                    ChainHopNode(role: '本地网络', name: '本机', isConfiguredPathOnly: false),
                    ChainHopNode(role: '前置中转节点', name: 'HK-Relay', isConfiguredPathOnly: true),
                    ChainHopNode(role: '最终落地节点', name: 'US-Static-ISP', isConfiguredPathOnly: false),
                    ChainHopNode(role: '目标网站', name: 'ip.040130.xyz', isConfiguredPathOnly: false),
                  ],
                ),
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(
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
      expect(find.text('代理实际出口（已验证）'), findsOneWidget);
      expect(find.text('内核: Concord'), findsOneWidget);
      expect(find.text('实际节点: US-Static-ISP'), findsOneWidget);
      expect(find.text('纯净度 95'), findsOneWidget);
      expect(find.text('最终落地: 203.0.113.88'), findsOneWidget);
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

    test('Network Diagnostics Center links to VynIP while About keeps VynBox website across all platforms', () {
      expect(vynipWebsiteUrl, 'https://ip.040130.xyz/');
      expect(officialWebsiteUrl, 'https://lcy040109.github.io/VynBox/');

      final diagView = File('lib/views/network_diagnostics.dart').readAsStringSync();
      expect(diagView, contains("label: const Text('VynIP 官网')"));
      expect(diagView, contains('Icons.language_rounded'));
      expect(diagView, contains('globalState.openUrl(vynipWebsiteUrl)'));
      expect(diagView, isNot(contains('VynBox 官网')));
      expect(diagView, isNot(contains('officialWebsiteUrl')));

      final aboutView = File('lib/views/about.dart').readAsStringSync();
      expect(aboutView, contains("title: 'VynBox 官网'"));
      expect(aboutView, contains('globalState.openUrl(officialWebsiteUrl)'));

      final openwrtOverview = File(
        'openwrt-vynbox/htdocs/luci-static/resources/view/vynbox/overview.js',
      ).readAsStringSync();
      expect(openwrtOverview, contains("'VynIP 官网'"));
      expect(openwrtOverview, contains("href: 'https://ip.040130.xyz/'"));
      expect(openwrtOverview, isNot(contains('VynBox 官网')));
    });
  });
}
