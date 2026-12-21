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

  test('unsupported outbound or route never starts another engine', () async {
    await expectLater(tunnel.selectEngine(CoreKind.xray), throwsStateError);
    await tunnel.selectEngine(CoreKind.singBox);
    for (final bad in [
      route.replaceFirst('socks5', 'vless'),
      route.replaceFirst('192.0.2.1', 'host.example'),
      route.replaceFirst('"port"', '"tls":true,"port"'),
    ]) {
      await expectLater(tunnel.change(bad), throwsFormatException);
    }
    expect(routes, isEmpty);
    expect(AppleTunnel.selected, CoreKind.singBox);
  });
}
