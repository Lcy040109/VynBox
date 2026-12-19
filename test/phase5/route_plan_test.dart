import 'dart:io';

import 'package:bett_box/features/phase5/profile_guard.dart';
import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const yaml = '''
proxies:
  - {name: A, type: http, server: localhost, port: 8080}
  - {name: B, type: socks5, server: localhost, port: 1080}
proxy-groups:
  - {name: Pick, type: select, proxies: [A,B]}
  - {name: Front, type: select, proxies: [A,B]}
rules: [ 'MATCH,REJECT' ]
''';
  const entry = StaticIspEntry(
    id: '1',
    name: 'Home',
    protocol: 'https',
    server: 'example.org',
    port: 443,
  );
  RoutePlan plan(List<String> hops) =>
      RoutePlan(id: '123', name: 'Exit', hops: hops, group: 'Pick');
  test('isolates each hop and preserves original nodes and rules', () {
    final result = plan(['node:A', 'node:B', '1']).render(yaml, [entry]);
    final data = readConfig(result);
    final nodes = membersOf(data, 'proxies');
    expect(nodes.length, 5);
    expect(nodes[1], isNot(contains('dialer-proxy')));
    expect(nodes.last['tls'], true);
    expect(nodes.last['dialer-proxy'], nodes[3]['name']);
    expect(nodes[3]['dialer-proxy'], nodes[2]['name']);
    expect(data['rules'], ['MATCH,REJECT']);
    expect(
      (membersOf(data, 'proxy-groups')[0]['proxies'] as List<dynamic>).last,
      'Exit',
    );
    expect(
      readConfig(plan(['node:A', 'node:B', '1']).detach(result, [entry])),
      readConfig(yaml),
    );
  });
  test('group cycle, duplicate, disabled and missing fail closed', () {
    for (final hops in [
      ['group:Pick', '1'],
      ['node:A', 'node:A'],
      ['missing'],
      ['1'],
    ]) {
      expect(
        () => plan(hops).render(yaml, [entry.copyWith(enabled: false)]),
        throwsFormatException,
      );
    }
    expect(
      () => plan(['group:Pick', '1']).render(yaml, [entry]),
      throwsFormatException,
    );
    expect(
      membersOf(
        readConfig(plan(['group:Front', '1']).render(yaml, [entry])),
        'proxies',
      ).last['dialer-proxy'],
      'Front',
    );
  });

  test(
    'private profile guard persists until the last generated route is removed',
    () async {
      final dir = Directory.systemTemp.createTempSync('route-guard-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/source.yaml');
      final first = plan(['1']);
      const second = RoutePlan(
        id: 'two',
        name: 'Second',
        hops: ['node:B', '1'],
        group: 'Pick',
      );
      final both = second.render(first.render(yaml, [entry]), [entry]);
      expect(() => guardPrivateSource(both), throwsFormatException);
      file.writeAsStringSync(both);
      await expectLater(guardProfileRefresh(file.path), throwsFormatException);
      final remaining = first.detach(both, [entry]);
      file.writeAsStringSync(remaining);
      expect(await hasPrivateRoutes(file.path), isTrue);
      file.writeAsStringSync(second.detach(remaining, [entry]));
      await guardProfileRefresh(file.path);
      expect(await hasPrivateRoutes(file.path), isFalse);
    },
  );
  test('rejects insecure nodes including inside a group', () {
    for (final type in [
      'http, skip-cert-verify: true',
      'dns',
      'unknown',
      'direct',
    ]) {
      final unsafe = yaml.replaceFirst('type: http', 'type: $type');
      for (final first in ['node:A', 'group:Front']) {
        expect(
          () => plan([first, '1']).render(unsafe, [entry]),
          throwsFormatException,
        );
      }
    }
  });
  test('role insertion leaves original active plan unmodified', () {
    final old = plan(['node:A', '1']);
    expect(old.attach('x', 'front').hops, ['x', 'node:A', '1']);
    expect(old.attach('x', 'relay').hops, ['node:A', 'x', '1']);
    expect(old.attach('x', 'landing').hops, ['node:A', '1', 'x']);
    expect(old.hops, ['node:A', '1']);
    expect(() => old.attach('1', 'relay'), throwsFormatException);
  });
  test(
    'preserves native subscription options through resource persistence',
    () {
      final raw = ProxyImport.parse(
        '{type: trojan, server: example.org, port: 443, password: fixture, sni: example.org}',
      ).single;
      final restored = StaticIspEntry.fromJson(raw.toJson());
      expect(restored.toClashProxyMap()['sni'], 'example.org');
      expect(restored.toClashProxyMap()['password'], 'fixture');
      expect(restored.maskedSecret, isNot(contains('fixture')));
    },
  );
}
