import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/config.dart';
import 'package:bett_box/providers/app.dart';
import 'package:bett_box/widgets/app_update_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FixedViewSize extends ViewSize {
  @override
  Size build() => const Size(900, 700);
}

void main() {
  group('All-platform in-app update policy', () {
    test('parseUpdateFeedPayload detects strictly newer releases and parses metadata', () {
      final update = parseUpdateFeedPayload(
        {
          'schemaVersion': 1,
          'tag': 'v2.1.2',
          'releaseName': 'VynBox v2.1.2',
          'releaseNotes': '• All-platform in-app update push prompt',
          'publishedAt': '2026-12-30',
          'htmlUrl': 'https://github.com/Lcy040109/VynBox/releases/tag/v2.1.2',
        },
        currentVersion: '2.1.1',
      );
      expect(update, isNotNull);
      expect(update!['tag_name'], 'v2.1.2');
      expect(update['title'], 'VynBox v2.1.2');
      expect(update['notes'], '• All-platform in-app update push prompt');
      expect(update['published_at'], '2026-12-30');
      expect(
        update['html_url'],
        'https://github.com/Lcy040109/VynBox/releases/tag/v2.1.2',
      );
      expect(update['source'], 'feed');
    });

    test('parseUpdateFeedPayload ignores equal or older versions', () {
      expect(
        parseUpdateFeedPayload(
          {'tag': 'v2.1.2'},
          currentVersion: '2.1.2',
        ),
        isNull,
      );
      expect(
        parseUpdateFeedPayload(
          {'tag': 'v2.1.1'},
          currentVersion: '2.1.2',
        ),
        isNull,
      );
    });

    test('shouldAutoPromptUpdate respects skipped version and re-prompts on newer version', () {
      expect(
        shouldAutoPromptUpdate(tagName: 'v2.1.2'),
        isTrue,
      );
      expect(
        shouldAutoPromptUpdate(tagName: 'v2.1.2', promptedTag: 'v2.1.2'),
        isFalse,
      );
      expect(
        shouldAutoPromptUpdate(tagName: 'v2.1.2', skippedTag: 'v2.1.2'),
        isFalse,
      );
      expect(
        shouldAutoPromptUpdate(tagName: 'v2.1.3', skippedTag: 'v2.1.2'),
        isTrue,
      );
    });

    test('AppSettingProps defaults to auto-check enabled and silent auto-download disabled', () {
      const defaults = AppSettingProps();
      expect(defaults.autoCheckUpdate, isTrue);
      expect(defaults.autoDownloadUpdate, isFalse);

      final fromEmptyJson = AppSettingProps.fromJson(const {});
      expect(fromEmptyJson.autoCheckUpdate, isTrue);
      expect(fromEmptyJson.autoDownloadUpdate, isFalse);
    });

    test('AppUpdater.releaseFile maps Android, Windows, and macOS packages without router collisions', () {
      expect(
        AppUpdater.releaseFile('v2.1.2', 'android-arm64-v8a.apk'),
        'VynBox-Android-v2.1.2-arm64-v8a.apk',
      );
      expect(
        AppUpdater.releaseFile('v2.1.2', 'windows-amd64-setup.exe'),
        'VynBox-Windows-v2.1.2-x64.exe',
      );
      expect(
        AppUpdater.releaseFile('v2.1.2', 'macos-arm64.dmg'),
        'VynBox-macOS-v2.1.2-arm64.dmg',
      );
      expect(
        AppUpdater.releaseFile('v2.1.2', 'macos-x64.dmg'),
        'VynBox-macOS-v2.1.2-x64.dmg',
      );
      expect(
        AppUpdater.releaseFile('v2.1.2', 'android-arm64-v8a.apk'),
        isNot(contains('OpenWrt')),
      );
    });
  });

  group('AppUpdatePromptDialog user choices', () {
    Future<AppUpdatePromptAction?> pumpAndTap(
      WidgetTester tester, {
      required bool canDirectDownload,
      required String buttonLabel,
      bool isReadyToInstall = false,
      bool allowSkip = true,
    }) async {
      AppUpdatePromptAction? result;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [viewSizeProvider.overrideWith(_FixedViewSize.new)],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showDialog<AppUpdatePromptAction>(
                      context: context,
                      builder: (_) => AppUpdatePromptDialog(
                        currentVersion: '2.1.1',
                        tagName: 'v2.1.2',
                        releaseTitle: 'VynBox v2.1.2',
                        releaseNotes: '• 全平台应用内更新推送弹窗',
                        publishedAt: '2026-12-30',
                        canDirectDownload: canDirectDownload,
                        isReadyToInstall: isReadyToInstall,
                        allowSkip: allowSkip,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('v2.1.1  →  v2.1.2'), findsOneWidget);
      expect(find.text(buttonLabel), findsOneWidget);

      await tester.tap(find.text(buttonLabel));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('returns update when user chooses immediate update', (tester) async {
      final res = await pumpAndTap(
        tester,
        canDirectDownload: true,
        buttonLabel: '立即更新',
      );
      expect(res, AppUpdatePromptAction.update);
    });

    testWidgets('returns later when user declines update', (tester) async {
      final res = await pumpAndTap(
        tester,
        canDirectDownload: true,
        buttonLabel: '暂不更新',
      );
      expect(res, AppUpdatePromptAction.later);
    });

    testWidgets('returns skip when user skips version', (tester) async {
      final res = await pumpAndTap(
        tester,
        canDirectDownload: false,
        buttonLabel: '跳过此版本',
      );
      expect(res, AppUpdatePromptAction.skip);
    });

    testWidgets('external platforms (iOS/Portable) offer 前往下载 and 暂不更新', (tester) async {
      final res = await pumpAndTap(
        tester,
        canDirectDownload: false,
        buttonLabel: '前往下载',
      );
      expect(res, AppUpdatePromptAction.update);
    });
  });
}
