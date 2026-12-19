import 'dart:io';

import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/route_transaction.dart';
import 'package:bett_box/features/phase5/sub_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory base;
  late File file;
  setUp(() {
    base = Directory.systemTemp.createTempSync('route-tx');
    file = File('${base.path}/profile.yaml')..writeAsStringSync('previous');
  });
  tearDown(() => base.deleteSync(recursive: true));
  test('failed verification restores encrypted snapshot and reloads previous profile', () async {
    final calls = <String>[];
    await expectLater(
      RouteTransaction.apply(
        file: file,
        original: 'previous',
        candidate: 'candidate',
        current: () => true,
        validate: (value) async {
          calls.add('validate');
        },
        reload: () async {
          calls.add(file.readAsStringSync());
        },
        verify: () async {
          throw const SocketException('unreachable');
        },
        commit: () async {
          fail('must not commit');
        },
      ),
      throwsFormatException,
    );
    expect(calls, ['validate', 'candidate', 'previous']);
    expect(file.readAsStringSync(), 'previous');
    expect(
      File('${file.path}.vynbox.rollback').readAsStringSync(),
      isNot(contains('previous')),
    );
  }, skip: !Platform.isWindows);
  test('concurrent subscription update is never overwritten', () async {
    await expectLater(
      RouteTransaction.apply(
        file: file,
        original: 'previous',
        candidate: 'candidate',
        current: () => true,
        validate: (_) async {
          file.writeAsStringSync('refresh');
        },
        reload: () async {
          fail('no reload');
        },
        verify: () async {},
        commit: () async {},
      ),
      throwsFormatException,
    );
    expect(file.readAsStringSync(), 'refresh');
  }, skip: !Platform.isWindows);
  test('saved references and enabled status survive reopening', () {
    const route = RoutePlan(
      id: '1',
      name: 'fixture',
      hops: ['node:one', 'resource-id'],
      profile: 'profile',
      group: 'Pick',
      enabled: true,
    );
    RouteBook(base.path).save([route]);
    expect(RouteBook(base.path).load().single.toJson(), route.toJson());
  });
  test('pinned subscription never retries without proxy', () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    final connections = <String>[];
    proxy.listen((s) async {
      final request = String.fromCharCodes(await s.first);
      connections.add(request);
      s.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
      await s.flush();
      s.destroy();
    });
    await expectLater(
      SubAggregatorEngine.fetchSubscription(
        'https://example.invalid/subscription',
        proxy: 'PROXY 61:x@127.0.0.1:${proxy.port}',
      ),
      throwsA(isA<Exception>()),
    );
    expect(connections.single, startsWith('CONNECT example.invalid:443'));
    expect(connections.single, isNot(contains('subscription')));
  });
}
