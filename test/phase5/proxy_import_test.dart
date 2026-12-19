import 'dart:convert';
import 'dart:io';

import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'concurrent resource editors serialize read-modify-write operations',
    () async {
      final dir = Directory.systemTemp.createTempSync('isp-concurrent');
      addTearDown(() => dir.deleteSync(recursive: true));
      final resources = ProxyImport.parse(
        'socks5://host:1080\nhttp://proxy.example:8080',
      );
      await Future.wait(
        resources.map((e) => StaticIspStore(dir.path).upsert(e)),
      );
      final loaded = await StaticIspStore(dir.path).load();
      expect(
        loaded.map((e) => e.id),
        unorderedEquals(resources.map((e) => e.id)),
      );
    },
    skip: !Platform.isWindows,
  );

  test('mixed links decode credentials once', () {
    final entries = ProxyImport.parse('''
socks5://a%40b:x%3Ay%2523+z@[::1]:1080#%E9%A6%99%E6%B8%AF
http://u:p@proxy.example:80
https://proxy.example:443?sni=proxy.example
socks5://192.0.2.1:1080''');
    expect(entries.map((e) => e.protocol), [
      'socks5',
      'http',
      'https',
      'socks5',
    ]);
    expect(entries.map((e) => e.id).toSet(), hasLength(4));
    expect(entries.first.username, 'a@b');
    expect(entries.first.secret, 'x:y%23+z');
    expect(entries.first.server, '::1');
    expect(entries.first.name, '香港');
    expect(entries.last.category, IspNodeCategory.unknown);
    expect(entries.last.secret, isEmpty);
    expect(entries[1].port, 80);
    expect(entries[2].toClashProxyMap(), containsPair('tls', true));
    expect(entries[2].toClashProxyMap(), containsPair('type', 'http'));
    expect(entries[2].toClashProxyMap(), containsPair('sni', 'proxy.example'));
  });

  test('requires explicit protocol for provider text', () {
    for (final text in [
      '192.0.2.1:8080',
      '[2001:db8::1]:8080',
      'host.example:1080:a:b:c',
      'a:b%3Ac@[2001:db8::1]:1080',
      '客户端地址：host.example\n客户端端口：1080\n客户端用户名：a\n客户端密码：b:c',
    ]) {
      expect(() => ProxyImport.parse(text), throwsFormatException);
      final e = ProxyImport.parse(text, protocol: 'http').single;
      expect(e.protocol, 'http');
      if (e.port == 1080) expect(e.secret, 'b:c');
    }
  });

  test('unsupported semantics never converted silently', () {
    for (final proto in ['socks5h', 'socks4', 'socks4a']) {
      final e = ProxyImport.parse('$proto://host:1080').single;
      expect(e.protocol, proto);
      expect(e.toClashProxyMap, throwsFormatException);
    }
  });

  test('YAML and JSON keep TLS, block incompatible parameters', () {
    final node = ProxyImport.parse(
      'proxies:\n  - {type: http, server: test.example, port: 443, tls: true}',
    ).single;
    expect(node.protocol, 'https');
    final parsed = ProxyImport.parse(jsonEncode([node.toClashProxyMap()]))
        .single;
    expect(parsed.protocol, 'https');
    for (final extra in [
      {'skip-cert-verify': true},
      {'dialer-proxy': 'front'},
    ]) {
      expect(
        () => ProxyImport.parse(
          jsonEncode({...node.toClashProxyMap(), ...extra}),
        ),
        throwsFormatException,
      );
    }
  });

  test('invalid batch fails atomically with safe error', () {
    for (final input in [
      'http://u:private@host:8080/path',
      'http://u:private@host:99999',
      'https://u:private@host:0',
      'socks5://u:private@host:1080?unsupported=yes',
      'socks5://u:private@host:1080?sni=proxy.example',
      'http://u:private@999.1.1.1:80',
      'http://u:private@host:80#%0d%0a',
      'http://u:private%ZZ@host:80',
      'http://u:private@host',
      '{"password": "private"',
    ]) {
      expect(
        () => ProxyImport.parse('http://host:8080\n$input'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'error',
            isNot(contains('private')),
          ),
        ),
      );
    }
  });

  test('legacy migration encrypts on read, survives restart and fails closed on corruption', () async {
    final dir = Directory.systemTemp.createTempSync('isp-import');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = StaticIspStore(dir.path);
    final file = File('${dir.path}/static_isp_resources.json');
    final node = ProxyImport.parse('http://user:private@host:8080').single
        .copyWith(operatorName: 'carrier', tags: ['work'], enabled: false);
    await file.writeAsString(jsonEncode([node]));
    expect((await store.load()).single.secret, 'private');
    final encrypted = await file.readAsString();
    expect(encrypted, isNot(contains('private')));
    final restored = (await StaticIspStore(dir.path).load()).single;
    expect(restored.username, 'user');
    expect(restored.operatorName, 'carrier');
    expect(restored.tags, ['work']);
    expect(restored.toClashProxyMap, throwsFormatException);
    await file.writeAsString(encrypted.substring(0, encrypted.length - 4));
    await expectLater(store.upsert(node), throwsA(anything));
    expect(
      await file.readAsString(),
      encrypted.substring(0, encrypted.length - 4),
    );
  }, skip: !Platform.isWindows);
}
