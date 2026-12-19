import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/phase5/network_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native tools have no standalone resource centers', () {
    final tools = File('lib/views/tools.dart').readAsStringSync();
    for (final removed in [
      'ChainProxyView',
      'StaticIspView',
      'SubAggregatorView',
    ]) {
      expect(tools, isNot(contains(removed)));
    }
    expect(tools, contains('NetworkDiagnosticsView'));
  });
  group('Phase 5: NetworkDiagnosticsEngine', () {
    test('detects open local port, catches profile cycle, and probes real loopback HTTP proxy', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final proxySrv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxySrv.close);
      proxySrv.listen((req) {
        req.response
          ..statusCode = 200
          ..write('VYNBOX_DIAG_OK');
        req.response.close();
      });

      final portRes = await NetworkDiagnosticsEngine.checkLocalProxyPort(
        proxySrv.port,
      );
      expect(portRes.status, DiagStatus.pass);

      final httpRes = await NetworkDiagnosticsEngine.checkHttpThroughLocalProxy(
        proxyPort: proxySrv.port,
        targetUri: Uri.parse('http://example.invalid/ping'),
      );
      expect(httpRes.status, DiagStatus.pass);
      expect(httpRes.detail, contains('VYNBOX_DIAG_OK'));

      final dnsRes = await NetworkDiagnosticsEngine.checkDnsResolution(
        'localhost',
      );
      expect(dnsRes.status, DiagStatus.pass);

      const cyclicYaml = '''
proxies:
  - {name: A, type: socks5, server: 127.0.0.1, port: 1080, dialer-proxy: B}
  - {name: B, type: socks5, server: 127.0.0.1, port: 1081, dialer-proxy: A}
proxy-groups:
  - {name: Proxy, type: select, proxies: [A]}
rules:
  - MATCH,Proxy
''';
      final safety = NetworkDiagnosticsEngine.checkProfileSafety(
        cyclicYaml,
        activeCore: CoreKind.mihomo,
      );
      expect(safety.status, DiagStatus.fail);
      expect(safety.summary, contains('环路'));
    });
  });
}
