import 'package:bett_box/main_apple.dart';
import 'package:bett_box/apple/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Apple first launch requires separate explicit agreement', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const AppleEntry());
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.text('一键复制并填写'));
    await tester.pumpAndSettle();
    final text = tester
        .widget<TextField>(find.byType(TextField))
        .controller!
        .text;
    expect(text, startsWith('本软件为开源免费软件'));
    expect(find.text(text), findsNWidgets(2));
    expect(find.byType(AppleWorkspace), findsNothing);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    await tester.tap(find.text('同意'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(AppleWorkspace), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const AppleEntry());
    await tester.pump();
    await tester.pump();
    expect(find.byType(AppleWorkspace), findsOneWidget);
  });
}
