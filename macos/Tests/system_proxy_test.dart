import 'package:bett_box/apple_macos/system_proxy.dart';
import 'package:bett_box/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Mac proxy passes port/bypass, stops and refuses restart on exit',
    () async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const method = MethodChannel('vynbox/system-proxy');
      messenger.setMockMethodCallHandler(method, (call) async {
        calls.add(call);
        return true;
      });
      final mac = MacSystemProxy();
      expect(await mac.startProxy(7890, ['localhost']), isTrue);
      expect(calls.first.method, 'start');
      expect(calls.first.arguments, {
        'port': 7890,
        'bypass': ['localhost'],
      });
      globalState.isExiting = true;
      expect(await mac.startProxy(9000), isFalse);
      expect(await mac.stopProxy(), isTrue);
      expect(calls.last.method, 'stop');
      expect(calls.length, 2);
      globalState.isExiting = false;
      messenger.setMockMethodCallHandler(
        method,
        (call) async => throw PlatformException(code: 'denied'),
      );
      expect(await mac.stopProxy(), isFalse);
      messenger.setMockMethodCallHandler(method, null);
      expect(await mac.startProxy(7890), isFalse);
    },
  );
}
