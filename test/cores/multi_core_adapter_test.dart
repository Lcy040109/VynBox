import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _fakePeBytes(String tag) {
  final bytes = <int>[0x4D, 0x5A, 0x90, 0x00];
  bytes.addAll(tag.codeUnits);
  while (bytes.length < 128) {
    bytes.add(0x20);
  }
  return bytes;
}

void main() {
  group('UnifiedConfigAdapter translation & native validation', () {
    const sampleYaml = '''
mixed-port: 17890
allow-lan: false
mode: rule
proxies:
  - {name: up-http, type: http, server: 127.0.0.1, port: 18080}
  - {name: hy2-node, type: hysteria2, server: example.invalid, port: 443, password: secret, sni: example.invalid}
proxy-groups:
  - {name: Proxy, type: select, proxies: [up-http, hy2-node]}
rules:
  - DOMAIN,blocked.invalid,REJECT
  - DOMAIN,allowed.invalid,Proxy
  - GEOSITE,cn,DIRECT
  - MATCH,Proxy
''';

    test('translates unified Clash YAML to sing-box v1.14+ JSON with action:reject and reports unsupported GEOSITE', () {
      final res = UnifiedConfigAdapter.translateToSingBox(sampleYaml);
      expect(res.success, isTrue);
      expect(res.translatedNodes, ['up-http', 'hy2-node']);
      expect(res.unsupportedNodes, isEmpty);
      expect(res.unsupportedRules, ['GEOSITE,cn,DIRECT']);
      expect(res.warnings, isNotEmpty);

      final decoded = json.decode(res.outputContent!) as Map<String, dynamic>;
      final inbounds = decoded['inbounds'] as List;
      expect((inbounds.first as Map)['type'], 'mixed');
      expect((inbounds.first as Map)['listen_port'], 17890);

      final outbounds = decoded['outbounds'] as List;
      expect(outbounds.any((o) => (o as Map)['type'] == 'block'), isFalse);
      final route = decoded['route'] as Map<String, dynamic>;
      final rules = route['rules'] as List;
      expect((rules.first as Map)['action'], 'reject');
      expect(route['final'], 'up-http');
    });

    test('translates unified Clash YAML to Xray-core JSON and honestly reports unsupported hysteria2', () {
      final res = UnifiedConfigAdapter.translateToXray(sampleYaml);
      expect(res.success, isTrue);
      expect(res.translatedNodes, ['up-http']);
      expect(res.unsupportedNodes, ['hy2-node (hysteria2)']);
      expect(res.warnings.any((w) => w.contains('hysteria2')), isTrue);

      final decoded = json.decode(res.outputContent!) as Map<String, dynamic>;
      final inbounds = decoded['inbounds'] as List;
      expect(inbounds.length, 2);
      expect((inbounds[0] as Map)['protocol'], 'http');
      expect((inbounds[1] as Map)['protocol'], 'socks');
      final outbounds = decoded['outbounds'] as List;
      expect((outbounds.first as Map)['tag'], 'up-http');
      expect(outbounds.any((o) => (o as Map)['protocol'] == 'blackhole'), isTrue);
    });

    test('validates native JSON config strictly and warns on deprecated sing-box block outbound', () {
      final bad = UnifiedConfigAdapter.validateNativeJson(
        targetCore: CoreKind.singBox,
        rawJson: '{bad json',
      );
      expect(bad.success, isFalse);

      final missingOutbounds = UnifiedConfigAdapter.validateNativeJson(
        targetCore: CoreKind.xray,
        rawJson: '{"inbounds": [{"protocol": "http"}]}',
      );
      expect(missingOutbounds.success, isFalse);

      final deprecatedBlock = UnifiedConfigAdapter.validateNativeJson(
        targetCore: CoreKind.singBox,
        rawJson: '{"inbounds":[{"type":"mixed","listen":"127.0.0.1","listen_port":7890}],"outbounds":[{"type":"direct","tag":"direct"},{"type":"block","tag":"block"}]}',
      );
      expect(deprecatedBlock.success, isTrue);
      expect(deprecatedBlock.warnings.first, contains('deprecated'));
    });

    test('translateToSingBox emits catch-all reject rule for MATCH,REJECT instead of failing open to direct, and scans past sub-group-only proxy groups', () {
      const whitelistYaml = '''
mixed-port: 17891
proxies:
  - {name: node-first, type: http, server: 127.0.0.1, port: 18080}
  - {name: node-second, type: http, server: 127.0.0.1, port: 18081}
proxy-groups:
  - {name: TopGroup, type: select, proxies: [SubGroup]}
  - {name: SubGroup, type: select, proxies: [node-second]}
rules:
  - DOMAIN,allowed.invalid,TopGroup
  - MATCH,REJECT
''';
      final res = UnifiedConfigAdapter.translateToSingBox(whitelistYaml);
      expect(res.success, isTrue);
      final decoded = json.decode(res.outputContent!) as Map<String, dynamic>;
      final route = decoded['route'] as Map<String, dynamic>;
      final rules = (route['rules'] as List).cast<Map<String, dynamic>>();
      // Allowed rule must route to node-second (resolved from SubGroup, not first node)
      expect(rules.first['outbound'], 'node-second');
      // Last rule MUST be explicit catch-all tcp/udp reject (never fail-open)
      expect(rules.last['action'], 'reject');
      expect(rules.last['network'], ['tcp', 'udp']);
    });
  });

  group('CoreManager Phase 4 multi-core state, native mode & CLI runner', () {
    late Directory tmpDir;
    late File bundledCore;
    late CoreManager manager;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('vynbox_phase4_');
      bundledCore = File(p.join(tmpDir.path, 'VynBoxCore.exe'));
      await bundledCore.writeAsBytes(_fakePeBytes('bundled-mihomo'));
      manager = CoreManager(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: bundledCore.path,
        isAndroid: false,
        isWindowsOverride: true,
      );
      await manager.initialize();
    });

    tearDown(() async {
      await manager.externalRunner.stop();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('persists configMode & nativeConfigPaths, keeps ClashService IPC path isolated when active core is sing-box, and preserves startup tamper warning across refresh', () async {
      final sbBin = File(p.join(tmpDir.path, 'sing-box.exe'));
      await sbBin.writeAsBytes(_fakePeBytes('sing-box-v1.14.9'));
      await manager.importCoreBinary(
        kind: CoreKind.singBox,
        sourceFilePath: sbBin.path,
        versionLabel: 'v1.14.9',
      );
      await manager.setConfigMode(CoreConfigMode.native);
      final nativeFile = File(p.join(tmpDir.path, 'native-sb.json'));
      await nativeFile.writeAsString(
        '{"inbounds":[{"type":"mixed","listen":"127.0.0.1","listen_port":19123}],"outbounds":[{"type":"direct","tag":"direct"}]}',
      );
      await manager.setNativeConfigPath(CoreKind.singBox, nativeFile.path);

      final prepared = await manager.prepareExternalRuntimeConfig(
        targetCore: CoreKind.singBox,
      );
      expect(prepared.translation.success, isTrue);
      expect(prepared.listenPort, 19123);
      expect(prepared.runtimeConfigPath, isNotNull);
      expect(await File(prepared.runtimeConfigPath!).exists(), isTrue);

      final sw = await manager.switchCore(
        CoreKind.singBox,
        onApplyCore: (_, _) async {},
      );
      expect(sw.success, isTrue);
      expect(manager.state.activeCore, CoreKind.singBox);
      // ClashService must NOT receive sing-box.exe as an IPC core!
      expect(
        manager.resolveActiveExecutablePath(fallbackBundledPath: bundledCore.path),
        bundledCore.path,
      );

      // Re-initialize simulates cold boot with externalRunner not running:
      // must honestly fall back activeCore to Mihomo while preserving configMode & nativeConfigPaths.
      await manager.initialize();
      expect(manager.state.activeCore, CoreKind.mihomo);
      expect(manager.state.configMode, CoreConfigMode.native);
      expect(manager.state.nativeConfigPaths[CoreKind.singBox], nativeFile.path);
      expect(manager.state.lastError, contains('sing-box'));

      // Tamper with sing-box binary & verify check catches it on switch
      await File(manager.state.installed[CoreKind.singBox]!.filePath)
          .writeAsBytes(_fakePeBytes('tampered-sb'));
      final tamperSwitch = await manager.switchCore(CoreKind.singBox);
      expect(tamperSwitch.success, isFalse);
      expect(tamperSwitch.message, contains('SHA-256'));

      // Also verify Mihomo Smart cold-start tamper fallback warning survives UI refresh (initialize)
      final smartBin = File(p.join(tmpDir.path, 'smart-t.exe'));
      await smartBin.writeAsBytes(_fakePeBytes('smart-t-v1'));
      await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartBin.path,
        versionLabel: 'alpha-smart',
      );
      await manager.switchCore(
        CoreKind.mihomoSmart,
        onApplyCore: (_, _) async {},
      );
      await File(manager.state.installed[CoreKind.mihomoSmart]!.filePath)
          .writeAsBytes(_fakePeBytes('tampered-smart'));
      final ok = await manager.verifyActiveBinaryOrFallback();
      expect(ok, isFalse);
      expect(manager.state.activeCore, CoreKind.mihomo);
      expect(manager.state.lastError, contains('SHA-256'));
      await manager.initialize();
      expect(manager.state.lastError, contains('SHA-256'));
    });

    test('native mode blocks switchCore & rollbackToHistory BEFORE calling onApplyCore when config is unbound, missing, empty, or YAML', () async {
      final sbV1 = File(p.join(tmpDir.path, 'sb-nat-v1.exe'));
      final sbV2 = File(p.join(tmpDir.path, 'sb-nat-v2.exe'));
      await sbV1.writeAsBytes(_fakePeBytes('sb-nat-v1'));
      await sbV2.writeAsBytes(_fakePeBytes('sb-nat-v2'));
      await manager.importCoreBinary(
        kind: CoreKind.singBox,
        sourceFilePath: sbV1.path,
        versionLabel: 'v1.14.8',
      );
      await manager.importCoreBinary(
        kind: CoreKind.singBox,
        sourceFilePath: sbV2.path,
        versionLabel: 'v1.14.9',
      );
      final histId = manager.state.history.first.id;
      await manager.setConfigMode(CoreConfigMode.native);

      var applyCalled = false;
      Future<void> spyApply(CoreKind _, String _) async {
        applyCalled = true;
      }

      // 1. Unbound native path
      final r1 = await manager.switchCore(CoreKind.singBox, onApplyCore: spyApply);
      expect(r1.success, isFalse);
      expect(applyCalled, isFalse);

      // 2. Non-existent file
      await manager.setNativeConfigPath(
        CoreKind.singBox,
        p.join(tmpDir.path, 'does-not-exist.json'),
      );
      final r2 = await manager.switchCore(CoreKind.singBox, onApplyCore: spyApply);
      expect(r2.success, isFalse);
      expect(applyCalled, isFalse);

      // 3. Empty file
      final emptyFile = File(p.join(tmpDir.path, 'empty.json'))..writeAsStringSync('   ');
      await manager.setNativeConfigPath(CoreKind.singBox, emptyFile.path);
      final r3 = await manager.switchCore(CoreKind.singBox, onApplyCore: spyApply);
      expect(r3.success, isFalse);
      expect(applyCalled, isFalse);

      // 4. YAML file mistakenly bound in native mode (must NOT silently fall back to YAML!)
      final yamlFile = File(p.join(tmpDir.path, 'wrong.yaml'))
        ..writeAsStringSync('mixed-port: 7890\nproxies:\n  - {name: a, type: http, server: 127.0.0.1, port: 8080}\n');
      await manager.setNativeConfigPath(CoreKind.singBox, yamlFile.path);
      final r4 = await manager.switchCore(CoreKind.singBox, onApplyCore: spyApply);
      expect(r4.success, isFalse);
      expect(r4.compatibility?.errors.first, contains('JSON'));
      expect(applyCalled, isFalse);

      // 5. Same strict block on rollbackToHistory before calling onApplyCore
      final rb = await manager.rollbackToHistory(histId, onApplyCore: spyApply);
      expect(rb.success, isFalse);
      expect(applyCalled, isFalse);
      expect(manager.state.activeCore, CoreKind.mihomo);
    });

    test('ExternalCoreRunner builds exact whitelisted arguments for all 5 cores', () {
      expect(
        ExternalCoreRunner.buildCheckArgs(
          kind: CoreKind.singBox,
          configPath: 'c.json',
          workDir: 'w',
        ),
        ['check', '-c', 'c.json'],
      );
      expect(
        ExternalCoreRunner.buildCheckArgs(
          kind: CoreKind.xray,
          configPath: 'c.json',
          workDir: 'w',
        ),
        ['run', '-test', '-c', 'c.json'],
      );
      expect(
        ExternalCoreRunner.buildCheckArgs(
          kind: CoreKind.concord,
          configPath: 'c.yaml',
          workDir: 'w',
        ),
        ['-t', '-c', 'c.yaml'],
      );
      expect(
        ExternalCoreRunner.buildRunArgs(
          kind: CoreKind.mihomoSmart,
          configPath: 'c.yaml',
          workDir: 'w',
        ),
        ['-d', 'w', '-f', 'c.yaml'],
      );
      expect(
        ExternalCoreRunner.buildRunArgs(
          kind: CoreKind.concord,
          configPath: 'c.yaml',
          workDir: 'w',
        ),
        ['run', '-c', 'c.yaml', '-d', 'w'],
      );
    });
  });

  group('LIVE official sing-box v1.14.9 & Xray-core v26.11.9 real binary E2E', () {
    final smart = File(r'D:\tmp\islet-build-1218\smart-probe\mihomo-windows-amd64-v2-go125.exe');
    final singBoxExe = File(
      r'D:\tmp\islet-build-1218\phase4-probes\sing-box\sing-box-1.14.9-windows-amd64\sing-box.exe',
    );
    final xrayExe = File(
      r'D:\tmp\islet-build-1218\phase4-probes\xray\xray.exe',
    );

    Future<void> runLoopbackForwardingE2E({
      required CoreKind kind,
      required String binaryPath,
      required String expectedBody,
    }) async {
      final tmp = await Directory.systemTemp.createTemp('vynbox_live_${kind.id}_');
      final targetHits = <String>[];
      final upstreamHits = <String>[];

      // 1. Mock target HTTP server
      final targetSrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      targetSrv.listen((req) async {
        targetHits.add(req.uri.path);
        req.response
          ..statusCode = 200
          ..write(expectedBody);
        await req.response.close();
      });

      // 2. Mock upstream HTTP CONNECT proxy server
      final upSrv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      upSrv.listen((client) async {
        try {
          final buf = <int>[];
          final headerDone = Completer<int>();
          Socket? remote;
          late final StreamSubscription<List<int>> sub;
          sub = client.listen(
            (chunk) {
              if (!headerDone.isCompleted) {
                buf.addAll(chunk);
                final text = latin1.decode(buf);
                final endIdx = text.indexOf('\r\n\r\n');
                if (endIdx != -1) {
                  headerDone.complete(endIdx + 4);
                }
              } else {
                remote?.add(chunk);
              }
            },
            onError: (_) {
              if (!headerDone.isCompleted) headerDone.complete(-1);
              remote?.destroy();
            },
            onDone: () {
              if (!headerDone.isCompleted) headerDone.complete(-1);
              remote?.destroy();
            },
          );
          final bodyStart = await headerDone.future.timeout(
            const Duration(seconds: 5),
          );
          if (bodyStart < 0) {
            client.destroy();
            return;
          }
          final headText = latin1.decode(buf.sublist(0, bodyStart));
          final firstLine = headText.split('\r\n').first;
          upstreamHits.add(firstLine);

          if (firstLine.startsWith('CONNECT ')) {
            sub.pause();
            remote = await Socket.connect(
              InternetAddress.loopbackIPv4,
              targetSrv.port,
            );
            remote.listen(
              (data) => client.add(data),
              onDone: () => client.destroy(),
              onError: (_) => client.destroy(),
            );
            client.add(
              latin1.encode('HTTP/1.1 200 Connection Established\r\n\r\n'),
            );
            await client.flush();
            if (buf.length > bodyStart) {
              remote.add(buf.sublist(bodyStart));
            }
            sub.resume();
          } else {
            await sub.cancel();
            final httpClient = HttpClient();
            final outReq = await httpClient.get(
              '127.0.0.1',
              targetSrv.port,
              '/vynbox',
            );
            final outResp = await outReq.close();
            final body = await utf8.decodeStream(outResp);
            httpClient.close();
            client.add(
              utf8.encode(
                'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body',
              ),
            );
            await client.flush();
            await client.close();
          }
        } catch (_) {
          client.destroy();
        }
      });

      // Reserve free proxy listen port
      final probeSock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final proxyPort = probeSock.port;
      await probeSock.close();

      final probeSock2 = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final socksPort = probeSock2.port;
      await probeSock2.close();

      final yaml = '''
mixed-port: $proxyPort
allow-lan: false
mode: rule
proxies:
  - {name: up, type: http, server: 127.0.0.1, port: ${upSrv.port}}
proxy-groups:
  - {name: Proxy, type: select, proxies: [up]}
rules:
  - DOMAIN,blocked.invalid,REJECT
  - DOMAIN,allowed.invalid,Proxy
  - MATCH,Proxy
''';

      final translation = kind == CoreKind.mihomoSmart
          ? ConfigTranslationResult(
              targetCore:kind,configMode: CoreConfigMode.unified,success:true,
              outputContent:jsonEncode({
                ...jsonDecode(PackagedCore.prepare(kind,yaml,CoreConfigMode.unified)) as Map,
                'mixed-port':proxyPort,'allow-lan':false,
              }),
            )
          : kind == CoreKind.singBox
          ? UnifiedConfigAdapter.translateToSingBox(yaml, overrideMixedPort: proxyPort)
          : UnifiedConfigAdapter.translateToXray(
              yaml,
              overrideHttpPort: proxyPort,
              overrideSocksPort: socksPort,
            );
      expect(translation.success, isTrue, reason: '${translation.errors}');
      final cfgPath = p.join(tmp.path, '${kind.id}.json');
      await File(cfgPath).writeAsString(translation.outputContent!);

      final runner = ExternalCoreRunner();
      try {
        await runner.start(
          kind: kind,
          binaryPath: binaryPath,
          configPath: cfgPath,
          workDir: tmp.path,
          expectedListenPort: proxyPort,
        );
        expect(runner.isRunning, isTrue);

        // Forwarded request through proxy -> upstream -> target
        final client = HttpClient();
        client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
        final req = await client.getUrl(Uri.parse('http://allowed.invalid/vynbox'));
        final resp = await req.close().timeout(const Duration(seconds: 5));
        final body = await utf8.decodeStream(resp);
        expect(resp.statusCode, 200);
        expect(body, expectedBody);
        expect(targetHits, isNotEmpty);
        expect(upstreamHits.length, 1);

        // Rejected domain MUST NOT leak to upstream
        var blocked = false;
        try {
          final req2 = await client.getUrl(Uri.parse('http://blocked.invalid/deny'));
          final resp2 = await req2.close().timeout(const Duration(seconds: 5));
          if (resp2.statusCode >= 400) blocked = true;
        } catch (_) {
          blocked = true;
        }
        client.close(force: true);
        expect(blocked, isTrue, reason: 'blocked.invalid must be rejected by ${kind.displayName}');
        expect(
          upstreamHits.length,
          1,
          reason: 'blocked.invalid leaked to upstream on ${kind.displayName}: $upstreamHits',
        );
      } finally {
        await runner.stop();
        await upSrv.close();
        await targetSrv.close(force: true);
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      }
    }

    test('Smart CLI forwards allowed and rejects blocked requests',() async {
      expect(await CoreManager.computeFileSha256(smart.path),
          '25a9078b1fb792c37885ecae1641f04eca6d77a5ea5beba1aabdfa7f97fdc29c');
      await runLoopbackForwardingE2E(kind:CoreKind.mihomoSmart,binaryPath:smart.path,expectedBody:'VYNBOX_SMART_OK');
    },skip:!smart.existsSync());

    test(
      'sing-box v1.14.9 passes check, forwards allowed.invalid, and rejects blocked.invalid with zero leak',
      () async {
        await runLoopbackForwardingE2E(
          kind: CoreKind.singBox,
          binaryPath: singBoxExe.path,
          expectedBody: 'VYNBOX_SINGBOX_OK',
        );
      },
      skip: !singBoxExe.existsSync()
          ? 'Local sing-box probe binary not present'
          : false,
    );

    test(
      'sing-box v1.14.9 enforces MATCH,REJECT default-deny with zero upstream leak',
      () async {
        final tmp = await Directory.systemTemp.createTemp('vynbox_sb_match_reject_');
        final upstreamHits = <String>[];
        final upSrv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        upSrv.listen((c) {
          upstreamHits.add('HIT');
          c.destroy();
        });
        final probeSock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final proxyPort = probeSock.port;
        await probeSock.close();

        final yaml = '''
mixed-port: $proxyPort
allow-lan: false
mode: rule
proxies:
  - {name: up, type: http, server: 127.0.0.1, port: ${upSrv.port}}
proxy-groups:
  - {name: Proxy, type: select, proxies: [up]}
rules:
  - DOMAIN,only-allowed.invalid,Proxy
  - MATCH,REJECT
''';
        final tr = UnifiedConfigAdapter.translateToSingBox(
          yaml,
          overrideMixedPort: proxyPort,
        );
        expect(tr.success, isTrue);
        final cfgPath = p.join(tmp.path, 'sb-deny.json');
        await File(cfgPath).writeAsString(tr.outputContent!);

        final runner = ExternalCoreRunner();
        try {
          await runner.start(
            kind: CoreKind.singBox,
            binaryPath: singBoxExe.path,
            configPath: cfgPath,
            workDir: tmp.path,
            expectedListenPort: proxyPort,
          );
          final client = HttpClient();
          client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
          var rejected = false;
          try {
            final req = await client.getUrl(
              Uri.parse('http://unmatched.invalid/must-reject'),
            );
            final resp = await req.close().timeout(const Duration(seconds: 5));
            if (resp.statusCode >= 400) rejected = true;
          } catch (_) {
            rejected = true;
          }
          client.close(force: true);
          expect(rejected, isTrue, reason: 'MATCH,REJECT must reject unmatched traffic');
          expect(upstreamHits, isEmpty, reason: 'MATCH,REJECT must not leak to upstream');
        } finally {
          await runner.stop();
          await upSrv.close();
          if (await tmp.exists()) await tmp.delete(recursive: true);
        }
      },
      skip: !singBoxExe.existsSync()
          ? 'Local sing-box probe binary not present'
          : false,
    );

    test(
      'Xray-core v26.11.9 passes -test, forwards allowed.invalid, and rejects blocked.invalid with zero leak',
      () async {
        await runLoopbackForwardingE2E(
          kind: CoreKind.xray,
          binaryPath: xrayExe.path,
          expectedBody: 'VYNBOX_XRAY_OK',
        );
      },
      skip: !xrayExe.existsSync()
          ? 'Local xray probe binary not present'
          : false,
    );
  });
}
