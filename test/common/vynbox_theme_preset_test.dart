import 'dart:convert';

import 'package:bett_box/common/vynbox_theme_preset.dart';
import 'package:bett_box/l10n/l10n.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/views/vynbox_theme_presets_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _InMemoryThemeSetting extends ThemeSetting {
  ThemeProps _initial;
  _InMemoryThemeSetting(this._initial);

  @override
  ThemeProps build() => _initial;

  @override
  void updateState(ThemeProps Function(ThemeProps state) builder) {
    state = builder(state);
    _initial = state;
  }
}

void main() {
  group('VynBoxThemePresets cross-platform schema (vynbox.theme.v1)', () {
    test('provides all 7 official presets with valid round-trip JSON', () {
      expect(VynBoxThemePresets.official.length, 7);
      final ids = VynBoxThemePresets.official.map((e) => e.id).toSet();
      expect(ids, {
        'vynbox-classic',
        'vynbox-minimal',
        'vynbox-pure-black',
        'vynbox-glass',
        'vynbox-tech',
        'vynbox-fresh',
        'classic-bettbox',
      });

      for (final preset in VynBoxThemePresets.official) {
        final raw = preset.toPrettyJson();
        final imported = VynBoxThemePresets.importJson(raw);
        expect(imported.success, isTrue, reason: 'Failed preset ${preset.id}');
        expect(imported.warnings, isEmpty);
        expect(imported.config!.id, preset.id);
        expect(imported.config!.appearance, preset.appearance);
        expect(imported.config!.primaryColorValue, preset.primaryColorValue);
        expect(imported.config!.accentColorValue, preset.accentColorValue);
        expect(imported.config!.cardRadius, preset.cardRadius);
        expect(imported.config!.density, preset.density);
        expect(imported.config!.glassEffect, preset.glassEffect);
      }
    });

    test('rejects forbidden secret/script fields, bad schema, and oversized payloads', () {
      final withSecret = jsonEncode({
        'schema': vynboxThemeSchemaVersion,
        'name': 'Bad Theme',
        'proxyPassword': 'leaked',
      });
      final secretRes = VynBoxThemePresets.importJson(withSecret);
      expect(secretRes.success, isFalse);
      expect(secretRes.errors.first, contains('forbidden field'));

      final withScript = jsonEncode({
        'schema': vynboxThemeSchemaVersion,
        'customScript': 'alert(1)',
      });
      expect(VynBoxThemePresets.importJson(withScript).success, isFalse);

      final badSchema = jsonEncode({'schema': 'unknown.v99'});
      expect(VynBoxThemePresets.importJson(badSchema).success, isFalse);

      final huge = '{"schema":"$vynboxThemeSchemaVersion","name":"${'a' * 70000}"}';
      final hugeRes = VynBoxThemePresets.importJson(huge);
      expect(hugeRes.success, isFalse);
      expect(hugeRes.errors.first, contains('64 KiB'));
    });

    test('clamps out-of-range numeric values and warns on unknown non-secret keys', () {
      final raw = jsonEncode({
        'schema': vynboxThemeSchemaVersion,
        'id': 'custom 1',
        'name': '<b>Ocean</b>',
        'primaryColor': 'not-a-hex',
        'cardRadius': 999,
        'cardOpacity': 0.1,
        'unknownFutureFlag': true,
      });
      final res = VynBoxThemePresets.importJson(raw);
      expect(res.success, isTrue);
      expect(res.config!.cardRadius, 32.0);
      expect(res.config!.cardOpacity, 0.55);
      expect(res.config!.name, isNot(contains('<')));
      expect(res.warnings.length, greaterThanOrEqualTo(4));
    });

    test('applyVynBoxThemeConfig & exportVynBoxThemeConfig preserve existing Bettbox settings', () {
      const base = ThemeProps(
        useHarmonyFont: true,
        usePhosphorIcons: false,
      );
      final tech = VynBoxThemePresets.byId('vynbox-tech');
      final applied = applyVynBoxThemeConfig(base, tech);
      expect(applied.themeMode, ThemeMode.dark);
      expect(applied.primaryColor, tech.primaryColorValue);
      expect(applied.primaryColors, contains(tech.primaryColorValue));
      expect(applied.useHarmonyFont, isTrue);
      expect(applied.usePhosphorIcons, isFalse);

      final exported = exportVynBoxThemeConfig(applied);
      final roundTrip = VynBoxThemePresets.importJson(exported.toPrettyJson());
      expect(roundTrip.success, isTrue);
      expect(roundTrip.config!.primaryColorValue, tech.primaryColorValue);
      expect(roundTrip.config!.appearance, VynBoxThemeAppearance.dark);
    });
  });

  testWidgets('VynBoxThemePresetsSection renders 7 presets and updates ThemeSetting', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        themeSettingProvider.overrideWith(
          () => _InMemoryThemeSetting(const ThemeProps()),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(child: VynBoxThemePresetsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('VynBox 官方预设与跨平台主题'), findsOneWidget);
    expect(find.text('VynBox 科技'), findsOneWidget);
    expect(find.text('经典布局'), findsOneWidget);
    expect(find.text('导出跨平台主题 JSON (vynbox.theme.v1)'), findsOneWidget);
    expect(find.text('导入跨平台主题 JSON'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'VynBox 科技'));
    await tester.pumpAndSettle();

    final updated = container.read(themeSettingProvider);
    expect(updated.themeMode, ThemeMode.dark);
    expect(updated.primaryColor, 0xFF00B8A9);
  });
}
