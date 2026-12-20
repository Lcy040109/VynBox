import 'dart:convert';
import 'dart:io';

import 'package:bett_box/clash/apple_handler.dart';
import 'package:bett_box/clash/core.dart';
import 'package:bett_box/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final proxy = {
    'name': 'entry',
    'type': 'socks5',
    'server': '127.0.0.1',
    'port': 1080,
  };
  final exit = {...proxy, 'name': 'exit', 'port': 1081};
  test('unsupported commands never silently report success', () async {
    final handler = AppleClashHandler();
    expect(await handler.updateExternalProvider('test'), isNotEmpty);
    expect((await handler.mergeProfiles('{}')).isError, isTrue);
    expect(handler.generateAgeKeyPair(), throwsUnsupportedError);
    expect(await handler.closeConnections(), isFalse);
    expect(handler.callbackCompleterMap, isEmpty);
  });
  const params = SetupParams(selectedMap: {}, testUrl: '');
  test(
    'local nodes, relay and failed replacement clear stale selection',
    () async {
      final handler = AppleClashHandler();
      expect(await handler.startListener(), isFalse);
      expect(await handler.stopListener(), isFalse);
      expect(
        (await handler.setupConfig(
          params.copyWith(
            patch: {
              'nodes': [
                {'proxy': proxy},
                {'proxy': exit, 'dialer': 'entry'},
              ],
            },
          ),
        )).message,
        isEmpty,
      );
      final groups = buildGroups(await handler.getProxies());
      expect(groups.single.name, 'GLOBAL');
      expect(
        await handler.changeProxy(
          const ChangeProxyParams(groupName: '手动选择', proxyName: 'exit'),
        ),
        isNotEmpty,
      );
      expect(groups.first.all.map((e) => e.name), ['entry', 'exit']);
      expect(
        await handler.changeProxy(
          const ChangeProxyParams(groupName: 'GLOBAL', proxyName: 'exit'),
        ),
        isEmpty,
      );
      final payload = jsonDecode(handler.connectionConfig()) as Map;
      expect(payload['selected'], 'node-2');
      expect(
        (payload['proxies'] as List).last,
        containsPair('dialer-proxy', 'node-1'),
      );
      handler.tunnelActive = true;
      expect(
        await handler.changeProxy(
          const ChangeProxyParams(groupName: 'GLOBAL', proxyName: 'entry'),
        ),
        isNotEmpty,
      );
      expect((await handler.setupConfig(params)).message, isNotEmpty);
      expect(jsonDecode(handler.connectionConfig()), payload);
      handler.tunnelActive = false;
      for (final dialer in ['missing', 'exit']) {
        final result = await handler.setupConfig(
          params.copyWith(
            patch: {
              'nodes': [
                {'proxy': exit, 'dialer': dialer},
              ],
            },
          ),
        );
        expect(result.message, isNotEmpty);
        expect(handler.connectionConfig, throwsFormatException);
      }
    },
  );
  test(
    'subscription import preserves last good file and never starts VPN',
    () async {
      final folder = await Directory.systemTemp.createTemp('apple-profile-');
      addTearDown(() => folder.delete(recursive: true));
      final source = File('${folder.path}/source');
      final profile = File('${folder.path}/profile');
      final handler = AppleClashHandler();
      final request = jsonEncode({
        'source': source.path,
        'output': profile.path,
        'age-secret-key': '',
      });
      await source.writeAsString(
        jsonEncode({
          'proxies': [proxy],
        }),
      );
      expect(await handler.importProfile(request), isEmpty);
      await source.writeAsString('proxies: [invalid]');
      expect(await handler.importProfile(request), isNotEmpty);
      final config = await handler.getConfig(profile.path);
      expect(config.data, {
        'proxies': [proxy],
      });
      final result = await handler.setupConfig(
        params.copyWith(profilePath: profile.path),
      );
      expect(result.global, 'entry');
      expect(await handler.getCoreStatus(), isEmpty);
      expect(await handler.destroy(), isTrue);
      expect(handler.connectionConfig, throwsFormatException);
    },
  );
}
