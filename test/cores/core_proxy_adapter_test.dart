import 'dart:convert';
import 'dart:io';

import 'package:bett_box/controller.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/l10n/l10n.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/views/proxies/native_core_proxies.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _StaticCoreManagerNotifier extends CoreManagerNotifier {
  final CoreManagerState _initial;
  _StaticCoreManagerNotifier(this._initial);

  @override
  CoreManagerState build() => _initial;

  @override
  Future<void> refresh() async {}
}

void main() {
  group('Mihomo Smart precheck normalization & real binary verification', () {
    test('normalizes unquoted short-id, respect-rules DNS, FINAL rule & ntp offline', () async {
      const trickyYaml = '''
mixed-port: 7890
geodata-mode: true
geo-auto-update: true
ntp:
  enable: true
  write-to-system: true
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-filter-mode: blacklist
  respect-rules: true
  nameserver:
    - 223.5.5.5
proxies:
  - name: RealityNode
    type: vless
    server: 1.2.3.4
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    tls: true
    network: tcp
    reality-opts:
      public-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      short-id: 01234567
proxy-groups:
  - name: Proxy
    type: select
    proxies:
      - RealityNode
      - DIRECT
rules:
  - GEOIP,CN,DIRECT
  - FINAL,Proxy
''';

      final selected = UnifiedConfigAdapter.withSelections(
        trickyYaml,
        const {'Proxy': 'RealityNode'},
      );
      final preparedRaw = PackagedCore.prepare(
        CoreKind.mihomoSmart,
        selected,
        CoreConfigMode.unified,
      );
      final prepared = jsonDecode(preparedRaw) as Map<String, dynamic>;

      expect(prepared['geodata-mode'], isFalse);
      expect(prepared['geo-auto-update'], isFalse);
      expect(prepared['lgbm-auto-update'], isFalse);
      expect((prepared['ntp'] as Map)['write-to-system'], isFalse);
      final dns = prepared['dns'] as Map;
      expect(dns['enhanced-mode'], isNull);
      expect(dns['fake-ip-filter-mode'], isNull);
      expect(dns['proxy-server-nameserver'], isA<List<dynamic>>());
      expect((dns['proxy-server-nameserver'] as List<dynamic>), isNotEmpty);
      final proxy = (prepared['proxies'] as List).first as Map;
      expect((proxy['reality-opts'] as Map)['short-id'], '01234567');
      expect((prepared['rules'] as List).last, 'MATCH,Proxy');

      // Run real Mihomo Smart binary -t if present in local build probe dir
      final smartExe = File(
        r'D:\tmp\islet-build-1218\smart-probe\mihomo-windows-amd64-v2-go125.exe',
      );
      final metadb = File(r'D:\VynBox\assets\data\geoip.metadb');
      if (smartExe.existsSync() && metadb.existsSync()) {
        final tmp = Directory.systemTemp.createTempSync('vyn_smart_fix_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        metadb.copySync(p.join(tmp.path, 'geoip.metadb'));
        final cfgFile = File(p.join(tmp.path, 'a.json'))
          ..writeAsStringSync(
            jsonEncode({
              ...prepared,
              'socks-port': 17899,
              'authentication': ['vyn:testpass'],
            }),
          );
        final res = await Process.run(
          smartExe.path,
          ['-d', tmp.path, '-t', '-f', cfgFile.path],
        );
        expect(
          res.exitCode,
          0,
          reason: 'Real mihomo-smart -t failed: ${res.stdout}\n${res.stderr}',
        );
      }
    });
  });

  group('NativeCoreProxyAdapter & CoreProxyCompatibility', () {
    test('parses and safely switches sing-box native JSON and passes real sing-box check', () async {
      final nativeSingBox = jsonEncode({
        'inbounds': [
          {'type': 'socks', 'tag': 'mixed-in', 'listen': '127.0.0.1', 'listen_port': 7890},
        ],
        'outbounds': [
          {
            'type': 'selector',
            'tag': 'Proxy',
            'outbounds': ['Node-A', 'Node-B'],
            'default': 'Node-A',
          },
          {
            'type': 'socks',
            'tag': 'Node-A',
            'server': '127.0.0.1',
            'server_port': 10801,
          },
          {
            'type': 'socks',
            'tag': 'Node-B',
            'server': '127.0.0.1',
            'server_port': 10802,
          },
          {'type': 'direct', 'tag': 'direct'},
        ],
        'route': {
          'rules': [
            {'domain': ['blocked.invalid'], 'action': 'reject'},
          ],
          'final': 'Proxy',
        },
      });

      final snap = NativeCoreProxyAdapter.parse(CoreKind.singBox, nativeSingBox);
      expect(snap.error, isNull);
      expect(snap.groups.length, 1);
      expect(snap.groups.first.name, 'Proxy');
      expect(snap.groups.first.selected, 'Node-A');
      expect(snap.outbounds['Node-B']?.port, 10802);

      final switched = NativeCoreProxyAdapter.applySelection(
        core: CoreKind.singBox,
        rawJson: nativeSingBox,
        groupName: 'Proxy',
        proxyName: 'Node-B',
      );
      final snapAfter = NativeCoreProxyAdapter.parse(CoreKind.singBox, switched);
      expect(snapAfter.groups.first.selected, 'Node-B');
      expect(switched, contains('"action": "reject"'));

      final sbRoot = Directory(r'D:\tmp\islet-build-1218\phase4-probes\sing-box');
      if (sbRoot.existsSync()) {
        final sbExe = sbRoot
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => p.basename(f.path).toLowerCase() == 'sing-box.exe')
            .firstOrNull;
        expect(sbExe, isNotNull, reason: 'sing-box.exe must exist under ${sbRoot.path}');
        final tmp = Directory.systemTemp.createTempSync('vyn_sb_native_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final cfg = File(p.join(tmp.path, 'sb.json'))..writeAsStringSync(switched);
        final res = await Process.run(sbExe!.path, ['check', '-c', cfg.path]);
        expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      }
    });

    test('sing-box applySelection refuses read-only urltest group and Xray reports freedom index 0 honestly', () {
      final sbWithUrlTest = jsonEncode({
        'outbounds': [
          {'type': 'urltest', 'tag': 'Auto', 'outbounds': ['Node-A', 'Node-B']},
          {'type': 'socks', 'tag': 'Node-A', 'server': '127.0.0.1', 'server_port': 10801},
          {'type': 'socks', 'tag': 'Node-B', 'server': '127.0.0.1', 'server_port': 10802},
        ],
        'route': {'final': 'Auto'},
      });
      expect(
        () => NativeCoreProxyAdapter.applySelection(
          core: CoreKind.singBox,
          rawJson: sbWithUrlTest,
          groupName: 'Auto',
          proxyName: 'Node-B',
        ),
        throwsFormatException,
      );

      final xrayDirectFirst = jsonEncode({
        'outbounds': [
          {'tag': 'direct', 'protocol': 'freedom'},
          {'tag': 'Node-X1', 'protocol': 'socks', 'settings': {'servers': [{'address': '127.0.0.1', 'port': 10811}]}},
        ],
      });
      final snap = NativeCoreProxyAdapter.parse(CoreKind.xray, xrayDirectFirst);
      expect(snap.groups.single.selected, 'direct');
    });

    test('parses and safely switches Xray native JSON and passes real xray -test', () async {
      final nativeXray = jsonEncode({
        'inbounds': [
          {
            'tag': 'socks-in',
            'listen': '127.0.0.1',
            'port': 7890,
            'protocol': 'socks',
            'settings': {'udp': true},
          },
        ],
        'outbounds': [
          {
            'tag': 'Node-X1',
            'protocol': 'socks',
            'settings': {
              'servers': [{'address': '127.0.0.1', 'port': 10811}],
            },
          },
          {
            'tag': 'Node-X2',
            'protocol': 'socks',
            'settings': {
              'servers': [{'address': '127.0.0.1', 'port': 10812}],
            },
          },
          {'tag': 'direct', 'protocol': 'freedom'},
          {'tag': 'block', 'protocol': 'blackhole'},
        ],
        'routing': {
          'rules': [
            {
              'type': 'field',
              'domain': ['full:blocked.invalid'],
              'outboundTag': 'block',
            },
          ],
        },
      });

      final snap = NativeCoreProxyAdapter.parse(CoreKind.xray, nativeXray);
      expect(snap.error, isNull);
      expect(snap.groups.first.selected, 'Node-X1');
      expect(snap.outbounds['Node-X2']?.port, 10812);

      final switched = NativeCoreProxyAdapter.applySelection(
        core: CoreKind.xray,
        rawJson: nativeXray,
        groupName: 'Xray Primary Outbound',
        proxyName: 'Node-X2',
      );
      final snapAfter = NativeCoreProxyAdapter.parse(CoreKind.xray, switched);
      expect(snapAfter.groups.first.selected, 'Node-X2');
      expect(switched, contains('"outboundTag": "block"'));

      final xrayExe = File(r'D:\tmp\islet-build-1218\phase4-probes\xray\xray.exe');
      if (xrayExe.existsSync()) {
        final tmp = Directory.systemTemp.createTempSync('vyn_xray_native_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final cfg = File(p.join(tmp.path, 'xray.json'))..writeAsStringSync(switched);
        final res = await Process.run(xrayExe.path, ['run', '-test', '-c', cfg.path]);
        expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      }
    });

    test('honestly flags unsupported protocols on Xray vs sing-box and measures real TCP latency', () async {
      expect(
        CoreProxyCompatibility.unifiedUnsupportedReason(CoreKind.xray, 'Hysteria2'),
        isNotNull,
      );
      expect(
        CoreProxyCompatibility.unifiedUnsupportedReason(CoreKind.xray, 'TUIC'),
        isNotNull,
      );
      expect(
        CoreProxyCompatibility.unifiedUnsupportedReason(CoreKind.xray, 'VLESS'),
        isNull,
      );
      expect(
        CoreProxyCompatibility.unifiedUnsupportedReason(CoreKind.singBox, 'Hysteria2'),
        isNull,
      );

      final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(srv.close);
      final okMs = await NativeCoreProxyAdapter.probeTcpLatency('127.0.0.1', srv.port);
      expect(okMs, greaterThanOrEqualTo(1));
      final badMs = await NativeCoreProxyAdapter.probeTcpLatency('127.0.0.1', 0);
      expect(badMs, -1);
    });

    test('ExternalCoreRunner.reloadConfig: idle no-launch, live reload, invalid precheck preserve, port-busy rollback, and fail-closed', () async {
      final sbRoot = Directory(r'D:\tmp\islet-build-1218\phase4-probes\sing-box');
      if (!sbRoot.existsSync()) return;
      final sbExe = sbRoot
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => p.basename(f.path).toLowerCase() == 'sing-box.exe')
          .firstOrNull;
      expect(sbExe, isNotNull);

      final tmp = Directory.systemTemp.createTempSync('vyn_reload_e2e_');
      final runner = ExternalCoreRunner();
      addTearDown(() async {
        await runner.stop();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      Future<int> freePort() async {
        final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = s.port;
        await s.close();
        return port;
      }

      String makeSingBoxJson(int listenPort, String tag) => jsonEncode({
            'log': {'level': 'error'},
            'inbounds': [
              {
                'type': 'mixed',
                'tag': 'mixed-in',
                'listen': '127.0.0.1',
                'listen_port': listenPort,
              },
            ],
            'outbounds': [
              {'type': 'direct', 'tag': tag},
            ],
            'route': {'final': tag},
          });

      final cfgPath = p.join(tmp.path, 'sing-box.json');
      final p1 = await freePort();
      final json1 = makeSingBoxJson(p1, 'direct-a');

      // 1) Idle reload validates and saves without launching a process.
      final idleRes = await runner.reloadConfig(
        kind: CoreKind.singBox,
        binaryPath: sbExe!.path,
        configPath: cfgPath,
        workDir: tmp.path,
        expectedListenPort: p1,
        newContent: json1,
      );
      expect(idleRes.outcome, ExternalReloadOutcome.validatedIdle);
      expect(runner.isRunning, isFalse);
      expect(File(cfgPath).readAsStringSync(), json1);

      // Start running with json1.
      await runner.start(
        kind: CoreKind.singBox,
        binaryPath: sbExe.path,
        configPath: cfgPath,
        workDir: tmp.path,
        expectedListenPort: p1,
      );
      expect(runner.isRunning, isTrue);
      final initialPid = runner.pid;

      // 2) Invalid new config fails precheck BEFORE stopping running process.
      final invalidRes = await runner.reloadConfig(
        kind: CoreKind.singBox,
        binaryPath: sbExe.path,
        configPath: cfgPath,
        workDir: tmp.path,
        expectedListenPort: p1,
        newContent: '{"inbounds": [{"type": "nonexistent_proto"}]}',
      );
      expect(invalidRes.outcome, ExternalReloadOutcome.rolledBack);
      expect(runner.isRunning, isTrue);
      expect(runner.pid, initialPid);
      expect(File(cfgPath).readAsStringSync(), json1);

      // 3) Valid running reload succeeds and swaps config.
      final p2 = await freePort();
      final json2 = makeSingBoxJson(p2, 'direct-b');
      final liveRes = await runner.reloadConfig(
        kind: CoreKind.singBox,
        binaryPath: sbExe.path,
        configPath: cfgPath,
        workDir: tmp.path,
        expectedListenPort: p2,
        newContent: json2,
      );
      expect(liveRes.outcome, ExternalReloadOutcome.reloaded);
      expect(runner.isRunning, isTrue);
      expect(runner.listenPort, p2);
      expect(File(cfgPath).readAsStringSync(), json2);

      // 4) Post-stop launch failure (target port occupied by another socket):
      //    must restore json2 AND restart sing-box on p2!
      final blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(blocker.close);
      final jsonBlocked = makeSingBoxJson(blocker.port, 'direct-c');
      final rollbackRes = await runner.reloadConfig(
        kind: CoreKind.singBox,
        binaryPath: sbExe.path,
        configPath: cfgPath,
        workDir: tmp.path,
        expectedListenPort: blocker.port,
        newContent: jsonBlocked,
      );
      expect(rollbackRes.outcome, ExternalReloadOutcome.rolledBack);
      expect(runner.isRunning, isTrue);
      expect(runner.listenPort, p2);
      expect(File(cfgPath).readAsStringSync(), json2);

      // 5) Fail-closed when both new start AND rollback start fail:
      //    block p2 inside beforeStop so old port cannot be rebound during recovery.
      ServerSocket? p2Blocker;
      addTearDown(() async => p2Blocker?.close());
      final failClosedRes = await runner.reloadConfig(
        kind: CoreKind.singBox,
        binaryPath: sbExe.path,
        configPath: cfgPath,
        workDir: tmp.path,
        expectedListenPort: blocker.port,
        newContent: jsonBlocked,
        beforeStop: () async {
          await runner.stop();
          p2Blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, p2);
        },
      );
      expect(failClosedRes.outcome, ExternalReloadOutcome.failedStopped);
      expect(runner.isRunning, isFalse);
      expect(File(cfgPath).readAsStringSync(), json2);
    });
  });

  testWidgets('NativeCoreProxiesView renders real outbounds and filters by search query', (
    tester,
  ) async {
    final tmp = Directory.systemTemp.createTempSync('vyn_native_view_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final cfgFile = File(p.join(tmp.path, 'sb.json'))
      ..writeAsStringSync(
        jsonEncode({
          'inbounds': [{'type': 'socks', 'tag': 'mixed-in', 'listen': '127.0.0.1', 'listen_port': 7890}],
          'outbounds': [
            {'type': 'selector', 'tag': 'Proxy', 'outbounds': ['HK-VLESS', 'JP-Hy2'], 'default': 'HK-VLESS'},
            {'type': 'vless', 'tag': 'HK-VLESS', 'server': 'hk.example.invalid', 'server_port': 443},
            {'type': 'hysteria2', 'tag': 'JP-Hy2', 'server': 'jp.example.invalid', 'server_port': 8443},
          ],
        }),
      );

    final container = ProviderContainer(
      overrides: [
        queryProvider.overrideWith(() => Query()),
        coreManagerProvider.overrideWith(
          () => _StaticCoreManagerNotifier(
            CoreManagerState(
              activeCore: CoreKind.singBox,
              configMode: CoreConfigMode.native,
              nativeConfigPaths: {CoreKind.singBox: cfgFile.path},
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Scaffold(
            body: NativeCoreProxiesView(
              activeCore: CoreKind.singBox,
              nativeConfigPath: cfgFile.path,
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(find.text('HK-VLESS'), findsOneWidget);
    expect(find.text('JP-Hy2'), findsOneWidget);
    expect(find.textContaining('独立配置快照'), findsNothing);

    container.read(queryProvider.notifier).value = 'JP';
    await tester.pumpAndSettle();
    expect(find.text('JP-Hy2'), findsOneWidget);
    expect(find.text('HK-VLESS'), findsNothing);

    // Clear search and test sort toggle button cycles cleanly.
    container.read(queryProvider.notifier).value = '';
    await tester.pumpAndSettle();
    final sortBtn = find.byTooltip('排序：默认顺序');
    expect(sortBtn, findsOneWidget);
    await tester.tap(sortBtn);
    await tester.pumpAndSettle();
    expect(find.byTooltip('排序：按名称'), findsOneWidget);
  });

  testWidgets('AppController rolls back selectedMap when Xray rejects unsupported Hysteria2 proxy', (
    tester,
  ) async {
    final profile = Profile(
      id: 'p-rollback',
      label: 'Test',
      autoUpdateDuration: const Duration(hours: 24),
      selectedMap: const {'Proxy': 'HK-VLESS'},
    );
    final group = Group(
      type: GroupType.Selector,
      name: 'Proxy',
      now: 'HK-VLESS',
      all: const [
        Proxy(name: 'HK-VLESS', type: 'VLESS'),
        Proxy(name: 'JP-Hy2', type: 'Hysteria2'),
      ],
    );

    AppController? controller;
    final container = ProviderContainer(
      overrides: [
        coreManagerProvider.overrideWith(
          () => _StaticCoreManagerNotifier(
            const CoreManagerState(
              activeCore: CoreKind.xray,
              configMode: CoreConfigMode.unified,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(profilesProvider.notifier).value = [profile];
    container.read(currentProfileIdProvider.notifier).value = profile.id;
    container.read(groupsProvider.notifier).value = [group];

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              controller ??= AppController(context, ref);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    controller!.updateCurrentSelectedMap('Proxy', 'JP-Hy2');
    expect(
      container.read(currentProfileProvider)?.selectedMap['Proxy'],
      'JP-Hy2',
    );

    final ok = await controller!.changeProxy(
      groupName: 'Proxy',
      proxyName: 'JP-Hy2',
    );
    expect(ok, isFalse);
    expect(
      container.read(currentProfileProvider)?.selectedMap['Proxy'],
      'HK-VLESS',
    );

    // Also verify rollback removes the key if selectedMap had no prior entry.
    container.read(profilesProvider.notifier).setProfile(
      profile.copyWith(selectedMap: const {}),
    );
    controller!.updateCurrentSelectedMap('Proxy', 'JP-Hy2');
    expect(
      container.read(currentProfileProvider)?.selectedMap['Proxy'],
      'JP-Hy2',
    );
    final ok2 = await controller!.changeProxy(
      groupName: 'Proxy',
      proxyName: 'JP-Hy2',
    );
    expect(ok2, isFalse);
    expect(
      container.read(currentProfileProvider)?.selectedMap.containsKey('Proxy'),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 10));
  });
}
