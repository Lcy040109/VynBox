import 'dart:convert';
import 'dart:io';

import 'package:bett_box/apple/library.dart';
import 'package:bett_box/apple/workspace.dart';
import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryVault extends AppleVault {
  AppleLibrary data = const AppleLibrary();
  @override
  Future<AppleLibrary> load() async => data;
  @override
  Future<void> save(AppleLibrary library) async {
    data = AppleLibrary.decode(library.encode());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('encrypted storage fails closed on missing Apple vault', () async {
    final directory = await Directory.systemTemp.createTemp('apple-vault-');
    addTearDown(() => directory.delete(recursive: true));
    final vault = AppleVault(directory: directory);
    await expectLater(
      vault.save(const AppleLibrary()),
      throwsA(isA<MissingPluginException>()),
    );
    expect(directory.listSync(), isEmpty);
  });

  test(
    'shared IDs survive reopening and referenced resources cannot be removed',
    () {
      final entries = ProxyImport.parse(
        'socks5://192.0.2.1:1080\nhttps://example.invalid:443',
      );
      final plan = RoutePlan(
        id: 'draft',
        name: '多跳',
        group: '',
        hops: [for (final e in entries) e.id],
      );
      final data = AppleLibrary(entries: entries, plans: [plan]);
      final reopened = AppleLibrary.decode(data.encode());
      expect(reopened.plans.single.hops, plan.hops);
      expect(() => reopened.remove(entries.first.id), throwsFormatException);
      expect(
        () => data.savePlan(plan.toggle(true)).encode(),
        throwsFormatException,
      );
      expect(
        () => AppleLibrary.decode(utf8.encode('{"version":2}')),
        throwsFormatException,
      );
    },
  );

  testWidgets('phone and tablet keep local nodes without a chain editor', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final vault = _MemoryVault();
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).first);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(AppleWorkspace(vault: vault));
    await tester.pumpAndSettle();
    await tap('添加节点');
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    await tester.enterText(
      find.byType(TextField),
      'http://unit:masked@192.0.2.4:8080#Demo',
    );
    await tester.pump();
    expect(find.textContaining('已脱敏'), findsOneWidget);
    await tap('确认导入（1）');
    expect(vault.data.entries.single.name, 'Demo');
    tester.view.physicalSize = const Size(1024, 768);
    await tester.pumpAndSettle();
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('静态 ISP'), findsNothing);
    expect(find.text('创建代理链'), findsNothing);
    expect(vault.data.entries.single.name, 'Demo');
  });
}
