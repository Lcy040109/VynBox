import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const nodes = '''
proxies:
  - {name: A, type: http, server: 127.0.0.1, port: 8080}
  - {name: B, type: http, server: 127.0.0.1, port: 8081}
''';

const safe = '${nodes}rules: ["MATCH,A"]';
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android failed rollback never reports the selected core healthy',
    () async {
      const channel = MethodChannel('service');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var ready = false;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'selected': 'mihomo',
          'available': <String>[],
          'running': true,
          'healthy': ready,
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final record = CoreBinaryRecord(
        id: 'fixture',
        kind: CoreKind.mihomo,
        version: 'local',
        channel: CoreChannel.stable,
        filePath: 'apk',
        sha256: 'fixture',
        sizeBytes: 0,
        installedAt: DateTime.utc(2026),
      );
      final base = CoreManagerState(installed: {CoreKind.mihomo: record});
      await expectLater(
        PackagedCore.sync(base, target: CoreKind.mihomo),
        throwsStateError,
      );
      expect((await PackagedCore.sync(base)).lastError, isNotNull);
      ready = true;
      expect(
        (await PackagedCore.sync(base, target: CoreKind.mihomo)).lastError,
        isNull,
      );
    },
  );

  test('Android preserves selected route and refuses custom native ingress', () {
    final yaml = UnifiedConfigAdapter.withSelections(
      '${nodes}proxy-groups: [{name: G, type: select, proxies: [A,B]}]\nrules: ["MATCH,G"]',
      {'G': 'B'},
    );
    final sb = jsonDecode(
      PackagedCore.prepare(CoreKind.singBox, yaml, CoreConfigMode.unified),
    ) as Map;
    expect((sb['route'] as Map)['final'], 'B');
    final xr = jsonDecode(
      PackagedCore.prepare(CoreKind.xray, yaml, CoreConfigMode.unified),
    ) as Map;
    expect(
      (((xr['routing'] as Map)['rules'] as List).first as Map)['outboundTag'],
      'B',
    );
    expect(
      () => PackagedCore.prepare(
        CoreKind.xray,
        jsonEncode(xr),
        CoreConfigMode.native,
      ),
      throwsFormatException,
    );
    final smart = jsonDecode(
      PackagedCore.prepare(CoreKind.mihomoSmart, safe, CoreConfigMode.unified),
    ) as Map;
    expect(smart['rules'], ['MATCH,A']);
  });

  for (final kind in [CoreKind.singBox, CoreKind.xray]) {
    final adapter = CoreRegistry.adapterFor(kind);
    test('$kind accepts explicitly non-resolving IP rules', () {
      expect(
        adapter
            .checkConfigCompatibility(
              '${nodes}rules: ["IP-CIDR,127.0.0.0/8,REJECT,no-resolve","MATCH,DIRECT"]',
            )
            .compatible,
        isTrue,
      );
    });
    final invalid = {
      'resolve ipv4':
          '${nodes}rules: ["IP-CIDR,127.0.0.0/8,REJECT","MATCH,DIRECT"]',
      'resolve ipv6':
          '${nodes}rules: ["IP-CIDR6,::1/128,REJECT","MATCH,DIRECT"]',
      'providers only':
          'proxy-providers: {remote: {type: http}}\nrules: ["MATCH,Proxy"]',
      'unknown group': '${nodes}rules: ["MATCH,Unknown"]',
      'cycle':
          '${nodes}proxy-groups: [{name: G, type: select, proxies: [G]}]\nrules: ["MATCH,G"]',
      'unsupported rejection':
          '${nodes}rules: ["RULE-SET,private,REJECT", "MATCH,DIRECT"]',
      'open LAN': '${nodes}allow-lan: true\nauthentication: ["user:dummy"]',
      'quoted bad port': '${nodes}mixed-port: "oops"',
      'transport downgrade': 'proxies: [{name: V, type: vless, server: localhost, port: 443, uuid: dummy, network: ws, tls: true}]',
    };
    for (final entry in invalid.entries) {
      test('$kind blocks ${entry.key}', () {
        expect(
          adapter.checkConfigCompatibility(entry.value).compatible,
          isFalse,
        );
      });
    }
    test('$kind resolves each nested group independently', () {
      const config =
          '''
${nodes}proxy-groups:
  - {name: one, type: select, proxies: [A]}
  - {name: two, type: select, proxies: [nested]}
  - {name: nested, type: select, proxies: [B]}
rules: ["DOMAIN,example.invalid,two","MATCH,one"]
''';
      final sb = kind == CoreKind.singBox;
      final result = sb
          ? UnifiedConfigAdapter.translateToSingBox(config)
          : UnifiedConfigAdapter.translateToXray(config);
      final output = jsonDecode(result.outputContent!) as Map;
      final table = output[sb ? 'route' : 'routing'] as Map;
      final first = (table['rules'] as List).first as Map;
      expect(first[sb ? 'outbound' : 'outboundTag'], 'B');
    });
  }

  test('Xray refuses plaintext downgrade of TLS HTTP', () {
    expect(
      UnifiedConfigAdapter.translateToXray(
        safe.replaceFirst('type: http', 'type: http, tls: true'),
      ).success,
      isFalse,
    );
  });

  test('failed restoration never claims rollback', () async {
    final dir = await Directory.systemTemp.createTemp('phase4_restore');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/core.exe');
    await file.writeAsBytes([77, 90, ...List.filled(128, 32)]);
    final mgr = CoreManager(
      storageRootDir: dir.path,
      bundledMihomoPath: file.path,
      isAndroid: false,
      isWindowsOverride: true,
    );
    await mgr.initialize();
    await mgr.importCoreBinary(
      kind: CoreKind.singBox,
      sourceFilePath: file.path,
      versionLabel: 'fixture',
    );
    final missing = await mgr.switchCore(
      CoreKind.singBox,
      onApplyCore: (_, _) async {},
    );
    expect(missing.success, isFalse);
    var attempts = 0;
    final result = await mgr.switchCore(
      CoreKind.singBox,
      activeProfileYaml: safe,
      onApplyCore: (_, _) async {
        attempts++;
        throw StateError('failed');
      },
    );
    expect(result.success, isFalse);
    expect(result.rolledBack, isFalse);
    expect(attempts, 2);
  });

  final exe = File(
    r'D:\tmp\islet-build-1218\phase4-probes\sing-box\sing-box-1.14.9-windows-amd64\sing-box.exe',
  );
  test('occupied port cannot impersonate ready core', () async {
    final dir = await Directory.systemTemp.createTemp('phase4_port');
    final runner = ExternalCoreRunner();
    final busy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    busy.listen((s) => s.destroy());
    try {
      final cfg = File('${dir.path}/fixture.json');
      await cfg.writeAsString(
        UnifiedConfigAdapter.translateToSingBox(
          safe,
          overrideMixedPort: busy.port,
        ).outputContent!,
      );
      await expectLater(
        runner.start(
          kind: CoreKind.singBox,
          binaryPath: exe.path,
          configPath: cfg.path,
          workDir: dir.path,
          expectedListenPort: busy.port,
        ),
        throwsStateError,
      );
    } finally {
      await runner.stop();
      await busy.close();
      await dir.delete(recursive: true);
    }
  }, skip: !exe.existsSync());
}
