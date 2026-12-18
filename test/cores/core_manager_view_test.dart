import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/l10n/l10n.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/views/core_manager.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _InMemoryCoreManagerNotifier extends CoreManagerNotifier {
  final CoreManagerState _initial;
  _InMemoryCoreManagerNotifier(this._initial);

  @override
  CoreManagerState build() => _initial;

  @override
  Future<void> refresh() async {}

  @override
  Future<void> setVersionLocked(bool locked) async {
    state = state.copyWith(versionLocked: locked);
  }
}

void main() {
  testWidgets(
    'CoreManagerView renders Bettbox-native sections, toggles version lock, and lists planned cores read-only',
    (tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('vynbox_ui_core_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final bundled = File(p.join(tmpDir.path, 'VynBoxCore.exe'))
        ..writeAsBytesSync([0x4D, 0x5A, ...List.filled(128, 0x20)]);
      final mgr = CoreManager(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: bundled.path,
        isAndroid: false,
        isWindowsOverride: true,
      );
      await tester.runAsync(() => mgr.initialize());

      final container = ProviderContainer(
        overrides: [
          coreManagerProvider.overrideWith(
            () => _InMemoryCoreManagerNotifier(mgr.state),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.delegate.supportedLocales,
            home: const Scaffold(body: CoreManagerView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active Core & Multi-Core sections visible
      expect(find.text('Active Core'), findsOneWidget);
      expect(find.text('Supported Cores (Multi-Core)'), findsOneWidget);
      expect(find.textContaining('Mihomo Smart'), findsWidgets);
      expect(find.textContaining('sing-box'), findsWidgets);
      expect(find.textContaining('Xray-core'), findsWidgets);

      // Scroll cleanly to Version Lock switch and toggle interactively
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Lock Core Version'),
        120,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      final lockSwitch = find.byType(Switch).first;
      await tester.ensureVisible(lockSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(lockSwitch).value, isFalse);
      await tester.tap(lockSwitch);
      await tester.pumpAndSettle();
      expect(container.read(coreManagerProvider).versionLocked, isTrue);
      expect(tester.widget<Switch>(lockSwitch).value, isTrue);

      // Verify Multi-Core Config Mode & Capability Matrix entries are visible
      await tester.scrollUntilVisible(
        find.text('Multi-Core Config Mode'),
        120,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Unified Auto-Translation'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Multi-Core Capability Matrix'),
        120,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Multi-Core Capability Matrix'), findsOneWidget);

      // Scroll further to verify Concord appears honestly in experimental read-only section
      await tester.scrollUntilVisible(
        find.textContaining('Concord'),
        150,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Concord'), findsWidgets);
    },
  );
}
