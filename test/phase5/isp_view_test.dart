import 'dart:io';

import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:bett_box/views/phase5_center.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'paste, preview, confirm and reopen encrypted resource without exposing credentials',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('isp-view-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final store = StaticIspStore(temp.path);
      Future<void> open() async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(body: StaticIspView(storeForTest: store)),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
      }

      await open();
      await tap('添加代理');
      await tap('粘贴链接');
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, '192.0.2.2:1080');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确认导入（0）'))
            .onPressed,
        isNull,
      );
      await tester.enterText(
        field,
        'socks5://example-user:example%40secret@192.0.2.2:1080#Example',
      );
      await tester.pump();
      expect(find.text('Example'), findsOneWidget);
      expect(find.textContaining('已脱敏'), findsOneWidget);
      expect(store.loadSync(), isEmpty);
      await tap('确认导入（1）');

      // Platform file I/O completes on real time, while animations use test time.
      for (
        var i = 0;
        i < 100 && find.textContaining('Example').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.textContaining('Example'), findsOneWidget);
      expect(store.loadSync().single.secret, 'example@secret');
      await tester.pumpWidget(const SizedBox.shrink());
      await open();
      expect(find.textContaining('Example'), findsOneWidget);
      expect(find.textContaining('已脱敏'), findsOneWidget);
      expect(find.textContaining('example-user'), findsNothing);
      expect(find.textContaining('secret'), findsNothing);
    },
    skip: !Platform.isWindows,
  );
}
