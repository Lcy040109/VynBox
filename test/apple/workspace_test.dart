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

  testWidgets('native import, approval and live state remain separate', (
    tester,
  ) async {
    const channel = MethodChannel('vynbox/network-extension');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String state = 'disconnected';
    String? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'available': true, 'status': state};
        case 'parse':
          return jsonEncode([
            {
              'type': 'trojan',
              'name': 'Demo',
              'server': 'example.invalid',
              'port': 443,
              'password': 'fixture',
            },
          ]);
        case 'start':
          sent = (call.arguments as Map<Object?, Object?>)['config'] as String;
          state = 'connecting';
          return null;
        case 'stop':
          state = 'disconnected';
          return null;
        default:
          throw MissingPluginException();
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final vault = _MemoryVault();
    await tester.pumpWidget(AppleWorkspace(vault: vault));
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).first);
      await tester.pumpAndSettle();
    }

    await tap('添加节点');
    await tester.enterText(
      find.byType(TextField),
      'trojan://fixture@example.invalid:443',
    );
    await tester.pumpAndSettle();
    await tap('确认导入（1）');
    expect(vault.data.selected, vault.data.entries.single.id);
    expect(find.text('已选择 · Demo'), findsOneWidget);
    await tap('连接');
    expect(sent, isNull);
    await tap('确认');
    expect(sent, vault.data.connectionConfig());
    expect(find.text('正在连接 VPN'), findsOneWidget);
    expect(find.text('系统报告 VPN 已连接'), findsNothing);
    state = 'connected';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('系统报告 VPN 已连接'), findsOneWidget);
    await tap('断开');
    expect(find.text('VPN 未连接'), findsOneWidget);
  });

  testWidgets(
    'manual entry survives tablet resize, edits and guarded removal',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 768);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final vault = _MemoryVault();
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(AppleWorkspace(vault: vault));
      await tester.pumpAndSettle();
      await tap('添加节点');
      await tap('手动添加');
      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      await tester.enterText(field('名称'), 'Local');
      await tester.enterText(field('服务器地址'), '192.0.2.1');
      await tester.enterText(field('端口'), '1080');
      await tap('保存');
      expect(vault.data.entries.single.protocol, 'socks5');
      final id = vault.data.selected;
      await tap('编辑节点');
      await tester.enterText(field('名称'), 'Changed');
      await tap('保存');
      expect(vault.data.entries.single.name, 'Changed');
      expect(vault.data.selected, id);
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpAndSettle();
      expect(find.text('已选择 · Changed'), findsNothing);
      expect(find.text('Changed'), findsOneWidget);
      await tester.tap(find.byTooltip('节点操作'));
      await tester.pumpAndSettle();
      await tap('删除');
      await tap('取消');
      expect(vault.data.entries, hasLength(1));
    },
  );
}
