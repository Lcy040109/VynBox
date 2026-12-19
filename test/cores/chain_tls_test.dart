import 'package:crypto/crypto.dart';

import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chain_loopback_test.dart' show Hop, binaries, loop, spare;

const openssl = r'C:\Program Files\Git\usr\bin\openssl.exe';

Future<(SecurityContext, File)> certificate(Directory dir) async {
  Future<void> run(List<String> args) async {
    final result = await Process.run(openssl, args, workingDirectory: dir.path);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  }

  await run([
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-days',
    '1',
    '-keyout',
    'ca.key',
    '-out',
    'ca.pem',
    '-subj',
    '/CN=VynBox test CA',
    '-addext',
    'basicConstraints=critical,CA:TRUE',
  ]);
  await run([
    'req',
    '-new',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-keyout',
    'test.key',
    '-out',
    'test.csr',
    '-subj',
    '/CN=proxy.invalid',
  ]);
  await File('${dir.path}/san.txt').writeAsString(
    'subjectAltName=DNS:proxy.invalid\nbasicConstraints=CA:FALSE\n',
  );
  await run([
    'x509',
    '-req',
    '-in',
    'test.csr',
    '-CA',
    'ca.pem',
    '-CAkey',
    'ca.key',
    '-CAcreateserial',
    '-days',
    '1',
    '-out',
    'test.pem',
    '-extfile',
    'san.txt',
  ]);
  final ca = File('${dir.path}/ca.pem');
  final leaf = File('${dir.path}/test.pem');
  await leaf.writeAsString(await ca.readAsString(), mode: FileMode.append);
  final ctx = SecurityContext()
    ..useCertificateChain(leaf.path)
    ..usePrivateKey('${dir.path}/test.key');
  return (ctx, ca);
}

/// Only trust the per-test certificate in this isolated core process.
String prepare(CoreKind core, String yaml, File? cert, int socksPort) {
  if (core.isMihomoFamily) {
    if (cert == null) return yaml;
    final der = base64.decode(
      cert.readAsLinesSync().where((l) => !l.startsWith('---')).join(),
    );
    final pin = sha256.convert(der);
    return yaml.replaceFirst('tls: true,', 'tls: true, fingerprint: "$pin",');
  }
  final result = core == CoreKind.singBox
      ? UnifiedConfigAdapter.translateToSingBox(yaml)
      : UnifiedConfigAdapter.translateToXray(
          yaml,
          overrideSocksPort: socksPort,
        );
  expect(result.success, isTrue, reason: result.errors.join());
  if (cert == null) return result.outputContent!;
  final map = jsonDecode(result.outputContent!) as Map;
  final middle = (map['outbounds'] as List)
      .cast<Map<String, Object?>>()
      .singleWhere((e) => e['tag'] == 'Middle');
  if (core == CoreKind.singBox) {
    (middle['tls'] as Map)['certificate_path'] = cert.path;
  } else {
    final tls = (middle['streamSettings'] as Map)['tlsSettings'] as Map;
    tls['certificates'] = [
      {'usage': 'verify', 'certificateFile': cert.path},
    ];
  }
  return jsonEncode(map);
}

Future<String> request(int port, int target) async {
  final client = await Socket.connect(loop, port);
  try {
    client.write(
      'GET http://$loop:$target/path HTTP/1.1\r\nHost: $loop:$target\r\nConnection: close\r\n\r\n',
    );
    await client.flush();
    return await utf8.decodeStream(client).timeout(const Duration(seconds: 12));
  } on SocketException {
    return '';
  } finally {
    client.destroy();
  }
}

void main() {
  for (final entry in binaries.entries) {
    final kind = entry.key;
    for (final mode in ['single', 'valid TLS', 'bad name', 'broken']) {
      final needsTls = mode == 'valid TLS' || mode == 'bad name';
      final missing =
          !File(entry.value).existsSync() ||
          (needsTls && !File(openssl).existsSync());
      test('$kind SOCKS5 $mode', () async {
        final dir = await Directory.systemTemp.createTemp('vyn_tls_');
        addTearDown(() => dir.delete(recursive: true));
        final events = <String>[];
        final target = await HttpServer.bind(loop, 0);
        addTearDown(() => target.close(force: true));
        target.listen((req) async {
          events.add(req.uri.path);
          req.response.write(
            'peer=${req.connectionInfo!.remoteAddress.address}',
          );
          await req.response.close();
        });
        final end = await ServerSocket.bind(loop, 0);
        addTearDown(end.close);
        Hop(end, 'socks5', events, target.port);
        final front = await ServerSocket.bind(loop, 0);
        addTearDown(front.close);
        final tls = needsTls ? await certificate(dir) : null;
        final middle = tls == null
            ? null
            : await SecureServerSocket.bind(loop, 0, tls.$1);
        if (middle != null) {
          addTearDown(middle.close);
          Hop(middle, 'https', events, end.port);
          Hop(front, 'socks5', events, middle.port);
        } else {
          front.listen((socket) {
            events.add('broken');
            socket.destroy();
          });
        }
        final port = await spare();
        final middleName = mode == 'bad name'
            ? 'wrong.invalid'
            : 'proxy.invalid';
        final yaml =
            '''
mixed-port: $port
allow-lan: false
mode: rule
proxies:
 - {name: Front, type: socks5, server: $loop, port: ${front.port}}
 - {name: Middle, type: http, server: $loop, port: ${middle?.port ?? 443}, tls: true, sni: $middleName, dialer-proxy: Front}
 - {name: End, type: socks5, server: $loop, port: ${end.port}${mode == 'single' ? '' : ', dialer-proxy: Middle'}}
rules: ["MATCH,End"]
''';
        final cfg = File(
          '${dir.path}/test.${kind.isMihomoFamily ? 'yaml' : 'json'}',
        );
        await cfg.writeAsString(prepare(kind, yaml, tls?.$2, await spare()));
        final runner = ExternalCoreRunner();
        addTearDown(runner.stop);
        await runner.start(
          kind: kind,
          binaryPath: entry.value,
          configPath: cfg.path,
          workDir: dir.path,
          expectedListenPort: port,
        );
        final response = await request(port, target.port);
        if (mode == 'bad name' || mode == 'broken') {
          expect(response, isNot(contains('peer=')));
          expect(events, isNotEmpty);
          expect(events, isNot(contains('/path')));
          expect(events, isNot(contains('https:${end.port}')));
          return;
        }
        expect(
          response,
          contains('peer=$loop'),
          reason: '$events ${runner.logs}',
        );
        expect(events, [
          if (middle != null) 'socks5:${middle.port}',
          if (middle != null) 'https:${end.port}',
          'socks5:${target.port}',
          '/path',
        ]);
      }, skip: missing ? 'Requires local test binaries' : null);
    }
  }
}
