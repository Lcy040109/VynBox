import 'dart:io';

import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/route_transaction.dart';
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
}
