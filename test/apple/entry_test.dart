import 'dart:io';

import 'package:bett_box/apple/tunnel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(AppleTunnel.channel, null));

  test('iPhone and iPad use the shared application', () {
    final source = File('lib/main_apple.dart').readAsStringSync();
    expect(source, contains("import 'main.dart' as client;"));
    expect(source, contains('client.main(const [])'));
    expect(source, isNot(contains('AppleWorkspace')));
  });

  test('only native confirmation marks a tunnel connected', () async {
    final states = <AppleTunnelState>[];
    final vpn = AppleTunnel(states.add);
    addTearDown(vpn.dispose);
    var state = 'disconnected';
    messenger.setMockMethodCallHandler(AppleTunnel.channel, (call) async {
      if (call.method == 'status') return {'available': true, 'status': state};
      if (call.method == 'start') {
        expect(call.arguments, {'config': 'example'});
        state = 'connecting';
      } else {
        state = 'disconnected';
      }
      return null;
    });
    await vpn.change('example');
    expect(states, isNot(contains(AppleTunnelState.connected)));
    state = 'connected';
    expect(await vpn.refresh(), AppleTunnelState.connected);
    await expectLater(vpn.change('second'), throwsStateError);
    await vpn.change(null);
    expect(states.last, AppleTunnelState.disconnected);
  });

  test('no VPN start when entitlement or status is unavailable', () async {
    final vpn = AppleTunnel((_) {});
    addTearDown(vpn.dispose);
    messenger.setMockMethodCallHandler(AppleTunnel.channel, (call) async {
      expect(call.method, 'status');
      return {'available': false};
    });
    await expectLater(vpn.change('example'), throwsStateError);
  });
}
