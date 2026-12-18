import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/l10n/l10n.dart';
import 'package:bett_box/views/core_capability_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('CoreCapabilityMatrix data invariants', () {
    test('every row covers all 5 CoreKinds with non-empty localized notes', () {
      expect(CoreCapabilityMatrix.rows, isNotEmpty);
      final ids = <String>{};
      for (final row in CoreCapabilityMatrix.rows) {
        expect(ids.add(row.id), isTrue, reason: 'Duplicate row id: ${row.id}');
        expect(row.nameEn.trim(), isNotEmpty);
        expect(row.nameZh.trim(), isNotEmpty);
        for (final kind in CoreKind.values) {
          final cell = row.cells[kind];
          expect(cell, isNotNull, reason: '${row.id} missing ${kind.id}');
          expect(cell!.noteEn.trim(), isNotEmpty);
          expect(cell.noteZh.trim(), isNotEmpty);
        }
      }
    });

    test('every category is populated and matches honest VynBox boundaries', () {
      for (final cat in CoreMatrixCategory.values) {
        expect(CoreCapabilityMatrix.rowsForCategory(cat).length, greaterThanOrEqualTo(3));
      }
      expect(
        CoreCapabilityMatrix.rowsForCategory(null).length,
        CoreCapabilityMatrix.rows.length,
      );

      CoreMatrixRow rowById(String id) =>
          CoreCapabilityMatrix.rows.firstWhere((r) => r.id == id);

      expect(
        rowById('hysteria2_tuic').cellFor(CoreKind.xray).level,
        CoreMatrixSupportLevel.unsupported,
      );
      expect(
        rowById('hysteria2_tuic').cellFor(CoreKind.singBox).level,
        CoreMatrixSupportLevel.supported,
      );
      expect(
        rowById('xhttp').cellFor(CoreKind.xray).level,
        CoreMatrixSupportLevel.supported,
      );
      expect(
        rowById('xhttp').cellFor(CoreKind.singBox).level,
        CoreMatrixSupportLevel.unsupported,
      );
      expect(
        rowById('smart_group').cellFor(CoreKind.mihomoSmart).level,
        CoreMatrixSupportLevel.supported,
      );
      expect(
        rowById('smart_group').cellFor(CoreKind.mihomo).level,
        CoreMatrixSupportLevel.unsupported,
      );
      expect(
        rowById('android_arm64').cellFor(CoreKind.singBox).level,
        CoreMatrixSupportLevel.limited,
      );
      expect(
        rowById('android_arm64').cellFor(CoreKind.concord).level,
        CoreMatrixSupportLevel.unsupported,
      );

      // Concord is strictly Phase 6 experimental/read-only: never falsely marked supported.
      for (final row in CoreCapabilityMatrix.rows) {
        final level = row.cellFor(CoreKind.concord).level;
        expect(
          level,
          isNot(CoreMatrixSupportLevel.supported),
          reason: 'Concord must not be claimed supported on ${row.id}',
        );
        expect(
          level,
          isNot(CoreMatrixSupportLevel.variantSupported),
          reason: 'Concord must not be claimed variantSupported on ${row.id}',
        );
      }
    });
  });

  group('CoreCapabilityMatrixView widget', () {
    Widget buildHarness(Locale locale) {
      return MaterialApp(
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: const Scaffold(body: CoreCapabilityMatrixView()),
      );
    }

    testWidgets('renders filters, filters categories, and shows honest boundary (en)', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness(const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.text('All'), findsOneWidget);
      expect(find.text('Protocols'), findsWidgets);
      expect(find.text('Security & Transport'), findsWidgets);
      expect(find.text('SOCKS4 / SOCKS5'), findsOneWidget);

      // Switch to Security & Transport filter
      await tester.tap(find.widgetWithText(ChoiceChip, 'Security & Transport'));
      await tester.pumpAndSettle();

      expect(find.text('SOCKS4 / SOCKS5'), findsNothing);
      expect(find.text('TLS / uTLS / REALITY'), findsOneWidget);
      expect(find.text('XHTTP (SplitHTTP)'), findsOneWidget);

      // Switch back to All
      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await tester.pumpAndSettle();
      expect(find.text('SOCKS4 / SOCKS5'), findsOneWidget);

      // Scroll to bottom honest boundary statement
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.textContaining('Honest boundary'),
        200,
        scrollable: scrollable,
      );
      expect(find.textContaining('Honest boundary'), findsOneWidget);
    });

    testWidgets('renders localized Chinese capability rows cleanly (zh_CN)', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness(const Locale('zh', 'CN')));
      await tester.pumpAndSettle();

      expect(find.text('全部维度'), findsOneWidget);
      expect(find.text('协议与隧道'), findsWidgets);
      expect(find.text('Hysteria2 与 TUIC'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, '平台与治理'));
      await tester.pumpAndSettle();

      expect(find.text('Android ARM64（单 VPN 统一接管）'), findsOneWidget);
      expect(find.text('Hysteria2 与 TUIC'), findsNothing);
    });
  });
}
