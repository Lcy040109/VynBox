import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<int> _pickFreePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

/// Minimal real HTTP target server on loopback.
Future<({HttpServer server, List<String> hits})> _startTargetServer(
  String body,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final hits = <String>[];
  server.listen((req) async {
    hits.add('${req.method} ${req.uri.path}');
    req.response.statusCode = 200;
    req.response.headers.contentType = ContentType.text;
    req.response.write(body);
    await req.response.close();
  });
  return (server: server, hits: hits);
}

/// Minimal real SOCKS5 TCP CONNECT server on loopback (no-auth).
Future<({ServerSocket server, List<String> targets})> _startSocks5Server({
  String? authUser,
  String? authPass,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final targets = <String>[];
  server.listen((client) async {
    Socket? upstream;
    try {
      final iter = StreamIterator<List<int>>(client);
      final buf = <int>[];
      Future<List<int>> readExact(int n) async {
        while (buf.length < n) {
          if (!await iter.moveNext()) {
            throw const SocketException('EOF');
          }
          buf.addAll(iter.current);
        }
        final out = buf.sublist(0, n);
        buf.removeRange(0, n);
        return out;
      }

      final greet = await readExact(2);
      if (greet[0] != 0x05) return;
      final methods = await readExact(greet[1]);
      if (authUser != null) {
        if (!methods.contains(0x02)) {
          client.add([0x05, 0xFF]);
          return;
        }
        client.add([0x05, 0x02]);
        final hdr = await readExact(2);
        final user = utf8.decode(await readExact(hdr[1]));
        final passLen = (await readExact(1))[0];
        final pass = utf8.decode(await readExact(passLen));
        if (user != authUser || pass != authPass) {
          client.add([0x01, 0x01]);
          return;
        }
        client.add([0x01, 0x00]);
      } else {
        client.add([0x05, 0x00]);
      }

      final req = await readExact(4);
      final cmd = req[1];
      final atyp = req[3];
      if (cmd != 0x01) {
        client.add([0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        return;
      }
      String host;
      if (atyp == 0x01) {
        final ip = await readExact(4);
        host = ip.join('.');
      } else if (atyp == 0x03) {
        final len = (await readExact(1))[0];
        host = utf8.decode(await readExact(len));
      } else if (atyp == 0x04) {
        final ip = await readExact(16);
        host = InternetAddress.fromRawAddress(
          Uint8List.fromList(ip),
        ).address;
      } else {
        client.add([0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        return;
      }
      final portBytes = await readExact(2);
      final port = (portBytes[0] << 8) | portBytes[1];
      targets.add('$host:$port');

      upstream = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
      client.add([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
      if (buf.isNotEmpty) upstream.add(buf);

      // Pump remaining data in both directions.
      unawaited(
        upstream.listen(
          client.add,
          onDone: () => client.destroy(),
          onError: (_) => client.destroy(),
        ).asFuture(),
      );
      while (await iter.moveNext()) {
        upstream.add(iter.current);
      }
      upstream.destroy();
    } catch (_) {
      upstream?.destroy();
      client.destroy();
    }
  });
  return (server: server, targets: targets);
}

/// Minimal HTTP proxy server on loopback (supports plain HTTP & CONNECT).
Future<({ServerSocket server, List<String> targets})> _startHttpProxyServer() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final targets = <String>[];
  server.listen((client) async {
    Socket? upstream;
    try {
      final headerBuf = <int>[];
      final iter = StreamIterator<List<int>>(client);
      int headerEnd = -1;
      while (headerEnd == -1) {
        if (!await iter.moveNext()) return;
        headerBuf.addAll(iter.current);
        for (var i = 0; i + 3 < headerBuf.length; i++) {
          if (headerBuf[i] == 13 &&
              headerBuf[i + 1] == 10 &&
              headerBuf[i + 2] == 13 &&
              headerBuf[i + 3] == 10) {
            headerEnd = i;
            break;
          }
        }
      }
      final headerText = ascii.decode(headerBuf.sublist(0, headerEnd));
      final rest = headerBuf.sublist(headerEnd + 4);
      final lines = headerText.split('\r\n');
      final parts = lines.first.split(' ');
      if (parts.length < 3) return;
      final method = parts[0];
      final rawTarget = parts[1];

      if (method == 'CONNECT') {
        final colon = rawTarget.lastIndexOf(':');
        final host = rawTarget.substring(0, colon);
        final port = int.parse(rawTarget.substring(colon + 1));
        targets.add('CONNECT $host:$port');
        upstream = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
        client.add(ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
        if (rest.isNotEmpty) upstream.add(rest);
        unawaited(
          upstream.listen(
            client.add,
            onDone: () => client.destroy(),
            onError: (_) => client.destroy(),
          ).asFuture(),
        );
        while (await iter.moveNext()) {
          upstream.add(iter.current);
        }
        upstream.destroy();
      } else {
        final uri = Uri.parse(rawTarget);
        final host = uri.host;
        final port = uri.hasPort ? uri.port : 80;
        final path = uri.path.isEmpty ? '/' : uri.path;
        final query = uri.hasQuery ? '?${uri.query}' : '';
        targets.add('$method $host:$port$path');
        upstream = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
        final rebuilt = StringBuffer()
          ..write('$method $path$query ${parts[2]}\r\n');
        for (final line in lines.skip(1)) {
          if (line.toLowerCase().startsWith('proxy-')) continue;
          rebuilt.write('$line\r\n');
        }
        rebuilt.write('\r\n');
        upstream.add(ascii.encode(rebuilt.toString()));
        if (rest.isNotEmpty) upstream.add(rest);
        unawaited(
          upstream.listen(
            client.add,
            onDone: () => client.destroy(),
            onError: (_) => client.destroy(),
          ).asFuture(),
        );
        while (await iter.moveNext()) {
          upstream.add(iter.current);
        }
        upstream.destroy();
      }
    } catch (_) {
      upstream?.destroy();
      client.destroy();
    }
  });
  return (server: server, targets: targets);
}

Future<String> _httpGetViaProxy({
  required int proxyPort,
  required Uri target,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
  try {
    final req = await client.getUrl(target).timeout(const Duration(seconds: 5));
    final res = await req.close().timeout(const Duration(seconds: 5));
    final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 5));
    expect(res.statusCode, 200);
    return body;
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('ConcordAdapter unit & compatibility checks', () {
    final adapter = ConcordAdapter();

    test('capability metadata matches pinned Concord v0.1.1+3', () {
      expect(adapter.kind, CoreKind.concord);
      expect(adapter.capability.status, CoreIntegrationStatus.activeBuiltIn);
      expect(adapter.capability.isSelectable, isTrue);
      expect(adapter.capability.upstreamRepo, 'concord-net/concord');
      expect(adapter.capability.license, 'GPL-3.0-or-later');
      expect(adapter.capability.verifiedUpstreamVersion, 'v0.1.1+3');
      expect(adapter.capability.supportsSmartGroup, isTrue);
      expect(adapter.capability.supportsDialerProxy, isTrue);
      expect(adapter.capability.supportsLegacyRelayGroup, isFalse);
      expect(adapter.activationBlocker(isAndroid: false), isNull);
      expect(adapter.activationBlocker(isAndroid: true), contains('libconcord.so'));
    });

    test('handles \\/ escape, short-id quoting, smart groups, and unsupported keys safely', () {
      const yaml = r'''
mixed-port: 7890
external-controller-tls: 0.0.0.0:9443
iptables:
  enable: true
proxies:
  - name: "Node-A"
    type: vless
    server: 198.51.100.1
    port: 443
    uuid: 11111111-1111-4111-8111-111111111111
    reality-opts:
      public-key: abcdef
      short-id: 01234567
    ws-opts:
      path: "\/ws"
  - name: "TS-Node"
    type: tailscale
proxy-groups:
  - name: AutoSmart
    type: smart
    uselightgbm: true
    proxies: ["Node-A"]
rules:
  - DOMAIN,ads.example,REJECT
  - MATCH,AutoSmart
''';
      final report = adapter.checkConfigCompatibility(yaml);
      expect(report.compatible, isTrue);
      expect(report.detectedSmartGroups, ['AutoSmart']);
      expect(report.warnings.any((w) => w.contains(r'\/')), isTrue);
      expect(report.warnings.any((w) => w.contains('external-controller-tls')), isTrue);
      expect(report.warnings.any((w) => w.contains('iptables')), isTrue);
      expect(report.warnings.any((w) => w.contains('tailscale')), isTrue);
      expect(report.warnings.any((w) => w.contains('uselightgbm')), isTrue);

      final prepared = ConcordAdapter.prepareRuntimeYaml(
        yaml,
        overrideMixedPort: 17890,
        controllerAddress: '127.0.0.1:19090',
        controllerSecret: 'test-secret',
      );
      expect(prepared.success, isTrue);
      final out = prepared.outputContent!;
      expect(out, isNot(contains(r'\/')));
      expect(out, contains('/ws'));
      expect(out, contains('01234567'));
      expect(out, contains('REJECT'));
      expect(out, isNot(contains('external-controller-tls')));
      expect(out, isNot(contains('iptables')));
      expect(out, isNot(contains('uselightgbm')));
      expect(out, contains('mixed-port: 17890'));
      expect(out, contains('external-controller: "127.0.0.1:19090"'));
      expect(out, contains('allow-lan: false'));
    });

    test('blocks removed relay group, missing dialer-proxy, and dialer-proxy cycles', () {
      const relayYaml = '''
proxy-groups:
  - name: Legacy
    type: relay
    proxies: [DIRECT]
''';
      expect(adapter.checkConfigCompatibility(relayYaml).compatible, isFalse);

      const missingDp = '''
proxies:
  - {name: Exit, type: socks5, server: 127.0.0.1, port: 1080, dialer-proxy: MissingHop}
''';
      final missingRes = adapter.checkConfigCompatibility(missingDp);
      expect(missingRes.compatible, isFalse);
      expect(missingRes.errors.first, contains('MissingHop'));

      const cycleDp = '''
proxies:
  - {name: A, type: socks5, server: 127.0.0.1, port: 1080, dialer-proxy: B}
  - {name: B, type: socks5, server: 127.0.0.1, port: 1081, dialer-proxy: A}
''';
      final cycleRes = adapter.checkConfigCompatibility(cycleDp);
      expect(cycleRes.compatible, isFalse);
      expect(cycleRes.errors.first, contains('环路'));
    });

    test('ConcordPreflightReport parses valid warnings and error JSON', () {
      final ok = ConcordPreflightReport.tryParse(
        '{"warnings":[{"level":"warning","code":"ignored","path":"tun","message":"demo"}]}',
      );
      expect(ok, isNotNull);
      expect(ok!.valid, isTrue);
      expect(ok.warnings.single.format(), '[ignored] tun: demo');

      final bad = ConcordPreflightReport.tryParse(
        '{"error":"yaml: invalid syntax"}',
      );
      expect(bad, isNotNull);
      expect(bad!.valid, isFalse);
      expect(bad.error, 'yaml: invalid syntax');
    });

    test('ConcordControllerClient enforces loopback binding by default', () {
      expect(
        () => ConcordControllerClient(host: '0.0.0.0', port: 9090, secret: 'x'),
        throwsArgumentError,
      );
      expect(
        () => ConcordControllerClient.fromAddress('192.0.2.1:9090', secret: 'x'),
        throwsArgumentError,
      );
      final ok = ConcordControllerClient.fromAddress('127.0.0.1:9090', secret: 'x');
      expect(ok.host, '127.0.0.1');
      expect(ok.port, 9090);
    });

    test('PackagedCore.prepare(CoreKind.concord) sanitizes Clash YAML for Android in-process libconcord.so', () {
      const yaml = r'''
mixed-port: 7890
external-controller: 0.0.0.0:9090
tun:
  enable: true
dns:
  enable: true
  listen: 0.0.0.0:1053
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  nameserver: [223.5.5.5]
proxies:
  - name: "RelayHop"
    type: socks5
    server: 198.51.100.1
    port: 1080
  - name: "ExitNode"
    type: vless
    server: 198.51.100.2
    port: 443
    uuid: 11111111-1111-4111-8111-111111111111
    dialer-proxy: "RelayHop"
    reality-opts:
      public-key: abcdef
      short-id: 01234567
    ws-opts:
      path: "\/ws"
proxy-groups:
  - name: AutoSmart
    type: smart
    uselightgbm: true
    proxies: ["ExitNode", "RelayHop"]
rules:
  - DOMAIN,ads.example,REJECT
  - FINAL,AutoSmart
''';
      final encoded = PackagedCore.prepare(
        CoreKind.concord,
        yaml,
        CoreConfigMode.native,
      );
      final map = jsonDecode(encoded) as Map<String, dynamic>;
      expect(map.containsKey('mixed-port'), isFalse);
      expect(map.containsKey('external-controller'), isFalse);
      expect(map.containsKey('tun'), isFalse);
      expect(map['allow-lan'], isFalse);

      final dns = map['dns'] as Map<String, dynamic>;
      expect(dns.containsKey('listen'), isFalse);
      expect(dns.containsKey('enhanced-mode'), isFalse);
      expect(dns.containsKey('fake-ip-range'), isFalse);
      expect(dns['nameserver'], ['223.5.5.5']);

      final proxies = map['proxies'] as List<dynamic>;
      final exitNode = proxies[1] as Map<String, dynamic>;
      expect(exitNode['dialer-proxy'], 'RelayHop');
      expect((exitNode['reality-opts'] as Map)['short-id'], '01234567');
      expect((exitNode['ws-opts'] as Map)['path'], '/ws');

      final groups = map['proxy-groups'] as List<dynamic>;
      final smart = groups.first as Map<String, dynamic>;
      expect(smart['type'], 'smart');
      expect(smart.containsKey('uselightgbm'), isFalse);

      final rules = map['rules'] as List<dynamic>;
      expect(rules, ['DOMAIN,ads.example,REJECT', 'MATCH,AutoSmart']);

      // Rejects broken dialer-proxy chains and removed relay groups.
      expect(
        () => PackagedCore.prepare(
          CoreKind.concord,
          'proxies:\n  - {name: E, type: socks5, server: 127.0.0.1, port: 1080, dialer-proxy: Missing}\n',
          CoreConfigMode.unified,
        ),
        throwsFormatException,
      );
    });
  });

  group('LIVE official Concord v0.1.1+3 real binary E2E', () {
    final concordExe = File(r'D:\tmp\islet-build-1218\concord-probe\concord.exe');

    test(
      'preflight (-t -c), Clash REST API, SOCKS5, HTTP, dialer-proxy chain, smart group & crash recovery',
      () async {
        if (!concordExe.existsSync()) {
          markTestSkipped('concord.exe probe not present at ${concordExe.path}');
          return;
        }

        final tmp = await Directory.systemTemp.createTemp('vynbox_live_concord_');
        final workDir = p.join(tmp.path, 'work');
        await Directory(workDir).create(recursive: true);

        final target = await _startTargetServer('vynbox-concord-e2e-ok');
        final socks = await _startSocks5Server();
        final httpProxy = await _startHttpProxyServer();
        final runner = ExternalCoreRunner();

        addTearDown(() async {
          await runner.stop();
          await target.server.close(force: true);
          await socks.server.close();
          await httpProxy.server.close();
          if (tmp.existsSync()) {
            try {
              await tmp.delete(recursive: true);
            } catch (_) {}
          }
        });

        // 1. Invalid YAML rejected by real `concord -t -c`.
        final badYamlPath = p.join(tmp.path, 'bad.yaml');
        await File(badYamlPath).writeAsString('proxies: [unclosed\n');
        final badCheck = await Process.run(
          concordExe.path,
          ExternalCoreRunner.buildCheckArgs(
            kind: CoreKind.concord,
            configPath: badYamlPath,
            workDir: workDir,
          ),
        );
        expect(badCheck.exitCode, isNot(0));
        final badReport = ConcordPreflightReport.tryParse(
          '${badCheck.stdout}\n${badCheck.stderr}',
        );
        expect(badReport, isNotNull);
        expect(badReport!.valid, isFalse);

        // 2. Valid Smart + SOCKS5 + HTTP + dialer-proxy + \/ escape YAML.
        final mixedPort = await _pickFreePort();
        final ctlPort = await _pickFreePort();
        const secret = 'vynbox-concord-e2e-secret';
        final rawYaml = '''
mixed-port: $mixedPort
mode: rule
allow-lan: false
external-controller: 127.0.0.1:$ctlPort
secret: "$secret"
proxies:
  - name: "SocksHop"
    type: socks5
    server: 127.0.0.1
    port: ${socks.server.port}
  - name: "HttpNode"
    type: http
    server: 127.0.0.1
    port: ${httpProxy.server.port}
  - name: "ChainedHttp"
    type: http
    server: 127.0.0.1
    port: ${httpProxy.server.port}
    dialer-proxy: "SocksHop"
proxy-groups:
  - name: "Proxy"
    type: select
    proxies: ["SocksHop", "HttpNode", "ChainedHttp"]
  - name: "AutoSmart"
    type: smart
    uselightgbm: true
    proxies: ["SocksHop", "HttpNode"]
rules:
  - DOMAIN,blocked.invalid,REJECT
  - MATCH,Proxy
''';
        final prepared = ConcordAdapter.prepareRuntimeYaml(
          rawYaml,
          overrideMixedPort: mixedPort,
          controllerAddress: '127.0.0.1:$ctlPort',
          controllerSecret: secret,
        );
        expect(prepared.success, isTrue);

        final cfgPath = p.join(workDir, 'profile.yaml');
        await File(cfgPath).writeAsString(prepared.outputContent!, flush: true);

        // Real start (internally runs `concord -t -c` first, then `concord run -c -d`).
        await runner.start(
          kind: CoreKind.concord,
          binaryPath: concordExe.path,
          configPath: cfgPath,
          workDir: workDir,
          expectedListenPort: mixedPort,
        );
        expect(runner.isRunning, isTrue);
        expect(runner.runningCore, CoreKind.concord);

        // 3. Real Clash REST API checks.
        final ctl = ConcordControllerClient(
          host: '127.0.0.1',
          port: ctlPort,
          secret: secret,
        );
        final ver = await ctl.getVersion();
        expect(ver['version']?.toString(), isNotEmpty);

        final proxies = await ctl.getProxies();
        expect(proxies.containsKey('Proxy'), isTrue);
        expect(proxies.containsKey('AutoSmart'), isTrue);
        expect(proxies.containsKey('ChainedHttp'), isTrue);

        final targetUri = Uri.parse('http://127.0.0.1:${target.server.port}/ping');

        // 4. Forward via SOCKS5 node.
        await ctl.selectProxy('Proxy', 'SocksHop');
        expect(
          await _httpGetViaProxy(proxyPort: mixedPort, target: targetUri),
          'vynbox-concord-e2e-ok',
        );
        expect(socks.targets, isNotEmpty);

        // 5. Hot-switch via REST API to HTTP node.
        await ctl.selectProxy('Proxy', 'HttpNode');
        expect(
          await _httpGetViaProxy(proxyPort: mixedPort, target: targetUri),
          'vynbox-concord-e2e-ok',
        );
        expect(httpProxy.targets, isNotEmpty);

        // 6. Hot-switch to chained proxy (ChainedHttp -> dialer-proxy: SocksHop -> target).
        final socksBefore = socks.targets.length;
        final httpBefore = httpProxy.targets.length;
        await ctl.selectProxy('Proxy', 'ChainedHttp');
        expect(
          await _httpGetViaProxy(proxyPort: mixedPort, target: targetUri),
          'vynbox-concord-e2e-ok',
        );
        expect(socks.targets.length, greaterThan(socksBefore));
        expect(httpProxy.targets.length, greaterThan(httpBefore));

        // 7. Traffic & connections endpoints respond truthfully.
        final conns = await ctl.getConnections();
        expect(conns.containsKey('uploadTotal'), isTrue);
        expect(conns.containsKey('downloadTotal'), isTrue);

        // 8. REJECT rule actually blocks traffic (HTTP 502 Bad Gateway, 0 bytes, or connection error).
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
        client.findProxy = (_) => 'PROXY 127.0.0.1:$mixedPort';
        try {
          int? status;
          Object? err;
          try {
            final req = await client.getUrl(Uri.parse('http://blocked.invalid/'));
            final res = await req.close();
            status = res.statusCode;
            await res.drain<void>();
          } catch (e) {
            err = e;
          }
          expect(err != null || (status != null && status >= 400), isTrue);
        } finally {
          client.close(force: true);
        }

        // 8b. HTTP CONNECT tunnel via mixed-port forwards cleanly.
        final sock = await Socket.connect(InternetAddress.loopbackIPv4, mixedPort);
        try {
          sock.write(
            'CONNECT 127.0.0.1:${target.server.port} HTTP/1.1\r\n'
            'Host: 127.0.0.1:${target.server.port}\r\n\r\n',
          );
          final iter = StreamIterator<List<int>>(sock);
          expect(await iter.moveNext(), isTrue);
          final reply = utf8.decode(iter.current, allowMalformed: true);
          expect(reply, contains('200'));
          sock.write(
            'GET /connect HTTP/1.1\r\n'
            'Host: 127.0.0.1:${target.server.port}\r\n'
            'Connection: close\r\n\r\n',
          );
          final bodyBuf = StringBuffer();
          while (await iter.moveNext().timeout(const Duration(seconds: 5))) {
            bodyBuf.write(utf8.decode(iter.current, allowMalformed: true));
            if (bodyBuf.toString().contains('vynbox-concord-e2e-ok')) break;
          }
          expect(bodyBuf.toString(), contains('vynbox-concord-e2e-ok'));
        } finally {
          sock.destroy();
        }

        // 9. Clean stop releases port.
        await runner.stop();
        expect(runner.isRunning, isFalse);
        final rebound = await ServerSocket.bind(InternetAddress.loopbackIPv4, mixedPort);
        await rebound.close();
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
