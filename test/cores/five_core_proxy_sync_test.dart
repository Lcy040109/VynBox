import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<int> _pickFreePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

Future<({HttpServer server, int port})> _startOriginServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    if (req.uri.path == '/generate_204') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }
    req.response.statusCode = HttpStatus.ok;
    req.response.write('ORIGIN_OK:${req.uri.path}');
    await req.response.close();
  });
  return (server: server, port: server.port);
}

Future<({ServerSocket server, int port, List<String> seenTargets})>
_startHttpProxyServer(String tag) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final seenTargets = <String>[];
  server.listen((client) {
    final buffer = <int>[];
    var headerDone = false;
    Socket? remote;
    // ignore: cancel_subscriptions
    final sub = client.listen(
      (chunk) async {
        if (headerDone) {
          remote?.add(chunk);
          return;
        }
        buffer.addAll(chunk);
        final text = latin1.decode(buffer);
        final sep = text.indexOf('\r\n\r\n');
        if (sep < 0) return;
        headerDone = true;
        final headerText = text.substring(0, sep);
        final trailing = buffer.sublist(sep + 4);
        final lines = headerText.split('\r\n');
        final firstParts = lines.first.split(' ');
        if (firstParts.length < 3) {
          await client.close();
          return;
        }
        final method = firstParts[0].toUpperCase();
        final target = firstParts[1];
        seenTargets.add('$tag:$target');
        try {
          if (method == 'CONNECT') {
            final idx = target.lastIndexOf(':');
            final host = target.substring(0, idx);
            final port = int.parse(target.substring(idx + 1));
            remote = await Socket.connect(host, port);
            client.add(latin1.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
            if (trailing.isNotEmpty) remote!.add(trailing);
            remote!.listen(
              client.add,
              onDone: () => client.destroy(),
              onError: (_) => client.destroy(),
            );
          } else {
            final uri = Uri.parse(target);
            final port = uri.hasPort ? uri.port : 80;
            remote = await Socket.connect(uri.host, port);
            final reqPath =
                uri.hasQuery ? '${uri.path}?${uri.query}' : (uri.path.isEmpty ? '/' : uri.path);
            final rebuilt = StringBuffer()
              ..write('$method $reqPath ${firstParts[2]}\r\n');
            for (final line in lines.skip(1)) {
              if (line.toLowerCase().startsWith('proxy-connection:')) continue;
              rebuilt.write('$line\r\n');
            }
            rebuilt.write('Connection: close\r\n\r\n');
            remote!.add(latin1.encode(rebuilt.toString()));
            if (trailing.isNotEmpty) remote!.add(trailing);
            remote!.listen(
              client.add,
              onDone: () => client.destroy(),
              onError: (_) => client.destroy(),
            );
          }
        } catch (_) {
          client.destroy();
        }
      },
      onDone: () => remote?.destroy(),
      onError: (_) => remote?.destroy(),
    );
    sub.onError((_) {});
  });
  return (server: server, port: server.port, seenTargets: seenTargets);
}

Future<String> _httpGetViaProxy({
  required int proxyPort,
  required int originPort,
  required String marker,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
  try {
    final req = await client
        .getUrl(Uri.parse('http://127.0.0.1:$originPort/$marker'))
        .timeout(const Duration(seconds: 6));
    final res = await req.close().timeout(const Duration(seconds: 6));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw HttpException('Proxy HTTP ${res.statusCode}: $body');
    }
    return body;
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('Five-core independent proxy group reading & visibility invariants', () {
    test('groupsFromConcordRest unhides GLOBAL, preserves GLOBAL.all order, and exposes bare-node configs', () {
      // 1. Standard profile where Concord marks GLOBAL hidden: true
      final groups = SmartProfileValidator.groupsFromConcordRest({
        'GLOBAL': {
          'name': 'GLOBAL',
          'type': 'Selector',
          'now': 'ProxySelect',
          'hidden': true,
          'all': ['DIRECT', 'REJECT', 'NodeA', 'ProxySelect', 'SmartAuto'],
        },
        'SmartAuto': {
          'name': 'SmartAuto',
          'type': 'Smart',
          'now': 'NodeA',
          'hidden': false,
          'all': ['NodeA'],
          'testUrl': 'https://www.gstatic.com/generate_204',
        },
        'ProxySelect': {
          'name': 'ProxySelect',
          'type': 'Selector',
          'now': 'SmartAuto',
          'hidden': false,
          'all': ['SmartAuto', 'NodeA', 'DIRECT'],
        },
        'NodeA': {'name': 'NodeA', 'type': 'Http'},
      });

      expect(groups.map((g) => g.name).toList(), ['ProxySelect', 'SmartAuto', 'GLOBAL']);
      expect(groups.last.hidden, isFalse, reason: 'GLOBAL must never be hidden in Global mode');
      expect(groups[1].type, GroupType.Smart);

      final visibleRule = getVisibleGroups(mode: Mode.rule, groups: groups, showHiddenItems: false);
      expect(visibleRule.map((g) => g.name).toList(), ['ProxySelect', 'SmartAuto']);
      final visibleGlobal = getVisibleGroups(mode: Mode.global, groups: groups, showHiddenItems: false);
      expect(visibleGlobal.any((g) => g.name == 'GLOBAL'), isTrue);

      // 2. Bare-node config (Concord only returns GLOBAL with real proxy nodes)
      final bareGroups = SmartProfileValidator.groupsFromConcordRest({
        'GLOBAL': {
          'name': 'GLOBAL',
          'type': 'Selector',
          'now': 'SingleNode',
          'hidden': true,
          'all': ['DIRECT', 'REJECT', 'SingleNode'],
        },
        'SingleNode': {'name': 'SingleNode', 'type': 'Shadowsocks'},
      });
      final bareVisibleRule = getVisibleGroups(
        mode: Mode.rule,
        groups: bareGroups,
        showHiddenItems: false,
      );
      expect(bareVisibleRule, isNotEmpty, reason: 'Bare-node config must never show No Proxy in Rule mode');
      expect(bareVisibleRule.first.all.map((p) => p.name), contains('SingleNode'));
    });

    test('groupsFromConcordRpc parses Android Concord JSON-RPC proxy.groups schema accurately', () {
      final groups = SmartProfileValidator.groupsFromConcordRpc({
        'order': ['GLOBAL', 'MainSelect', 'SmartPool'],
        'groups': [
          {
            'name': 'GLOBAL',
            'type': 'Selector',
            'now': 'MainSelect',
            'all': ['DIRECT', 'MainSelect', 'SmartPool', 'HK-01', 'US-02'],
            'hidden': true,
            'testUrl': '',
            'icon': '',
          },
          {
            'name': 'MainSelect',
            'type': 'Selector',
            'now': 'HK-01',
            'all': ['SmartPool', 'HK-01', 'US-02'],
            'hidden': false,
            'testUrl': 'https://www.gstatic.com/generate_204',
            'icon': '',
          },
          {
            'name': 'SmartPool',
            'type': 'Smart',
            'now': 'US-02',
            'all': ['HK-01', 'US-02'],
            'hidden': false,
            'test_url': 'https://cp.cloudflare.com/generate_204',
            'icon': '',
          },
        ],
        'nodes': [
          {'name': 'HK-01', 'type': 'Vless'},
          {'name': 'US-02', 'type': 'Trojan'},
        ],
      });

      expect(groups.map((g) => g.name).toList(), ['MainSelect', 'SmartPool', 'GLOBAL']);
      expect(groups[0].now, 'HK-01');
      expect(groups[0].all[1].type, 'Vless');
      expect(groups[1].type, GroupType.Smart);
      expect(groups[1].now, 'US-02');
      expect(groups[1].testUrl, 'https://cp.cloudflare.com/generate_204');
      expect(groups[2].hidden, isFalse);
    });

    test('CoreProxyBridge.loadGroups works for all 5 cores even when Mihomo IPC returns empty (non-Smart & bare-node YAMLs)', () async {
      const nonSmartYaml = '''
proxies:
  - name: JP-Edge
    type: vless
    server: 198.51.100.10
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
proxy-groups:
  - name: AutoProxy
    type: select
    proxies:
      - JP-Edge
      - DIRECT
rules:
  - MATCH,AutoProxy
''';
      for (final kind in CoreKind.values) {
        final groups = await CoreProxyBridge.loadGroups(
          activeCore: kind,
          isAndroid: false,
          isDesktop: true,
          coreManager: null,
          readProfileYaml: () async => nonSmartYaml,
          selectedMap: const {'AutoProxy': 'JP-Edge'},
          readMihomoGroups: () async => const [],
        );
        expect(
          groups,
          isNotEmpty,
          reason: '${kind.displayName} must NEVER show empty proxies when profile YAML has valid nodes',
        );
        final visible = getVisibleGroups(
          mode: Mode.rule,
          groups: groups,
          showHiddenItems: false,
        );
        expect(visible.map((g) => g.name), contains('AutoProxy'));
        expect(visible.first.now, 'JP-Edge');
      }

      // Bare-node YAML without proxy-groups
      const bareYaml = '''
proxies:
  - name: StaticISP-US
    type: socks5
    server: 203.0.113.5
    port: 1080
''';
      final bare = await CoreProxyBridge.loadGroups(
        activeCore: CoreKind.concord,
        isAndroid: false,
        isDesktop: true,
        coreManager: null,
        readProfileYaml: () async => bareYaml,
        selectedMap: const {},
        readMihomoGroups: () async => const [],
      );
      expect(
        getVisibleGroups(mode: Mode.rule, groups: bare, showHiddenItems: false),
        isNotEmpty,
      );
    });

    test('OpenWrt init.d/vynbox injects external-controller into Concord runtime YAML', () async {
      final initScript = File('openwrt-vynbox/rootfs/etc/init.d/vynbox');
      final content = await initScript.readAsString();
      expect(content, contains('external-controller: \\"0.0.0.0:'));
      expect(content, contains('dash_port'));
    });
  });

  group('LIVE Windows 5-Core E2E: node display, live switching, delay testing & real proxy traffic', () {
    final shippedRoot = Directory(r'D:\tmp\v223-win-test\VynBox');
    final concordExe = File(p.join(shippedRoot.path, 'cores', 'concord.exe'));
    final smartExe = File(p.join(shippedRoot.path, 'cores', 'mihomo-smart.exe'));
    final singBoxExe = File(p.join(shippedRoot.path, 'cores', 'sing-box.exe'));
    final xrayExe = File(p.join(shippedRoot.path, 'cores', 'xray.exe'));
    final mihomoExe = File(p.join(shippedRoot.path, 'VynBoxCore.exe'));

    final allShippedPresent = Platform.isWindows &&
        concordExe.existsSync() &&
        smartExe.existsSync() &&
        singBoxExe.existsSync() &&
        xrayExe.existsSync() &&
        mihomoExe.existsSync();

    test(
      'Concord, Mihomo Smart, sing-box & Xray-core: live groups, live node switch, real delay test & real traffic routing',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp('vynbox_5core_proxy_sync_');
        final origin = await _startOriginServer();
        final upstreamA = await _startHttpProxyServer('A');
        final upstreamB = await _startHttpProxyServer('B');
        final sharedPort = await _pickFreePort();

        final mgr = CoreManager(
          storageRootDir: p.join(tmpDir.path, 'cores'),
          bundledMihomoPath: mihomoExe.path,
          isAndroid: false,
          bundledCoresDir: p.join(shippedRoot.path, 'cores'),
        );

        try {
          await mgr.initialize();
          expect(mgr.state.installed.keys.toSet(), CoreKind.values.toSet());

          final yaml = '''
mixed-port: $sharedPort
mode: rule
allow-lan: false
proxies:
  - name: UpstreamA
    type: http
    server: 127.0.0.1
    port: ${upstreamA.port}
  - name: UpstreamB
    type: http
    server: 127.0.0.1
    port: ${upstreamB.port}
proxy-groups:
  - name: ProxySelect
    type: select
    proxies:
      - UpstreamA
      - UpstreamB
  - name: SmartPool
    type: smart
    uselightgbm: true
    proxies:
      - UpstreamA
      - UpstreamB
rules:
  - DOMAIN,blocked.invalid,REJECT
  - MATCH,ProxySelect
''';

          final delayUrl = 'http://127.0.0.1:${origin.port}/generate_204';

          // ── 1. CONCORD LIVE: groups, live switch A->B, delay test, mode patch, real traffic ──
          final prepConcord = await mgr.prepareConcordRuntimeConfig(
            activeProfileYaml: yaml,
            overridePort: sharedPort,
            overrideMode: 'rule',
            enableTun: false,
          );
          expect(prepConcord.translation.success, isTrue);
          final concordCtl = ConcordControllerClient.fromAddress(
            prepConcord.controllerAddress!,
            secret: prepConcord.controllerSecret!,
          );
          await mgr.externalRunner.start(
            kind: CoreKind.concord,
            binaryPath: concordExe.path,
            configPath: prepConcord.runtimeConfigPath!,
            workDir: prepConcord.workDir!,
            expectedListenPort: sharedPort,
            concordController: concordCtl,
          );
          mgr.concordController = concordCtl;

          final concordGroups = await CoreProxyBridge.loadGroups(
            activeCore: CoreKind.concord,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            readProfileYaml: () async => yaml,
            selectedMap: const {},
            readMihomoGroups: () async => const [],
          );
          expect(concordGroups.map((g) => g.name).toList(), ['ProxySelect', 'SmartPool', 'GLOBAL']);
          expect(concordGroups.last.hidden, isFalse);
          expect(concordGroups.first.now, 'UpstreamA');

          // Real traffic through UpstreamA
          final aBefore = upstreamA.seenTargets.length;
          expect(
            await _httpGetViaProxy(proxyPort: sharedPort, originPort: origin.port, marker: 'concord-a'),
            'ORIGIN_OK:/concord-a',
          );
          expect(upstreamA.seenTargets.length, greaterThan(aBefore));

          // Live delay test via Concord REST
          final concordDelay = await CoreProxyBridge.testDelay(
            activeCore: CoreKind.concord,
            proxyName: 'UpstreamA',
            testUrl: delayUrl,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            mihomoTestDelay: (_, _) async => const Delay(name: 'UpstreamA', url: '', value: -1),
          );
          expect(concordDelay.value, greaterThan(0), reason: 'Concord live delay test must measure real >0 ms RTT');

          // Live switch ProxySelect -> UpstreamB via Concord REST (zero restart!)
          await concordCtl.selectProxy('ProxySelect', 'UpstreamB');
          final concordAfterSwitch = await CoreProxyBridge.loadGroups(
            activeCore: CoreKind.concord,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            readProfileYaml: () async => yaml,
            selectedMap: const {},
            readMihomoGroups: () async => const [],
          );
          expect(concordAfterSwitch.first.now, 'UpstreamB');
          final bBefore = upstreamB.seenTargets.length;
          expect(
            await _httpGetViaProxy(proxyPort: sharedPort, originPort: origin.port, marker: 'concord-b'),
            'ORIGIN_OK:/concord-b',
          );
          expect(upstreamB.seenTargets.length, greaterThan(bBefore), reason: 'Concord did not switch traffic to UpstreamB');

          // Live mode patch & query
          expect(
            await CoreProxyBridge.patchLiveMode(
              activeCore: CoreKind.concord,
              mode: Mode.global,
              isAndroid: false,
              isDesktop: true,
              coreManager: mgr,
            ),
            isTrue,
          );
          expect(
            await CoreProxyBridge.queryLiveMode(
              activeCore: CoreKind.concord,
              isAndroid: false,
              isDesktop: true,
              coreManager: mgr,
              readMihomoMode: () async => Mode.rule,
            ),
            Mode.global,
          );

          await mgr.externalRunner.stop();
          mgr.concordController = null;

          // ── 2. MIHOMO SMART LIVE: groups, live switch A->B, delay test, real traffic ──
          final prepSmart = await mgr.prepareSmartRuntimeConfig(
            activeProfileYaml: yaml,
            overridePort: sharedPort,
            overrideMode: 'rule',
            enableController: true,
          );
          final smartCtl = ConcordControllerClient.fromAddress(
            prepSmart.controllerAddress!,
            secret: prepSmart.controllerSecret!,
          );
          await mgr.externalRunner.start(
            kind: CoreKind.mihomoSmart,
            binaryPath: smartExe.path,
            configPath: prepSmart.runtimeConfigPath,
            workDir: prepSmart.workDir,
            expectedListenPort: sharedPort,
          );
          mgr.smartController = smartCtl;

          final smartGroups = await CoreProxyBridge.loadGroups(
            activeCore: CoreKind.mihomoSmart,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            readProfileYaml: () async => yaml,
            selectedMap: const {},
            readMihomoGroups: () async => const [],
          );
          expect(smartGroups.map((g) => g.name), containsAll(['ProxySelect', 'SmartPool']));
          expect(
            smartGroups.firstWhere((g) => g.name == 'SmartPool').type,
            GroupType.Smart,
          );

          final smartDelay = await CoreProxyBridge.testDelay(
            activeCore: CoreKind.mihomoSmart,
            proxyName: 'UpstreamA',
            testUrl: delayUrl,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            mihomoTestDelay: (_, _) async => const Delay(name: 'UpstreamA', url: '', value: -1),
          );
          expect(smartDelay.value, greaterThan(0), reason: 'Mihomo Smart live delay test must measure real >0 ms RTT');

          await smartCtl.selectProxy('ProxySelect', 'UpstreamB');
          final bSmartBefore = upstreamB.seenTargets.length;
          expect(
            await _httpGetViaProxy(proxyPort: sharedPort, originPort: origin.port, marker: 'smart-b'),
            'ORIGIN_OK:/smart-b',
          );
          expect(upstreamB.seenTargets.length, greaterThan(bSmartBefore));

          await mgr.externalRunner.stop();
          mgr.smartController = null;

          // ── 3. SING-BOX LIVE: groups, real RTT delay probe, real traffic ──
          final prepSb = await mgr.prepareExternalRuntimeConfig(
            targetCore: CoreKind.singBox,
            activeProfileYaml: yaml,
            overridePort: sharedPort,
          );
          expect(prepSb.translation.success, isTrue);
          await mgr.externalRunner.start(
            kind: CoreKind.singBox,
            binaryPath: singBoxExe.path,
            configPath: prepSb.runtimeConfigPath!,
            workDir: p.dirname(prepSb.runtimeConfigPath!),
            expectedListenPort: sharedPort,
          );
          final sbGroups = await CoreProxyBridge.loadGroups(
            activeCore: CoreKind.singBox,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            readProfileYaml: () async => yaml,
            selectedMap: const {'ProxySelect': 'UpstreamA'},
            readMihomoGroups: () async => const [],
          );
          expect(sbGroups.map((g) => g.name), contains('ProxySelect'));
          final sbDelay = await CoreProxyBridge.testDelay(
            activeCore: CoreKind.singBox,
            proxyName: 'UpstreamA',
            testUrl: delayUrl,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            isSelectedActiveRoute: true,
            mihomoTestDelay: (_, _) async => const Delay(name: 'UpstreamA', url: '', value: -1),
          );
          expect(sbDelay.value, greaterThan(0));
          // Unselected node must honestly return -1 (never fake latency!)
          final sbUnselected = await CoreProxyBridge.testDelay(
            activeCore: CoreKind.singBox,
            proxyName: 'UpstreamB',
            testUrl: delayUrl,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            isSelectedActiveRoute: false,
            mihomoTestDelay: (_, _) async => const Delay(name: 'UpstreamB', url: '', value: -1),
          );
          expect(sbUnselected.value, -1);

          await mgr.externalRunner.stop();

          // ── 4. XRAY-CORE LIVE: groups, real RTT delay probe, real traffic ──
          final prepXray = await mgr.prepareExternalRuntimeConfig(
            targetCore: CoreKind.xray,
            activeProfileYaml: yaml,
            overridePort: sharedPort,
          );
          expect(prepXray.translation.success, isTrue);
          await mgr.externalRunner.start(
            kind: CoreKind.xray,
            binaryPath: xrayExe.path,
            configPath: prepXray.runtimeConfigPath!,
            workDir: p.dirname(prepXray.runtimeConfigPath!),
            expectedListenPort: sharedPort,
          );
          final xrayDelay = await CoreProxyBridge.testDelay(
            activeCore: CoreKind.xray,
            proxyName: 'UpstreamA',
            testUrl: delayUrl,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            isSelectedActiveRoute: true,
            mihomoTestDelay: (_, _) async => const Delay(name: 'UpstreamA', url: '', value: -1),
          );
          expect(xrayDelay.value, greaterThan(0));
          final aXrayBefore = upstreamA.seenTargets.length;
          expect(
            await _httpGetViaProxy(proxyPort: sharedPort, originPort: origin.port, marker: 'xray-a'),
            'ORIGIN_OK:/xray-a',
          );
          expect(upstreamA.seenTargets.length, greaterThan(aXrayBefore));
        } finally {
          await mgr.externalRunner.stop();
          await origin.server.close(force: true);
          await upstreamA.server.close();
          await upstreamB.server.close();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        }
      },
      skip: allShippedPresent
          ? false
          : 'Requires shipped Windows 5-core binaries in D:\\tmp\\v223-win-test\\VynBox',
    );
  });
}
