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
      'quoted bad port': '${nodes}mixed-port: "oops"',
    };
    for (final entry in invalid.entries) {
      test('$kind blocks ${entry.key}', () {
        expect(
          adapter.checkConfigCompatibility(entry.value).compatible,
          isFalse,
        );
      });
    }
    test('$kind forces loopback listen when subscription sets allow-lan: true', () {
      const cfg = '${nodes}allow-lan: true\nauthentication: ["user:dummy"]\nrules: ["MATCH,A"]';
      final sb = kind == CoreKind.singBox;
      final res = sb
          ? UnifiedConfigAdapter.translateToSingBox(cfg)
          : UnifiedConfigAdapter.translateToXray(cfg);
      expect(res.success, isTrue);
      final output = jsonDecode(res.outputContent!) as Map;
      final inbounds = output['inbounds'] as List;
      expect((inbounds.first as Map)['listen'], '127.0.0.1');
    });
    test('$kind translates real VLESS+WS+TLS without plaintext downgrade', () {
      const cfg = '''
proxies:
  - name: V
    type: vless
    server: example.invalid
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    network: ws
    tls: true
    servername: cdn.example.invalid
    ws-opts:
      path: /ws
rules:
  - MATCH,V
''';
      final sb = kind == CoreKind.singBox;
      final res = sb
          ? UnifiedConfigAdapter.translateToSingBox(cfg)
          : UnifiedConfigAdapter.translateToXray(cfg);
      expect(res.success, isTrue);
      final out = ((jsonDecode(res.outputContent!) as Map)['outbounds'] as List).first as Map;
      if (sb) {
        expect((out['tls'] as Map)['enabled'], isTrue);
        expect((out['transport'] as Map)['type'], 'ws');
      } else {
        expect((out['streamSettings'] as Map)['security'], 'tls');
        expect((out['streamSettings'] as Map)['network'], 'ws');
      }
    });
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
    final result = UnifiedConfigAdapter.translateToXray(
      safe.replaceFirst('type: http', 'type: http, tls: true'),
    );
    expect(result.success, isTrue);
    final config = jsonDecode(result.outputContent!) as Map;
    final node = (config['outbounds'] as List).cast<Map<String,Object?>>()
        .singleWhere((ob) => ob['tag'] == 'A');
    final stream = node['streamSettings'] as Map;
    expect(stream['security'], 'tls');
    expect((stream['tlsSettings'] as Map)['allowInsecure'], isNull);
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

  final smartExe = File(
    r'D:\tmp\islet-build-1218\smart-probe\mihomo-windows-amd64-v2-go125.exe',
  );
  final xrayExe = File(
    r'D:\tmp\islet-build-1218\phase4-probes\xray\xray.exe',
  );
  test(
    'real-world universal Clash subscription passes Smart, sing-box, and Xray native checks',
    () async {
      const universalYaml = '''
port: 7890
socks-port: 7891
mixed-port: 7892
allow-lan: true
bind-address: '*'
mode: rule
log-level: info
external-controller: 127.0.0.1:9090
secret: dummy-secret
sniffer:
  enable: true
tun:
  enable: true
  stack: system
hosts:
  router.invalid: 192.168.1.1
dns:
  enable: true
  listen: 0.0.0.0:53
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  nameserver:
    - 223.5.5.5
proxies:
  - name: Hy2-HK
    type: hysteria2
    server: hy2.example.invalid
    port: 443
    password: secret-password
    sni: hy2.example.invalid
    skip-cert-verify: true
  - name: VLESS-Reality
    type: vless
    server: reality.example.invalid
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    udp: true
    tls: true
    flow: xtls-rprx-vision
    servername: www.example.invalid
    client-fingerprint: chrome
    reality-opts:
      public-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      short-id: "01234567"
  - name: Trojan-gRPC
    type: trojan
    server: trojan.example.invalid
    port: 443
    password: trojan-password
    udp: true
    sni: trojan.example.invalid
    network: grpc
    grpc-opts:
      grpc-service-name: gun
  - name: VMess-WS-TLS
    type: vmess
    server: vmess.example.invalid
    port: 443
    uuid: 22222222-2222-2222-2222-222222222222
    alterId: 0
    cipher: auto
    udp: true
    tls: true
    servername: vmess.example.invalid
    network: ws
    ws-opts:
      path: /ws
      headers:
        Host: vmess.example.invalid
  - name: SS-AEAD
    type: ss
    server: ss.example.invalid
    port: 8388
    cipher: aes-256-gcm
    password: ss-password
    udp: true
proxy-groups:
  - name: Proxy
    type: select
    proxies: [Auto, Hy2-HK, VLESS-Reality, Trojan-gRPC, VMess-WS-TLS, SS-AEAD]
  - name: Auto
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 300
    proxies: [Hy2-HK, VLESS-Reality, Trojan-gRPC]
  - name: Fallback
    type: fallback
    url: http://www.gstatic.com/generate_204
    interval: 300
    proxies: [VLESS-Reality, SS-AEAD]
rules:
  - DOMAIN,blocked.invalid,REJECT
  - DOMAIN-SUFFIX,google.com,Proxy
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - GEOIP,LAN,DIRECT
  - GEOIP,CN,DIRECT
  - DST-PORT,443,Proxy
  - MATCH,Proxy
''';
      final withChoice = UnifiedConfigAdapter.withSelections(
        universalYaml,
        const {'Proxy': 'Auto', 'StaleGroup': 'MissingNode'},
      );
      expect(withChoice, isNotEmpty);

      final dir = await Directory.systemTemp.createTemp('phase4_universal');
      addTearDown(() => dir.delete(recursive: true));

      final smartJson = PackagedCore.prepare(
        CoreKind.mihomoSmart,
        withChoice,
        CoreConfigMode.unified,
      );
      final smartMap = jsonDecode(smartJson) as Map<String, dynamic>;
      expect(smartMap['allow-lan'], isFalse);
      expect(smartMap.containsKey('external-controller'), isFalse);
      expect(smartMap.containsKey('tun'), isFalse);
      expect((smartMap['dns'] as Map).containsKey('listen'), isFalse);
      expect((smartMap['dns'] as Map).containsKey('enhanced-mode'), isFalse);
      final smartOffline = Map<String, dynamic>.from(smartMap)
        ..['rules'] = (smartMap['rules'] as List)
            .where((r) => !r.toString().startsWith('GEOIP,'))
            .toList();
      final smartFile = File('${dir.path}/smart.json');
      await smartFile.writeAsString(jsonEncode(smartOffline));
      if (smartExe.existsSync()) {
        final r = await Process.run(
          smartExe.path,
          ['-t', '-d', dir.path, '-f', smartFile.path],
        );
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      }

      final sbJson = PackagedCore.prepare(
        CoreKind.singBox,
        withChoice,
        CoreConfigMode.unified,
      );
      final sbFile = File('${dir.path}/singbox.json');
      await sbFile.writeAsString(sbJson);
      if (exe.existsSync()) {
        final r = await Process.run(exe.path, ['check', '-c', sbFile.path]);
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      }

      final xrJson = PackagedCore.prepare(
        CoreKind.xray,
        withChoice,
        CoreConfigMode.unified,
      );
      final xrFile = File('${dir.path}/xray.json');
      await xrFile.writeAsString(xrJson);
      if (xrayExe.existsSync()) {
        final r = await Process.run(
          xrayExe.path,
          ['run', '-test', '-c', xrFile.path],
        );
        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      }
    },
  );

  test('blocks REJECT rules hidden behind strategy groups or core fallback to DIRECT', () {
    const groupRejectDirect = '''
${nodes}proxy-groups:
  - {name: AdBlock, type: select, proxies: [REJECT, DIRECT]}
rules:
  - RULE-SET,ads,AdBlock
  - MATCH,DIRECT
''';
    const groupIpRejectNoResolve = '''
${nodes}proxy-groups:
  - {name: AdBlock, type: select, proxies: [REJECT, DIRECT]}
rules:
  - IP-CIDR,127.0.0.0/8,AdBlock
  - DOMAIN-SUFFIX,example.com,DIRECT
  - MATCH,A
''';
    const xrayFallbackDirect = '''
proxies:
  - {name: Hy2-HK, type: hysteria2, server: hy2.example.invalid, port: 443, password: pw}
  - {name: SS-Backup, type: ss, server: ss.example.invalid, port: 8388, cipher: aes-256-gcm, password: pw}
proxy-groups:
  - {name: Proxy, type: select, proxies: [Hy2-HK, DIRECT]}
rules:
  - RULE-SET,private,REJECT
  - MATCH,Proxy
''';
    for (final kind in [CoreKind.singBox, CoreKind.xray]) {
      final adapter = CoreRegistry.adapterFor(kind);
      expect(adapter.checkConfigCompatibility(groupRejectDirect).compatible, isFalse);
      expect(adapter.checkConfigCompatibility(groupIpRejectNoResolve).compatible, isFalse);
    }
    expect(
      CoreRegistry.adapterFor(CoreKind.xray)
          .checkConfigCompatibility(xrayFallbackDirect)
          .compatible,
      isFalse,
    );
  });

  test('mode global never substitutes unrelated node and sing-box handles global REJECT', () {
    const globalUnsupportedPrimary = '''
mode: global
proxies:
  - {name: Unrelated-HTTP, type: http, server: 127.0.0.1, port: 8080}
  - {name: Chosen-Hy2, type: hysteria2, server: hy2.example.invalid, port: 443, password: pw}
proxy-groups:
  - {name: Main, type: select, proxies: [Chosen-Hy2]}
rules:
  - MATCH,Main
''';
    expect(
      UnifiedConfigAdapter.translateToXray(globalUnsupportedPrimary).success,
      isFalse,
    );

    const globalReject = '''
mode: global
${nodes}proxy-groups:
  - {name: Main, type: select, proxies: [REJECT]}
''';
    final sb = UnifiedConfigAdapter.translateToSingBox(globalReject);
    expect(sb.success, isTrue);
    final decoded = jsonDecode(sb.outputContent!) as Map<String, dynamic>;
    final route = decoded['route'] as Map<String, dynamic>;
    expect(route['final'], 'direct');
    expect(
      (route['rules'] as List).any((r) => (r as Map)['action'] == 'reject'),
      isTrue,
    );
  });

  test('server cert pinning fingerprint is not misread as uTLS client-fingerprint', () {
    const pinnedNode = '''
proxies:
  - name: Pinned
    type: vless
    server: example.invalid
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    tls: true
    fingerprint: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
rules:
  - MATCH,Pinned
''';
    expect(UnifiedConfigAdapter.translateToSingBox(pinnedNode).success, isFalse);
    expect(UnifiedConfigAdapter.translateToXray(pinnedNode).success, isFalse);
  });

  test('Smart preparation forces geodata-mode false so bundled geoip.metadb loads offline', () async {
    const geoYaml = '''
geodata-mode: true
geo-auto-update: true
proxies:
  - {name: A, type: http, server: 127.0.0.1, port: 8080}
rules:
  - GEOIP,CN,DIRECT
  - GEOIP,LAN,DIRECT
  - MATCH,A
''';
    final prepared = PackagedCore.prepare(
      CoreKind.mihomoSmart,
      geoYaml,
      CoreConfigMode.unified,
    );
    final map = jsonDecode(prepared) as Map<String, dynamic>;
    expect(map['geodata-mode'], isFalse);
    expect(map['geo-auto-update'], isFalse);
    final mmdb = File(r'D:\VynBox\assets\data\geoip.metadb');
    if (smartExe.existsSync() && mmdb.existsSync()) {
      final dir = await Directory.systemTemp.createTemp('phase4_smart_geo');
      addTearDown(() => dir.delete(recursive: true));
      await mmdb.copy('${dir.path}/geoip.metadb');
      final f = File('${dir.path}/smart.json');
      await f.writeAsString(prepared);
      final sw = Stopwatch()..start();
      final r = await Process.run(smartExe.path, ['-t', '-d', dir.path, '-f', f.path]);
      sw.stop();
      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      expect(sw.elapsedMilliseconds, lessThan(5000));
    }
  });
}
