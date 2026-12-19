import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/cross_core/session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../cores/chain_loopback_test.dart' show Hop, binaries, loop;

Future<String> request(
  LocalEndpoint gateway,
  int target, {
  bool auth = true,
}) async {
  final client = await Socket.connect(loop, gateway.port);
  try {
    client.write('CONNECT $loop:$target HTTP/1.1\r\nHost: $loop:$target\r\n');
    if (auth) {
      client.write(
        'Proxy-Authorization: Basic ${base64Encode(utf8.encode(gateway.credentials))}\r\n',
      );
    }
    client.write('\r\n');
    await client.flush();
    var response = '';
    await for (final part in client.timeout(const Duration(seconds: 18))) {
      final pending = !response.contains('\r\n\r\n');
      response += latin1.decode(part);
      if (pending && response.contains('\r\n\r\n')) {
        if (!response.startsWith('HTTP/1.1 200') &&
            !response.startsWith('HTTP/1.0 200')) {
          break;
        }
        client.write(
          'GET /cross HTTP/1.1\r\nHost: $loop:$target\r\nConnection: close\r\n\r\n',
        );
        await client.flush();
      }
      if (response.contains('through-all')) break;
    }
    return response;
  } finally {
    client.destroy();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final available = binaries.keys.toList();
  final skip =
      !Platform.isWindows ||
          binaries.values.any((path) => !File(path).existsSync())
      ? 'Requires four Windows CLI binaries'
      : null;
  for (final a in available) {
    for (final b in available.where((k) => k != a)) {
      test(
        'real path $a -> $b',
        () => checkPath([a, b]),
        skip: skip,
        timeout: const Timeout(Duration(seconds: 70)),
      );
      for (final c in available.where((k) => k != a && k != b)) {
        test(
          'relay loss $a -> $b -> $c',
          () => checkPath([a, b, c], crash: true),
          skip: skip,
          timeout: const Timeout(Duration(seconds: 70)),
        );
      }
    }
  }
  test('invalid chains rejected before launch', () {
    final node = {'server': '127.0.0.1', 'type': 'socks5', 'port': 19080};
    for (final extra in [
      {'port': 19080},
      {'port': 1, 'server': 'host.invalid'},
      {'port': 1, 'skip-cert-verify': true},
      {'port': 1, 'dialer-proxy': 'DIRECT'},
      {'port': 1, 'server': '::1'},
      {'port': 1, 'type': 'direct'},
    ]) {
      expect(
        () => CrossSession.validate(
          [CoreKind.singBox, CoreKind.xray],
          [
            node,
            {...node, ...extra},
          ],
        ),
        throwsFormatException,
      );
    }
  });
}

Future<void> checkPath(List<CoreKind> kinds, {bool crash = false}) async {
  final seen = <String>[];
  final target = await HttpServer.bind(loop, 0);
  addTearDown(() => target.close(force: true));
  target.listen((r) async {
    seen.add(r.uri.path);
    r.response.write('through-all');
    await r.response.close();
  });
  final nodes = <Map<String, dynamic>>[];
  final expected = <String>['/cross'];
  final servers = <ServerSocket>[];
  var next = target.port;
  for (var i = kinds.length - 1; i >= 0; i--) {
    final s = await ServerSocket.bind(loop, 0);
    servers.insert(0, s);
    addTearDown(s.close);
    final type = i.isEven ? 'socks5' : 'http';
    Hop(s, type, seen, next);
    expected.insert(0, '$type:$next');
    nodes.insert(0, {'type': type, 'server': loop, 'port': s.port});
    next = s.port;
  }
  final session = CrossSession();
  addTearDown(session.stop);
  final gateway = await session.start(kinds, nodes, binaries);
  for (final endpoint in session.endpoints) {
    try {
      expect(
        await request(endpoint, target.port, auth: false),
        isNot(contains('through-all')),
      );
    } on SocketException {
      /* rejected */
    }
    expect(seen, isEmpty);
  }
  expect(
    await request(gateway, target.port),
    contains('through-all'),
    reason: '$seen / ${session.failure}',
  );
  expect(seen, expected);
  seen.clear();
  if (crash) {
    expect(Process.killPid(session.pids[1]), isTrue);
    await session.stopped.timeout(const Duration(seconds: 6));
    expect(session.failure, isNotNull);
    await Future.wait([
      for (final ep in session.endpoints)
        expectLater(
          Socket.connect(loop, ep.port),
          throwsA(isA<SocketException>()),
        ),
    ]);
  } else {
    await servers.first.close();
    try {
      expect(
        await request(gateway, target.port),
        isNot(contains('through-all')),
      );
    } on SocketException {
      /* refused */
    }
    expect(seen, isEmpty);
  }
}
