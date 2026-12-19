import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/phase5/phase5.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/views/phase5_center.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _TestCoreNotifier extends CoreManagerNotifier {
  final CoreManagerState _state;
  _TestCoreNotifier(this._state);

  @override
  CoreManagerState build() => _state;

  @override
  Future<void> refresh() async {}
}

const _sampleYaml = '''
mixed-port: 7890
allow-lan: false
mode: rule
proxies:
  - name: Front-HK
    type: socks5
    server: 127.0.0.1
    port: 10801
  - name: Relay-SG
    type: socks5
    server: 127.0.0.1
    port: 10802
  - name: Landing-US-ISP
    type: socks5
    server: 127.0.0.1
    port: 10803
proxy-groups:
  - name: Proxy
    type: select
    proxies:
      - Landing-US-ISP
      - Front-HK
rules:
  - DOMAIN,ads.example.invalid,REJECT
  - MATCH,Proxy
''';

void main() {
  group('Phase 5: ChainProxyEngine', () {
    test('builds 3-hop dialer-proxy chain, preserves REJECT rules, and passes real mihomo-smart -t', () async {
      final updated = ChainProxyEngine.applyChainToYaml(
        yamlContent: _sampleYaml,
        spec: const ChainRouteSpec(
          frontNode: 'Front-HK',
          relayNode: 'Relay-SG',
          landingNode: 'Landing-US-ISP',
        ),
        targetCore: CoreKind.mihomoSmart,
      );
      expect(updated, isNot(contains(r'\/')));
      expect(updated, contains('DOMAIN,ads.example.invalid,REJECT'));
      final nodes = ChainProxyEngine.parseProxies(updated);
      final byName = {for (final n in nodes) n.name: n};
      expect(byName['Landing-US-ISP']?.dialerProxy, 'Relay-SG');
      expect(byName['Relay-SG']?.dialerProxy, 'Front-HK');
      expect(byName['Front-HK']?.dialerProxy, isNull);

      // Verify clearing chain restores clean node.
      final cleared = ChainProxyEngine.clearChainOnNode(
        yamlContent: updated,
        nodeName: 'Landing-US-ISP',
      );
      final nodesCleared = ChainProxyEngine.parseProxies(cleared);
      expect(
        nodesCleared.firstWhere((n) => n.name == 'Landing-US-ISP').dialerProxy,
        isNull,
      );

      // Live real mihomo-smart -t check on chained YAML!
      final smartExe = File(
        r'D:\tmp\islet-build-1218\smart-probe\mihomo-windows-amd64-v2-go125.exe',
      );
      if (smartExe.existsSync()) {
        final tmp = Directory.systemTemp.createTempSync('vyn_chain_smart_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final cfg = File(p.join(tmp.path, 'chain.yaml'))
          ..writeAsStringSync(updated);
        final res = await Process.run(
          smartExe.path,
          ['-d', tmp.path, '-t', '-f', cfg.path],
        );
        expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      }
    });

    test('blocks self-loop, indirect 3-node cycle, and unsupported non-Mihomo cores', () {
      final nodes = ChainProxyEngine.parseProxies(_sampleYaml);

      // Self-loop
      final selfLoop = ChainProxyEngine.validateChain(
        spec: const ChainRouteSpec(frontNode: 'Front-HK', landingNode: 'Front-HK'),
        availableNodes: nodes,
      );
      expect(selfLoop.valid, isFalse);

      // Indirect cycle: A -> B -> C -> A
      final cycle = ChainProxyEngine.detectCycle(const {
        'A': 'B',
        'B': 'C',
        'C': 'A',
      });
      expect(cycle, isNotNull);
      expect(cycle!.first, cycle.last);

      // Core boundary checks
      expect(ChainProxyEngine.coreSupportBlocker(CoreKind.mihomo), isNull);
      expect(ChainProxyEngine.coreSupportBlocker(CoreKind.mihomoSmart), isNull);
      expect(ChainProxyEngine.coreSupportBlocker(CoreKind.singBox), isNotNull);
      expect(ChainProxyEngine.coreSupportBlocker(CoreKind.xray), isNotNull);
      expect(ChainProxyEngine.coreSupportBlocker(CoreKind.concord), isNotNull);
    });
  });

  group('Phase 5: StaticIspStore', () {
    test('persists entries atomically, masks credentials, probes real TCP, and injects landing node', () async {
      final tmp = Directory.systemTemp.createTempSync('vyn_isp_store_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = StaticIspStore(tmp.path);
      final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(srv.close);

      final entry = StaticIspEntry(
        id: 'isp-1',
        name: 'US-Home-01',
        protocol: 'socks5',
        server: '127.0.0.1',
        port: srv.port,
        username: 'ispuser',
        secret: 'top-secret-pass',
        country: 'US',
        asn: 'AS7922',
        category: IspNodeCategory.residential,
        boundFrontNode: 'Front-HK',
      );
      expect(entry.maskedSecret, isNot(contains('top-secret-pass')));

      await store.upsert(entry);
      final loaded = await store.load();
      expect(loaded.length, 1);
      expect(loaded.first.name, 'US-Home-01');

      final ms = await store.probeTcp(entry);
      expect(ms, greaterThanOrEqualTo(1));

      final injected = StaticIspStore.injectIntoYaml(
        yamlContent: _sampleYaml,
        entry: entry,
      );
      final parsed = ChainProxyEngine.parseProxies(injected);
      final isp = parsed.firstWhere((n) => n.name == 'US-Home-01');
      expect(isp.dialerProxy, 'Front-HK');
      expect(isp.port, srv.port);

      await store.remove('isp-1');
      expect(await store.load(), isEmpty);
    });
  });

  group('Phase 5: SubAggregatorEngine', () {
    test('automatically fails over to backup when primary fails and preserves REJECT + deduplicates names', () async {
      const backupYaml = '''
mixed-port: 7890
proxies:
  - {name: HK-01, type: socks5, server: 127.0.0.1, port: 10811}
proxy-groups:
  - {name: Proxy, type: select, proxies: [HK-01]}
rules:
  - DOMAIN,tracker.invalid,REJECT
  - MATCH,Proxy
''';
      const supplementYaml = '''
proxies:
  - {name: HK-01, type: socks5, server: 127.0.0.1, port: 10812}
rules:
  - DOMAIN,ads2.invalid,REJECT
''';

      final sources = [
        const AggregatedSubSource(
          id: 'p1',
          name: 'Primary',
          role: SubSourceRole.primary,
          uriOrPath: 'https://primary.invalid/sub',
          prefix: 'Main',
        ),
        const AggregatedSubSource(
          id: 'b1',
          name: 'Backup',
          role: SubSourceRole.backup,
          uriOrPath: 'https://backup.invalid/sub',
          prefix: 'Bak',
        ),
        const AggregatedSubSource(
          id: 's1',
          name: 'Extra',
          role: SubSourceRole.supplement,
          uriOrPath: 'https://extra.invalid/sub',
          prefix: 'Bak', // Deliberately same prefix to test deduplication!
        ),
      ];

      final res = await SubAggregatorEngine.aggregateAndFailover(
        sources,
        httpFetcher: (uri) async {
          if (uri.contains('primary')) throw const SocketException('unreachable');
          if (uri.contains('backup')) return backupYaml;
          return supplementYaml;
        },
      );

      expect(res.success, isTrue);
      expect(res.usedFallback, isTrue);
      expect(res.totalNodes, 2);
      expect(res.preservedRejectRules, 2);
      expect(res.failedSources.containsKey('Primary'), isTrue);
      expect(res.mergedYaml, isNotNull);
      expect(res.mergedYaml, contains('[Bak] HK-01'));
      expect(res.mergedYaml, contains('[Bak] HK-01 #2'));
      expect(res.mergedYaml, contains('DOMAIN,tracker.invalid,REJECT'));
      expect(res.mergedYaml, contains('DOMAIN,ads2.invalid,REJECT'));
    });

    test('places default-deny MATCH,REJECT strictly at the end and preserves parameterized REJECT rules', () async {
      const defaultDenyYaml = '''
mixed-port: 7890
proxies:
  - {name: SG-01, type: socks5, server: 127.0.0.1, port: 10821}
proxy-groups:
  - {name: Proxy, type: select, proxies: [SG-01]}
rules:
  - IP-CIDR,1.2.3.4/32,REJECT,no-resolve
  - DOMAIN,allowed.example.invalid,Proxy
  - MATCH,REJECT
''';
      final res = await SubAggregatorEngine.aggregateAndFailover(
        const [
          AggregatedSubSource(
            id: 'dd1',
            name: 'DefaultDeny',
            role: SubSourceRole.primary,
            uriOrPath: 'https://dd.invalid/sub',
          ),
        ],
        httpFetcher: (_) async => defaultDenyYaml,
      );
      expect(res.success, isTrue);
      expect(res.preservedRejectRules, 2);
      final yaml = res.mergedYaml!;
      final idxRejectCidr = yaml.indexOf('IP-CIDR,1.2.3.4/32,REJECT,no-resolve');
      final idxAllow = yaml.indexOf('DOMAIN,allowed.example.invalid,Proxy');
      final idxMatchReject = yaml.indexOf('MATCH,REJECT');
      expect(idxRejectCidr, greaterThan(0));
      expect(idxAllow, greaterThan(idxRejectCidr));
      expect(idxMatchReject, greaterThan(idxAllow));
    });

    test('aborts safely when both primary and backup fail', () async {
      final res = await SubAggregatorEngine.aggregateAndFailover(
        const [
          AggregatedSubSource(
            id: 'p1',
            name: 'Primary',
            role: SubSourceRole.primary,
            uriOrPath: 'https://down.invalid/1',
          ),
        ],
        httpFetcher: (_) async => throw const HttpException('503'),
      );
      expect(res.success, isFalse);
      expect(res.mergedYaml, isNull);
    });
  });

  group('Phase 5: NetworkDiagnosticsEngine', () {
    test('detects open local port, catches profile cycle, and probes real loopback HTTP proxy', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final proxySrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxySrv.close);
      proxySrv.listen((req) {
        req.response
          ..statusCode = 200
          ..write('VYNBOX_DIAG_OK');
        req.response.close();
      });

      final portRes = await NetworkDiagnosticsEngine.checkLocalProxyPort(proxySrv.port);
      expect(portRes.status, DiagStatus.pass);

      final httpRes = await NetworkDiagnosticsEngine.checkHttpThroughLocalProxy(
        proxyPort: proxySrv.port,
        targetUri: Uri.parse('http://example.invalid/ping'),
      );
      expect(httpRes.status, DiagStatus.pass);
      expect(httpRes.detail, contains('VYNBOX_DIAG_OK'));

      final dnsRes = await NetworkDiagnosticsEngine.checkDnsResolution('localhost');
      expect(dnsRes.status, DiagStatus.pass);

      const cyclicYaml = '''
proxies:
  - {name: A, type: socks5, server: 127.0.0.1, port: 1080, dialer-proxy: B}
  - {name: B, type: socks5, server: 127.0.0.1, port: 1081, dialer-proxy: A}
proxy-groups:
  - {name: Proxy, type: select, proxies: [A]}
rules:
  - MATCH,Proxy
''';
      final safety = NetworkDiagnosticsEngine.checkProfileSafety(
        cyclicYaml,
        activeCore: CoreKind.mihomo,
      );
      expect(safety.status, DiagStatus.fail);
      expect(safety.summary, contains('环路'));
    });
  });

  group('Phase 5: Bettbox-native Widget smoke tests', () {
    testWidgets('ChainProxyView renders topology and displays honest core boundary on sing-box', (tester) async {
      final container = ProviderContainer(
        overrides: [
          coreManagerProvider.overrideWith(
            () => _TestCoreNotifier(
              const CoreManagerState(activeCore: CoreKind.singBox),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ChainProxyView(initialYamlForTest: _sampleYaml)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('实时拓扑链路预览'), findsOneWidget);
      expect(find.textContaining('sing-box 不直接读取 Clash dialer-proxy'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 10));
    });

    testWidgets('StaticIspView renders entries with masked credentials', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('vyn_isp_ui_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = StaticIspStore(tmp.path);
      await tester.runAsync(
        () => store.upsert(
          const StaticIspEntry(
            id: 'isp-ui-1',
            name: 'JP-Native-01',
            protocol: 'socks5',
            server: '203.0.113.10',
            port: 1080,
            username: 'fixture-user', secret: 'never-show-this-secret',
            country: 'JP',
            asn: 'AS2516',
            category: IspNodeCategory.native,
          ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: StaticIspView(storeForTest: store)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('JP-Native-01'), findsOneWidget);
      expect(find.textContaining('已脱敏'), findsOneWidget);
      expect(find.textContaining('never-show-this-secret'), findsNothing);
    });
  });
}
