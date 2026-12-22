import 'dart:convert';

import 'package:bett_box/apple/tunnel.dart';
import 'package:bett_box/cores/core_types.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late AppleTunnel tunnel;
  late String state;
  final routes = <String>[];
  const route =
      '{"selected":"a","proxies":[{"name":"a","type":"socks5","server":"192.0.2.1","port":1234}]}';
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppleTunnel.restoreEngine();
    state = 'disconnected';
    routes.clear();
    tunnel = AppleTunnel((_) {});
    messenger.setMockMethodCallHandler(AppleTunnel.channel, (call) async {
      if (call.method == 'status') return {'available': true, 'status': state};
      if (call.method == 'start') {
        routes.add((call.arguments as Map)['config'] as String);
        state = 'connecting';
      } else {
        state = 'disconnected';
      }
      return null;
    });
  });
  tearDown(() {
    tunnel.dispose();
    messenger.setMockMethodCallHandler(AppleTunnel.channel, null);
  });

  test(
    'switch, restore, start and stop preserve the selected outbound',
    () async {
      expect(AppleTunnel.selected, CoreKind.mihomo);
      await tunnel.selectEngine(CoreKind.singBox);
      await AppleTunnel.restoreEngine();
      await tunnel.change(route);
      expect(jsonDecode(routes.single), {
        ...(jsonDecode(route) as Map),
        'engine': 'sing-box',
      });
      await expectLater(tunnel.selectEngine(CoreKind.mihomo), throwsStateError);
      await tunnel.change(null);
      await tunnel.selectEngine(CoreKind.mihomo);
      await tunnel.change(route);
      expect(routes.last, route);
    },
  );

  test('corrupted or unknown saved engine safely falls back to Mihomo', () async {
    for (final value in ['corrupted', '', 'xray', 42, true]) {
      SharedPreferences.setMockInitialValues({'apple.outbound.v1': value});
      await AppleTunnel.restoreEngine();
      expect(AppleTunnel.selected, CoreKind.mihomo);
    }
  });

  test('sing-box accepts supported protocols and multi-hop domain chains', () async {
    const id = '12345678-1234-4234-9234-123456789012';
    await tunnel.selectEngine(CoreKind.singBox);
    final validRoutes = [
      '{"selected":"a","proxies":[{"name":"a","type":"http","server":"192.0.2.1","port":443,"tls":true,"sni":"proxy.example","alpn":["http/1.1"]}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"ss","server":"192.0.2.1","port":8388,"cipher":"aes-128-gcm","password":"secret","udp":true}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"trojan","server":"192.0.2.1","port":443,"password":"pw","tls":true,"sni":"t.example","network":"ws","ws-opts":{"path":"/ws","headers":{"Host":"t.example"}}}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"vmess","server":"192.0.2.1","port":443,"uuid":"$id","alterId":0,"cipher":"auto","tls":true,"network":"grpc","grpc-opts":{"grpc-service-name":"svc"}}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"vless","server":"192.0.2.1","port":443,"uuid":"$id","flow":"xtls-rprx-vision","tls":true,"sni":"vl.example","client-fingerprint":"chrome","reality-opts":{"public-key":"pub","short-id":"01"}}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"192.0.2.1","port":443,"password":"pw","sni":"hy.example","obfs":"salamander","obfs-password":"obfs","udp":true}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"tuic","server":"192.0.2.1","port":443,"uuid":"$id","password":"pw","sni":"tuic.example","congestion-controller":"bbr","udp-relay-mode":"native","alpn":["h3"],"reduce-rtt":true,"udp":true}]}',
      '{"selected":"exit","proxies":[{"name":"front","type":"socks5","server":"192.0.2.1","port":1080},{"name":"exit","type":"vless","server":"exit.example","port":443,"uuid":"$id","tls":true,"dialer-proxy":"front"}]}',
    ];
    for (final valid in validRoutes) {
      state = 'disconnected';
      await tunnel.change(valid);
      expect((jsonDecode(routes.last) as Map)['engine'], 'sing-box');
    }
  });

  test('unsupported outbound or route never starts another engine', () async {
    const id = '12345678-1234-4234-9234-123456789012';
    await expectLater(tunnel.selectEngine(CoreKind.xray), throwsStateError);
    await tunnel.selectEngine(CoreKind.singBox);
    for (final bad in [
      route.replaceFirst('socks5', 'ssr'),
      route.replaceFirst('socks5', 'hysteria'),
      route.replaceFirst('192.0.2.1', 'host.example'),
      route.replaceFirst('"port"', '"tls":true,"port"'),
      route.replaceFirst('"port"', '"skip-cert-verify":true,"port"'),
      route.replaceFirst('"port"', '"client-fingerprint":"chrome","port"'),
      '{"selected":"a","proxies":[{"name":"a","type":"http","server":"192.0.2.1","port":443,"tls":true,"client-fingerprint":"bogus"}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"192.0.2.1","port":443,"password":"pw","tls":false}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"192.0.2.1","port":443,"password":"pw","obfs":"salamander"}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"tuic","server":"192.0.2.1","port":443,"uuid":"$id","congestion-controller":"bad"}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"vless","server":"192.0.2.1","port":443,"uuid":"$id","reality-opts":{"short-id":"01"}}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"ss","server":"192.0.2.1","port":8388,"cipher":"aes-128-gcm","password":"pw","plugin":"obfs-local"}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"vless","server":"192.0.2.1","port":443,"uuid":"$id","flow":"xtls-rprx-vision"}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"trojan","server":"192.0.2.1","port":443,"password":"pw","tls":false}]}',
      '{"selected":"a","proxies":[{"name":"a","type":"vless","server":"192.0.2.1","port":443,"uuid":"$id","tls":true,"network":"xhttp"}]}',
      '{"selected":"b","proxies":[{"name":"a","type":"http","server":"192.0.2.1","port":1080,"dialer-proxy":"b"},{"name":"b","type":"http","server":"192.0.2.2","port":1081,"dialer-proxy":"a"}]}',
    ]) {
      await expectLater(tunnel.change(bad), throwsFormatException);
    }
    expect(routes, isEmpty);
    expect(AppleTunnel.selected, CoreKind.singBox);
  });
}
