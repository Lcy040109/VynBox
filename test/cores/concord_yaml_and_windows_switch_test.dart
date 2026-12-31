import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Starts a real loopback HTTP origin server returning a deterministic payload.
Future<({HttpServer server, int port})> _startEchoServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.text
      ..write('VYNBOX_E2E_OK:${req.uri.path}');
    await req.response.close();
  });
  return (server: server, port: server.port);
}

/// Starts a minimal real raw-TCP HTTP CONNECT + forward proxy on loopback so
/// every core (`Concord`, `Mihomo Smart`, `sing-box`, `Xray-core`) has a real
/// standards-compliant upstream `type: http` proxy without `dart:io` HttpServer
/// CONNECT quirks.
Future<({ServerSocket server, int port, List<String> seenTargets})>
    _startUpstreamHttpProxy() async {
  final seen = <String>[];
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((clientSock) {
    final buf = <int>[];
    Socket? upstream;
    var established = false;
    clientSock.listen(
      (chunk) async {
        if (established) {
          upstream?.add(chunk);
          return;
        }
        buf.addAll(chunk);
        final text = utf8.decode(buf, allowMalformed: true);
        final hdrEnd = text.indexOf('\r\n\r\n');
        if (hdrEnd < 0) return;
        final headerBlock = text.substring(0, hdrEnd);
        final remainder = buf.sublist(hdrEnd + 4);
        final firstLine = headerBlock.split('\r\n').first.trim();
        final parts = firstLine.split(' ');
        if (parts.length < 2) {
          clientSock.destroy();
          return;
        }
        final method = parts[0].toUpperCase();
        final target = parts[1];
        try {
          if (method == 'CONNECT') {
            seen.add('CONNECT:$target');
            final colon = target.lastIndexOf(':');
            final host = target.substring(0, colon);
            final port = int.parse(target.substring(colon + 1));
            upstream = await Socket.connect(host, port);
            established = true;
            clientSock.add(
              utf8.encode('HTTP/1.1 200 Connection Established\r\n\r\n'),
            );
            if (remainder.isNotEmpty) upstream!.add(remainder);
            upstream!.listen(
              clientSock.add,
              onDone: () => clientSock.destroy(),
              onError: (_) => clientSock.destroy(),
            );
            return;
          }
          // Plain HTTP forward request (`GET http://host:port/path HTTP/1.1`)
          final uri = Uri.parse(target);
          seen.add('$method:$target');
          upstream = await Socket.connect(uri.host, uri.hasPort ? uri.port : 80);
          established = true;
          final pathAndQuery = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
          final lines = headerBlock.split('\r\n');
          final rebuilt = StringBuffer()
            ..write('$method ${pathAndQuery.isEmpty ? '/' : pathAndQuery} HTTP/1.1\r\n');
          for (var i = 1; i < lines.length; i++) {
            final l = lines[i];
            if (l.toLowerCase().startsWith('proxy-connection:')) continue;
            rebuilt.write('$l\r\n');
          }
          rebuilt.write('Connection: close\r\n\r\n');
          upstream!.add(utf8.encode(rebuilt.toString()));
          if (remainder.isNotEmpty) upstream!.add(remainder);
          upstream!.listen(
            clientSock.add,
            onDone: () => clientSock.destroy(),
            onError: (_) => clientSock.destroy(),
          );
        } catch (_) {
          try {
            clientSock.add(utf8.encode('HTTP/1.1 502 Bad Gateway\r\n\r\n'));
          } catch (_) {}
          clientSock.destroy();
        }
      },
      onDone: () => upstream?.destroy(),
      onError: (_) => upstream?.destroy(),
    );
  });
  return (server: server, port: server.port, seenTargets: seen);
}

/// Sends a real HTTP GET through the local proxy listening on 127.0.0.1:[proxyPort]
/// targeting `http://127.0.0.1:[originPort]/vynbox-live` and returns the body.
Future<String> _httpGetViaProxy({
  required int proxyPort,
  required int originPort,
  required String marker,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
  try {
    final req = await client
        .getUrl(Uri.parse('http://127.0.0.1:$originPort/$marker'))
        .timeout(const Duration(seconds: 6));
    final res = await req.close().timeout(const Duration(seconds: 6));
    final body = await res
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw HttpException('Proxy HTTP ${res.statusCode} [$marker]: $body');
    }
    return body;
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('Concord YAML 1.1 merge keys, path confinement, FINAL & Smart adaptation', () {
    const complexClashYaml = '''
p-base: &p_base
  type: http
  server: 127.0.0.1
p-extra: &p_extra
  server: 198.51.100.99
  udp: true
rp-base: &rp_base
  type: http
  behavior: domain
  interval: 86400

mixed-port: 7890
external-ui: C:\\nonexistent\\dashboard
external-ui-url: https://example.invalid/ui.zip
dns:
  enable: true
  listen: 0.0.0.0:53
  nameserver:
    - 223.5.5.5
ntp:
  enable: true
  write-to-system: true
proxies:
  - name: AnchorNode
    <<: [*p_base, *p_extra]
    port: 18080
proxy-groups:
  - name: SmartAuto
    type: smart
    uselightgbm: true
    proxies:
      - AnchorNode
      - DIRECT
rule-providers:
  reject_ads:
    <<: *rp_base
    url: https://example.invalid/reject.yaml
    path: ../ruleset/reject.yaml
  cn_local:
    <<: *rp_base
    url: https://example.invalid/cn.yaml
    path: /etc/clash/cn.yaml
rules:
  - DOMAIN,ads.invalid,REJECT
  - GEOIP,CN,DIRECT
  - FINAL,SmartAuto
''';

    test('YamlSafeSerializer expands single and list << merge keys without emitting literal "<<"', () {
      final prepared = ConcordAdapter.prepareRuntimeYaml(
        complexClashYaml,
        overrideMixedPort: 17890,
        overrideMode: 'rule',
        controllerAddress: '127.0.0.1:19090',
        controllerSecret: 'secret123',
      );
      expect(prepared.success, isTrue, reason: prepared.errors.join('; '));
      final out = prepared.outputContent!;

      // No broken quoted "<<" merge key left behind!
      expect(out, isNot(contains('"<<"')));
      // First anchor in list (*p_base) takes precedence over *p_extra for `server`
      expect(out, contains('type: "http"'));
      expect(out, contains('server: "127.0.0.1"'));
      expect(out, contains('udp: true'));
      expect(out, contains('port: 18080'));
      // Out-of-home external-ui stripped, provider paths remapped inside home dir
      expect(out, isNot(contains('external-ui')));
      expect(out, isNot(contains('../ruleset/reject.yaml')));
      expect(out, isNot(contains('/etc/clash/cn.yaml')));
      expect(out, contains('providers/rule/reject_ads.yaml'));
      expect(out, contains('providers/rule/cn_local.yaml'));
      // FINAL normalized to MATCH, REJECT preserved, privileged DNS :53 stripped, NTP system write off
      expect(out, contains('"MATCH,SmartAuto"'));
      expect(out, isNot(contains('"FINAL,SmartAuto"')));
      expect(out, contains('"DOMAIN,ads.invalid,REJECT"'));
      expect(out, isNot(contains('0.0.0.0:53')));
      expect(out, contains('write-to-system: false'));
      expect(out, isNot(contains('uselightgbm')));
      // User original YAML string untouched
      expect(complexClashYaml, contains('FINAL,SmartAuto'));
      expect(complexClashYaml, contains('../ruleset/reject.yaml'));
    });

    test('Android PackagedCore.prepare(CoreKind.concord) also expands << merge keys and sanitizes provider paths', () {
      final preparedJson = PackagedCore.prepare(
        CoreKind.concord,
        complexClashYaml,
        CoreConfigMode.unified,
      );
      final map = jsonDecode(preparedJson) as Map<String, dynamic>;
      final proxies = (map['proxies'] as List).cast<Map<String, dynamic>>();
      expect(proxies.first['type'], 'http');
      expect(proxies.first['server'], '127.0.0.1');
      expect(proxies.first.containsKey('<<'), isFalse);
      final rp = map['rule-providers'] as Map<String, dynamic>;
      expect((rp['reject_ads'] as Map)['path'], 'providers/rule/reject_ads.yaml');
      expect((rp['cn_local'] as Map)['path'], 'providers/rule/cn_local.yaml');
      expect((map['rules'] as List).last, 'MATCH,SmartAuto');
      expect((map['ntp'] as Map)['write-to-system'], isFalse);
    });

    test('sing-box and Xray unified translation expand << merge keys and accept FINAL rules', () {
      final sb = UnifiedConfigAdapter.translateToSingBox(
        complexClashYaml,
        overrideMixedPort: 17891,
      );
      expect(sb.success, isTrue, reason: sb.errors.join('; '));
      expect(sb.translatedNodes, contains('AnchorNode'));
      final xr = UnifiedConfigAdapter.translateToXray(
        complexClashYaml,
        overrideHttpPort: 17892,
      );
      expect(xr.success, isTrue, reason: xr.errors.join('; '));
      expect(xr.translatedNodes, contains('AnchorNode'));
    });

    test('CoreManager.prepareExternalRuntimeConfig allows safe real-world Clash profiles with GEOIP/Smart warnings', () async {
      final tmpDir = await Directory.systemTemp.createTemp('vynbox_ext_cfg_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final fakeExe = File(p.join(tmpDir.path, 'VynBoxCore.exe'));
      await fakeExe.writeAsBytes([77, 90, ...List.filled(128, 32)]);
      final mgr = CoreManager(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: fakeExe.path,
        isAndroid: false,
        isWindowsOverride: true,
      );
      await mgr.initialize();

      for (final kind in [CoreKind.singBox, CoreKind.xray]) {
        final prepared = await mgr.prepareExternalRuntimeConfig(
          targetCore: kind,
          activeProfileYaml: complexClashYaml,
          overridePort: 17910,
        );
        expect(
          prepared.translation.success,
          isTrue,
          reason: '${kind.displayName}: ${prepared.translation.errors}',
        );
        expect(prepared.runtimeConfigPath, isNotNull);
        expect(prepared.translation.warnings, isNotEmpty);
      }
    });

    test('OpenWrt init.d/vynbox avoids out-of-home Concord symlinks and builds a safe runtime copy', () {
      final initScript = File('openwrt-vynbox/rootfs/etc/init.d/vynbox')
          .readAsStringSync();
      expect(initScript, contains('start_concord_service()'));
      expect(initScript, contains('cp -f "/etc/vynbox/\$_geo" "\$_work/\$_geo"'));
      expect(initScript, contains('Country.mmdb'));
      expect(initScript, contains('_runtime="\$_work/runtime.yaml"'));
      expect(initScript, contains('FINAL'));
      expect(initScript, contains('external-ui'));
    });
  });

  // Live Windows 5-Core End-to-End Test using the ACTUAL shipped binaries!
  final winDir = Directory(
    Platform.environment['VYNBOX_LIVE_WIN_DIR'] ?? r'D:\tmp\v223-win-test\VynBox',
  );
  final concordExe = File(p.join(winDir.path, 'cores', 'concord.exe'));
  final smartExe = File(p.join(winDir.path, 'cores', 'mihomo-smart.exe'));
  final singBoxExe = File(p.join(winDir.path, 'cores', 'sing-box.exe'));
  final xrayExe = File(p.join(winDir.path, 'cores', 'xray.exe'));
  final mihomoExe = File(p.join(winDir.path, 'VynBoxCore.exe'));
  final hasAllFiveWindowsBinaries = Platform.isWindows &&
      concordExe.existsSync() &&
      smartExe.existsSync() &&
      singBoxExe.existsSync() &&
      xrayExe.existsSync() &&
      mihomoExe.existsSync();

  group(
    'LIVE Windows 5-Core E2E: startup, real proxy traffic, hot switching & automatic rollback',
    () {
      test('All 5 shipped Windows binaries pass real executable probe and real proxy traffic + hot switch on same port + rollback', () async {
        final tmpDir = await Directory.systemTemp.createTemp('vynbox_live_5core_');
        final origin = await _startEchoServer();
        final upstream = await _startUpstreamHttpProxy();
        final portProbe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final sharedPort = portProbe.port;
        await portProbe.close();

        final mgr = CoreManager(
          storageRootDir: p.join(tmpDir.path, 'cores'),
          bundledMihomoPath: mihomoExe.path,
          isAndroid: false,
          isWindowsOverride: true,
        );

        try {
          await mgr.initialize();
          // Verify all 5 bundled cores were discovered & SHA-256 verified automatically!
          expect(mgr.state.installed.keys.toSet(), CoreKind.values.toSet());
          expect(mgr.state.activeCore, CoreKind.concord);

          // 1. Verify binary executable probe on all 4 CLI cores (and Mihomo file exists)
          for (final kind in [
            CoreKind.concord,
            CoreKind.mihomoSmart,
            CoreKind.singBox,
            CoreKind.xray,
          ]) {
            final probe = await mgr.externalRunner.probeBinaryExecutable(
              kind: kind,
              binaryPath: mgr.state.installed[kind]!.filePath,
            );
            expect(probe.valid, isTrue, reason: '${kind.displayName}: ${probe.output}');
          }

          // Realistic Clash YAML with YAML 1.1 merge keys, Smart group, FINAL rule,
          // out-of-home external-ui, privileged DNS :53, GEOIP,CN, and REJECT!
          final liveYaml = '''
p-http: &p_http
  type: http
  server: 127.0.0.1
mixed-port: $sharedPort
external-ui: C:\\nonexistent\\ui
dns:
  enable: true
  listen: 0.0.0.0:53
  nameserver: [223.5.5.5]
ntp:
  enable: true
  write-to-system: true
proxies:
  - name: LocalUpstream
    <<: *p_http
    port: ${upstream.port}
proxy-groups:
  - name: SmartAuto
    type: smart
    uselightgbm: true
    proxies:
      - LocalUpstream
rules:
  - DOMAIN,blocked.invalid,REJECT
  - GEOIP,CN,DIRECT
  - FINAL,SmartAuto
''';

          // Helper that applies any of the 4 standalone cores onto `sharedPort`
          Future<void> applyExternalCore(CoreKind target, String binPath) async {
            if (target == CoreKind.concord) {
              final prep = await mgr.prepareConcordRuntimeConfig(
                activeProfileYaml: liveYaml,
                overridePort: sharedPort,
                overrideMode: 'rule',
                enableTun: false,
              );
              expect(prep.translation.success, isTrue, reason: prep.translation.errors.join('; '));
              final ctl = ConcordControllerClient.fromAddress(
                prep.controllerAddress!,
                secret: prep.controllerSecret!,
              );
              await mgr.externalRunner.start(
                kind: CoreKind.concord,
                binaryPath: binPath,
                configPath: prep.runtimeConfigPath!,
                workDir: prep.workDir!,
                expectedListenPort: sharedPort,
                concordController: ctl,
              );
              mgr.concordController = ctl;
              return;
            }
            mgr.concordController = null;
            if (target == CoreKind.mihomoSmart) {
              final dir = await Directory(p.join(mgr.storageRootDir, 'smart')).create(recursive: true);
              final file = File(p.join(dir.path, 'profile.yaml'));
              await file.writeAsString(
                PackagedCore.prepareSmartYaml(liveYaml, mixedPort: sharedPort),
                flush: true,
              );
              await mgr.externalRunner.start(
                kind: CoreKind.mihomoSmart,
                binaryPath: binPath,
                configPath: file.path,
                workDir: dir.path,
                expectedListenPort: sharedPort,
              );
              return;
            }
            if (target == CoreKind.singBox || target == CoreKind.xray) {
              final prep = await mgr.prepareExternalRuntimeConfig(
                targetCore: target,
                activeProfileYaml: liveYaml,
                overridePort: sharedPort,
              );
              expect(prep.translation.success, isTrue, reason: prep.translation.errors.join('; '));
              await mgr.externalRunner.start(
                kind: target,
                binaryPath: binPath,
                configPath: prep.runtimeConfigPath!,
                workDir: p.dirname(prep.runtimeConfigPath!),
                expectedListenPort: sharedPort,
              );
              return;
            }
            // Mihomo IPC core: verify stop of external runner frees sharedPort cleanly.
            await mgr.externalRunner.stop();
          }

          // 2. Start Concord on complex YAML and verify REAL proxied HTTP traffic!
          await applyExternalCore(CoreKind.concord, concordExe.path);
          final beforeConcord = upstream.seenTargets.length;
          final concordBody = await _httpGetViaProxy(
            proxyPort: sharedPort,
            originPort: origin.port,
            marker: 'via-concord',
          );
          expect(concordBody, 'VYNBOX_E2E_OK:/via-concord');
          expect(
            upstream.seenTargets.length,
            greaterThan(beforeConcord),
            reason: 'Concord traffic did not traverse LocalUpstream proxy!',
          );
          expect(
            upstream.seenTargets.last,
            contains('127.0.0.1:${origin.port}'),
          );

          // 3. Hot-switch across ALL 5 cores on the SAME sharedPort!
          for (final target in [
            CoreKind.mihomoSmart,
            CoreKind.singBox,
            CoreKind.xray,
            CoreKind.mihomo,
            CoreKind.concord,
          ]) {
            final res = await mgr.switchCore(
              target,
              activeProfileYaml: target == CoreKind.mihomo ? null : liveYaml,
              allowMissingProfileWhenIdle: target == CoreKind.mihomo,
              onApplyCore: applyExternalCore,
            );
            expect(
              res.success,
              isTrue,
              reason: 'Switch to ${target.displayName} failed: ${res.message}',
            );
            expect(mgr.state.activeCore, target);

            if (target != CoreKind.mihomo) {
              final marker = 'via-${target.id}';
              final beforeCount = upstream.seenTargets.length;
              final body = await _httpGetViaProxy(
                proxyPort: sharedPort,
                originPort: origin.port,
                marker: marker,
              );
              expect(body, 'VYNBOX_E2E_OK:/$marker');
              expect(
                upstream.seenTargets.length,
                greaterThan(beforeCount),
                reason: '${target.displayName} did not route through upstream proxy!',
              );
              expect(
                upstream.seenTargets.last,
                contains('127.0.0.1:${origin.port}'),
              );
            }
          }

          // 4. Verify automatic rollback when switching from running Concord to a failing target!
          var failOnce = true;
          final failedSwitch = await mgr.switchCore(
            CoreKind.singBox,
            activeProfileYaml: liveYaml,
            onApplyCore: (target, binPath) async {
              if (target == CoreKind.singBox && failOnce) {
                failOnce = false;
                await mgr.externalRunner.stop();
                throw StateError('模拟目标内核启动失败');
              }
              await applyExternalCore(target, binPath);
            },
          );
          expect(failedSwitch.success, isFalse);
          expect(failedSwitch.rolledBack, isTrue);
          expect(mgr.state.activeCore, CoreKind.concord);

          // Confirm Concord was truly restored and still proxies live traffic!
          final restoredBody = await _httpGetViaProxy(
            proxyPort: sharedPort,
            originPort: origin.port,
            marker: 'after-rollback-concord',
          );
          expect(restoredBody, 'VYNBOX_E2E_OK:/after-rollback-concord');
        } finally {
          await mgr.externalRunner.stop();
          await origin.server.close(force: true);
          await upstream.server.close();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        }
      }, timeout: const Timeout(Duration(seconds: 120)));
    },
    skip: !hasAllFiveWindowsBinaries,
  );
}
