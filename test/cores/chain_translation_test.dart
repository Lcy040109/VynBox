import 'dart:convert';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter_test/flutter_test.dart';

const profile = '''
proxies:
  - {name: A, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: B, type: http, server: 127.0.0.1, port: 8080}
  - {name: C, type: http, server: 127.0.0.1, port: 443, tls: true, sni: proxy.invalid, dialer-proxy: Relay}
proxy-groups:
  - {name: Relay, type: select, proxies: [A, B]}
rules: ["MATCH,C"]
''';

void main() {
  test('native credentials are hidden before storage and display', () {
    const log =
        'error https://sub.invalid/key\nfoo:bar@127.0.0.1:443\npassword="secret"';
    final redacted = ExternalCoreRunner.redactDiagnostic(log);
    expect(redacted, contains('error'));
    for (final value in ['key', 'secret', 'foo', 'bar']) {
      expect(redacted, isNot(contains(value)));
    }
  });
  for (final core in [CoreKind.singBox, CoreKind.xray]) {
    ConfigTranslationResult translate(String content) =>
        core == CoreKind.singBox
        ? UnifiedConfigAdapter.translateToSingBox(content)
        : UnifiedConfigAdapter.translateToXray(content);
    test('$core refuses unsafe TLS on a chained node', () {
      final yaml = profile.replaceFirst(
        'type: http, server: 127.0.0.1, port: 443',
        'type: trojan, password: fixture, skip-cert-verify: true, server: 127.0.0.1, port: 443',
      );
      expect(translate(yaml).success, isFalse);
    });
    test('$core refuses missing relay selections', () {
      final snapshot = NativeCoreProxyAdapter.parseUnified(core, profile, {
        'Relay': 'missing',
      });
      expect(snapshot.error, isNotNull);
    });
    test('$core never replaces an unsupported private exit with DIRECT', () {
      const yaml = '''
x-vynbox-private-routes: ["1"]
proxies:
  - {name: Other, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: Exit, type: unsupported, server: 127.0.0.1, port: 8443}
proxy-groups:
  - {name: Pick, type: select, proxies: [Exit, DIRECT]}
rules: ["MATCH,Pick"]
''';
      expect(translate(yaml).success, isFalse);
    });
    test('$core retains TLS and selected dialer', () {
      final result = translate(
        UnifiedConfigAdapter.withSelections(profile, {'Relay': 'B'}),
      );
      expect(result.success, isTrue, reason: result.errors.join());
      final root = jsonDecode(result.outputContent!) as Map;
      final outbounds = (root['outbounds'] as List)
          .cast<Map<String, Object?>>();
      final out = outbounds.singleWhere((o) => o['tag'] == 'C');
      expect(result.outputContent, isNot(contains('dialer-proxy')));
      if (core == CoreKind.singBox) {
        expect(out['detour'], 'Relay');
        expect((out['tls'] as Map)['server_name'], 'proxy.invalid');
        final selector = outbounds.singleWhere((o) => o['tag'] == 'Relay');
        expect(selector['default'], 'B');
      } else {
        final stream = out['streamSettings'] as Map;
        expect((stream['sockopt'] as Map)['dialerProxy'], 'B');
        expect((stream['tlsSettings'] as Map)['serverName'], 'proxy.invalid');
      }
    });
    test('$core unified snapshot exposes selection and ungrouped TLS', () {
      final snapshot = NativeCoreProxyAdapter.parseUnified(core, profile, {
        'Relay': 'B',
      });
      expect(snapshot.groups.first.selected, 'B');
      expect(snapshot.groups.first.editable, isTrue);
      expect(snapshot.groups.last.editable, isFalse);
      expect(snapshot.outbounds['C']!.protocol, 'https');
    });
    for (final change in ['A, C', 'A, DIRECT', 'A, missing']) {
      test('$core rejects $change without silently falling back', () {
        expect(
          translate(profile.replaceFirst('A, B', change)).success,
          isFalse,
        );
      });
    }
    test('$core refuses dropped dialers even when not default', () {
      expect(
        translate(
          profile
              .replaceFirst('type: socks5', 'type: unsupported')
              .replaceFirst('MATCH,C', 'MATCH,B'),
        ).success,
        isFalse,
      );
    });
  }
  test('Smart normalizes spaced FINAL while retaining REJECT', () {
    final yaml = PackagedCore.prepareSmartYaml(
      profile.replaceFirst('MATCH,C', 'FINAL , REJECT'),
    );
    expect(yaml, contains('MATCH,REJECT'));
  });
}
