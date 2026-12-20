import 'dart:convert';

import 'package:bett_box/apple/library.dart';
import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final pair = ProxyImport.parse(
    'socks5://192.0.2.1:1080#DIRECT\nhttps://a:p%40ss@192.0.2.2:443#DIRECT',
  );
  final front = pair.first;
  final landing = pair.last.copyWith(boundFrontNode: front.id);
  final data = AppleLibrary(entries: [front, landing]).select(landing.id);

  test('saved route uses opaque names and keeps TLS and credentials', () {
    final reopened = AppleLibrary.decode(data.encode());
    expect(reopened.selected, landing.id);
    final config =
        jsonDecode(reopened.connectionConfig()) as Map<String, dynamic>;
    final proxies = (config['proxies'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect(proxies, hasLength(2));
    expect(proxies.first['type'], 'socks5');
    expect(proxies.first['name'], isNot('DIRECT'));
    expect(proxies.last['dialer-proxy'], proxies.first['name']);
    expect(proxies.last['name'], isNot(proxies.first['name']));
    expect(config['selected'], proxies.last['name']);
    expect(proxies.last['tls'], true);
    expect(proxies.last['password'], 'p@ss');
    expect(() => data.remove(front.id), throwsFormatException);
    expect(
      data.replace(front.copyWith(name: 'renamed')).connectionConfig(),
      reopened.connectionConfig(),
    );
  });

  test('no fallback on missing, cyclic or unsupported nodes', () {
    expect(
      () => data.replace(front.copyWith(boundFrontNode: landing.id)),
      throwsFormatException,
    );
    expect(
      () =>
          AppleLibrary(entries: [landing])
              .select(landing.id)
              .connectionConfig(),
      throwsFormatException,
    );
    expect(
      () =>
          data.replace(front.copyWith(protocol: 'socks4a')).connectionConfig(),
      throwsFormatException,
    );
    expect(
      () => data.remove(landing.id).connectionConfig(),
      throwsFormatException,
    );
  });

  test('old v1 documents stay readable without silently selecting a node', () {
    final old = utf8.encode(
      jsonEncode({'version': 1, 'entries': pair, 'plans': []}),
    );
    final opened = AppleLibrary.decode(old);
    expect(opened.selected, isNull);
    expect(opened.entries, hasLength(2));
  });
}
