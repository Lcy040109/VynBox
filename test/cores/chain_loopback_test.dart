import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter_test/flutter_test.dart';

const root = String.fromEnvironment(
  'VYNBOX_PROBE_ROOT',
  defaultValue: r'D:\tmp\islet-build-1218',
);
const binaries = {
  CoreKind.mihomo: '$root\\mihomo-windows-amd64-compatible.exe',
  CoreKind.singBox:
      '$root\\phase4-probes\\sing-box\\sing-box-1.14.9-windows-amd64\\sing-box.exe',
  CoreKind.xray: '$root\\phase4-probes\\xray\\xray.exe',
  CoreKind.mihomoSmart: '$root\\smart-probe\\mihomo-windows-amd64-v2-go125.exe',
};
const loop = '127.0.0.1';

/// Strict local hop. No arbitrary forwarding: a wrong target closes the tunnel.
class Hop {
  final Stream<Socket> server;
  final String protocol;
  final List<String> seen;
  final int next;
  Hop(this.server, this.protocol, this.seen, this.next) {
    server.listen(
      _handle,
      onError: (Object error) {
        if (error is! HandshakeException) throw error;
      },
    );
  }
  Future<void> _handle(Socket client) async {
    final reader = StreamIterator<List<int>>(client);
    final data = <int>[];
    Future<List<int>> take(int count) async {
      while (data.length < count) {
        if (!await reader.moveNext()) throw const SocketException('closed');
        data.addAll(reader.current);
      }
      final bytes = data.sublist(0, count);
      data.removeRange(0, count);
      return bytes;
    }

    Socket? peer;
    try {
      if (protocol == 'socks5') {
        final header = await take(2);
        if (header.first != 5 || !(await take(header.last)).contains(0)) return;
        client.add([5, 0]);
        await client.flush();
        final request = await take(4);
        if (request[1] != 1) return;
        final host = request[3] == 1
            ? (await take(4)).join('.')
            : ascii.decode(await take((await take(1)).first));
        final bytes = await take(2);
        if (host != loop || bytes[0] * 256 + bytes[1] != next) return;
        client.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]);
      } else {
        final headers = <int>[];
        while (headers.length < 8192 &&
            !latin1.decode(headers).endsWith('\r\n\r\n')) {
          headers.addAll(await take(1));
        }
        if (!latin1.decode(headers).startsWith('CONNECT $loop:$next ')) return;
        client.write('HTTP/1.1 200 OK\r\n\r\n');
      }
      seen.add('$protocol:$next');
      peer = await Socket.connect(loop, next);
      peer.listen(
        client.add,
        onDone: client.destroy,
        onError: (_) => client.destroy(),
      );
      if (data.isNotEmpty) peer.add(data);
      while (await reader.moveNext()) {
        peer.add(reader.current);
      }
    } on SocketException {
      // Peer teardown.
    } finally {
      peer?.destroy();
      client.destroy();
      await reader.cancel();
    }
  }
}

Future<int> spare() async {
  final socket = await ServerSocket.bind(loop, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final entry in binaries.entries) {
    final kind = entry.key;
    test('$kind verifies nested proxies by observing each CONNECT and target', () async {
      final tmp = await Directory.systemTemp.createTemp('vyn_path_');
      addTearDown(() => tmp.delete(recursive: true));
      final seen = <String>[];
      final target = await HttpServer.bind(loop, 0);
      addTearDown(() => target.close(force: true));
      target.listen((req) async {
        seen.add(req.uri.path);
        req.response.write(req.connectionInfo!.remoteAddress.address);
        await req.response.close();
      });
      Future<int> hop(String type, int next) async {
        final server = await ServerSocket.bind(loop, 0);
        addTearDown(server.close);
        Hop(server, type, seen, next);
        return server.port;
      }

      final exit = await hop('http', target.port);
      final relay = await hop('socks5', exit);
      final front = await hop('http', relay);
      final port = await spare();
      final source =
          '''
mixed-port: $port
proxies:
 - {name: Front, server: 127.0.0.1, port: $front, type: http}
 - {name: Middle, server: 127.0.0.1, port: $relay, type: socks5, dialer-proxy: Front}
 - {name: End, server: 127.0.0.1, port: $exit, type: http, dialer-proxy: Relay}
 - {name: TLS, server: 127.0.0.1, port: 443, type: http, tls: true, sni: proxy.invalid, dialer-proxy: Relay}
proxy-groups:
 - {name: Relay, type: select, proxies: [Front, Middle]}
 - {name: Pick, type: select, proxies: [DIRECT, End]}
rules:
 - DOMAIN,blocked.invalid,REJECT
 - MATCH,Pick
''';
      // Neither default can satisfy the expected hops. Only the selected
      // relay and exit together should reach the fixture in the correct order.
      final rules = kind.isMihomoFamily
          ? source.replaceFirst('MATCH,Pick', 'GEOIP,CN,End,no-resolve\n - FINAL , Pick')
          : source;
      final yaml = UnifiedConfigAdapter.withSelections(rules, {
        'Relay': 'Middle',
        'Pick': 'End',
      });
      final content = switch (kind) {
        CoreKind.singBox => UnifiedConfigAdapter.translateToSingBox(
          yaml,
        ).outputContent!,
        CoreKind.xray => UnifiedConfigAdapter.translateToXray(
          yaml,
          overrideSocksPort: await spare(),
        ).outputContent!,
        _ => PackagedCore.prepareSmartYaml(
          yaml,
          mixedPort: port,
        ),
      };
      final cfg = await File(
        '${tmp.path}/profile.${kind.isMihomoFamily ? 'yaml' : 'json'}',
      ).writeAsString(content);
      if (kind == CoreKind.mihomo) {
        await File('assets/data/geoip.metadb').copy('${tmp.path}/geoip.metadb');
      }
      final runner = ExternalCoreRunner();
      addTearDown(runner.stop);
      await runner.start(
        kind: kind,
        binaryPath: entry.value,
        configPath: cfg.path,
        workDir: tmp.path,
        expectedListenPort: port,
      );
      final client = await Socket.connect(loop, port);
      addTearDown(client.destroy);
      client.write(
        'GET http://$loop:${target.port}/route HTTP/1.1\r\nHost: $loop:${target.port}\r\nConnection: close\r\n\r\n',
      );
      await client.flush();
      final response = await utf8
          .decodeStream(client)
          .timeout(const Duration(seconds: 6));
      expect(response, contains(loop), reason: seen.toString());
      expect(seen, [
        'http:$relay',
        'socks5:$exit',
        'http:${target.port}',
        '/route',
      ]);
    }, skip: File(entry.value).existsSync() ? null : 'Missing local probe');
  }
}
