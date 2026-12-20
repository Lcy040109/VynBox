import 'package:bett_box/common/common.dart';
import 'package:bett_box/providers/app.dart';
import 'package:bett_box/widgets/disclaimer_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FixedViewSize extends ViewSize {
  @override
  Size build() => const Size(420, 840);
}

void main() {
  test('new release files distinguish Android from router APKs', () {
    expect(AppUpdater.releaseFile('v1.1.2', 'android-arm64-v8a.apk'),
        'VynBox-Android-v1.1.2-arm64-v8a.apk');
    expect(AppUpdater.releaseFile('1.1.10', 'windows-amd64-setup.exe'),
        'VynBox-Windows-v1.1.10-x64.exe');
    expect(AppUpdater.releaseFile('v1.1.1', 'windows-amd64-setup.exe'),
        'VynBox-1.1.1-windows-amd64-setup.exe');
  });

  test('VynBox brand identity and updater isolation', () {
    expect(AppIdentity.productName, 'VynBox');
    expect(AppIdentity.packageId, 'com.vynbox.client');
    expect(AppIdentity.displayName, 'VynBox');
    expect(AppIdentity.mainExecutableName, 'VynBox');
    expect(AppIdentity.coreExecutableName, 'VynBoxCore');
    expect(AppIdentity.tunDeviceName, 'VynBox');
    expect(WindowsHelperIdentity.serviceName, 'VynBoxHelperService');
    expect(WindowsHelperIdentity.pipeName, r'\\.\pipe\VynBox.Helper');
    expect(repository, isNot('appshubcc/Bettbox'));
    expect(repository, contains('VynBox'));
    expect(AppUpdater().assetName('v1.0.0'), startsWith('VynBox-1.0.0-'));
  });

  test('disclaimerInputMatches normalizes punctuation and rejects partial input', () {
    const expected = '本软件为开源免费软件，仅供学习交流！';
    expect(disclaimerInputMatches('', expected), isFalse);
    expect(disclaimerInputMatches('本软件为开源免费软件', expected), isFalse);
    expect(disclaimerInputMatches('本软件为开源免费软件, 仅供学习交流!', expected), isTrue);
    expect(disclaimerInputMatches(expected, expected), isTrue);
  });

  testWidgets('DisclaimerConfirmDialog returns false without matching text and true when typed', (tester) async {
    const desc = '本软件为开源免费软件，仅供测试使用！';
    bool? result;
    var acceptedCallbackCalled = false;

    Future<void> pumpDialog() async {
      result = null;
      acceptedCallbackCalled = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [viewSizeProvider.overrideWith(_FixedViewSize.new)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showDialog<bool>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => DisclaimerConfirmDialog(
                      title: '免责声明',
                      disclaimerText: desc,
                      mustAccept: true,
                      exitLabel: '退出',
                      agreeLabel: '同意',
                      closeLabel: '关闭',
                      onAccept: () => acceptedCallbackCalled = true,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    // 1) Clicking agree with empty input returns false (closes app)
    await pumpDialog();
    await tester.tap(find.text('同意'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(acceptedCallbackCalled, isFalse);

    // 2) Clicking agree with partial input returns false (closes app)
    await pumpDialog();
    await tester.enterText(find.byType(TextField), '本软件为开源免费软件');
    await tester.pump();
    await tester.tap(find.text('同意'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(acceptedCallbackCalled, isFalse);

    await pumpDialog();
    await tester.enterText(find.byType(TextField), '部分内容');
    await tester.tap(find.text('一键复制并填写'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, desc);
    expect(result, isNull);
    expect(acceptedCallbackCalled, isFalse);
    await tester.tap(find.text('同意'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(acceptedCallbackCalled, isTrue);

    // 3) Typing full disclaimer returns true and invokes onAccept
    await pumpDialog();
    await tester.enterText(find.byType(TextField), '本软件为开源免费软件,仅供测试使用!');
    await tester.pump();
    await tester.tap(find.text('同意'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(acceptedCallbackCalled, isTrue);
  });
}
