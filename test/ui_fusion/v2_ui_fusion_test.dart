import 'dart:convert';

import 'package:bett_box/common/color.dart';
import 'package:bett_box/common/vynbox_theme_preset.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/views/dashboard/widgets/country_landmark_art.dart';
import 'package:bett_box/views/dashboard/widgets/dashboard_style_picker.dart';
import 'package:bett_box/views/dashboard/widgets/traffic_beat_chart.dart';
import 'package:bett_box/views/vynbox_theme_presets_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('VynBox v2.0 UI Fusion Models & OLED Pure Black Theme', () {
    test('AppSettingProps persists dashboardStyle and falls back safely', () {
      const defaults = AppSettingProps();
      expect(defaults.dashboardStyle, DashboardStyle.landmark);

      for (final style in DashboardStyle.values) {
        final raw = jsonDecode(
          jsonEncode(defaults.copyWith(dashboardStyle: style).toJson()),
        ) as Map<String, dynamic>;
        final restored = AppSettingProps.safeFromJson(raw);
        expect(restored.dashboardStyle, style);
        expect(style.label(isZh: true), isNotEmpty);
        expect(style.label(isZh: false), isNotEmpty);
        expect(style.subtitle(isZh: true), isNotEmpty);
      }

      // Backward compatibility: legacy config without dashboardStyle defaults cleanly.
      final legacy = AppSettingProps.safeFromJson({'locale': 'zh_CN'});
      expect(legacy.dashboardStyle, DashboardStyle.landmark);
    });

    test('ThemeProps persists pureBlackDark and applies true #000000 OLED surface', () {
      const initial = ThemeProps();
      expect(initial.pureBlackDark, isFalse);

      final oledPreset = VynBoxThemePresets.official.firstWhere(
        (p) => p.appearance == VynBoxThemeAppearance.pureBlack,
      );
      final applied = applyVynBoxThemeConfig(initial, oledPreset);
      expect(applied.themeMode, ThemeMode.dark);
      expect(applied.pureBlackDark, isTrue);

      final exported = exportVynBoxThemeConfig(applied);
      expect(exported.appearance, VynBoxThemeAppearance.pureBlack);

      final darkScheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF007AFF),
        brightness: Brightness.dark,
      );
      final oledScheme = darkScheme.toOledPureBlack();
      expect(oledScheme.surface, const Color(0xFF000000));
      expect(oledScheme.surfaceContainerLowest, const Color(0xFF000000));
      expect(oledScheme.surfaceContainerLow, const Color(0xFF121214));

      // Light scheme must not be blackened.
      final lightScheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF007AFF),
        brightness: Brightness.light,
      );
      expect(lightScheme.toOledPureBlack().surface, lightScheme.surface);
    });

    test('Curated accent swatches expose 8 distinct colors', () {
      expect(VynBoxAccentSwatch.curated.length, 8);
      final uniqueValues = VynBoxAccentSwatch.curated
          .map((s) => s.colorValue)
          .toSet();
      expect(uniqueValues.length, 8);
    });
  });

  group('Panoramic City Landmark Resolver & Renderer', () {
    test('Infers ISO country codes from flag emojis, Chinese, and English names', () {
      expect(inferCountryCodeFromNodeName('🇯🇵 Tokyo 01'), 'JP');
      expect(inferCountryCodeFromNodeName('香港 BGP 专线'), 'HK');
      expect(inferCountryCodeFromNodeName('US Los Angeles GIA'), 'US');
      expect(inferCountryCodeFromNodeName('新加坡 IEPL'), 'SG');
      expect(inferCountryCodeFromNodeName('台北 101 节点'), 'TW');
      expect(inferCountryCodeFromNodeName('UK London Residential'), 'GB');
      expect(inferCountryCodeFromNodeName('法兰克福 DE-02'), 'DE');
      expect(inferCountryCodeFromNodeName('Paris FR'), 'FR');
      expect(inferCountryCodeFromNodeName('首尔 KR-01'), 'KR');
      expect(inferCountryCodeFromNodeName('Mystery Node'), '');

      expect(
        resolveLandmarkCountryCode(
          liveCountryCode: null,
          activeNodeName: '🇯🇵 Osaka',
          useProxyExit: true,
        ),
        'JP',
      );
      expect(
        resolveLandmarkCountryCode(
          liveCountryCode: 'SG',
          activeNodeName: 'US-01',
          useProxyExit: true,
        ),
        'SG',
      );
      expect(
        resolveLandmarkCountryCode(
          liveCountryCode: null,
          activeNodeName: 'Unknown Node',
          useProxyExit: true,
        ),
        'WORLD',
      );
      expect(countryCodeToFlagEmoji('JP'), '🇯🇵');
      expect(landmarkCityLabel('JP', isZh: true), contains('东京'));
    });

    testWidgets('CountryLandmarkArt renders multiple cities and WORLD without error', (
      tester,
    ) async {
      for (final code in ['JP', 'HK', 'US', 'SG', 'GB', 'FR', 'WORLD']) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CountryLandmarkArt(
                countryCode: code,
                accentColor: const Color(0xFF007AFF),
                isDark: code == 'HK' || code == 'US',
                connected: code != 'WORLD',
              ),
            ),
          ),
        );
        expect(find.byType(CountryLandmarkArt), findsOneWidget);
      }
    });
  });

  group('Five-Core Dynamic Capability Honesty & Telemetry Widgets', () {
    test('VynBoxCoreCapabilityStrip derives tags strictly from each of the 5 cores', () {
      for (final kind in CoreKind.values) {
        final cap = CoreRegistry.adapterFor(kind).capability;
        final tags = VynBoxCoreCapabilityStrip.capabilityTags(
          cap,
          CoreConfigMode.unified,
          isZh: true,
        );
        expect(tags, isNotEmpty);
        expect(tags.contains('Smart 策略'), cap.supportsSmartGroup);
        expect(tags.contains('TUN'), cap.supportsTun);
        expect(tags.contains('链式前置'), cap.supportsDialerProxy);
      }

      // Specific honesty checks: Concord supports JSON-RPC / REST + Smart Group;
      // sing-box & Xray expose unified YAML / native JSON mode honestly.
      final concordTags = VynBoxCoreCapabilityStrip.capabilityTags(
        CoreRegistry.adapterFor(CoreKind.concord).capability,
        CoreConfigMode.unified,
        isZh: true,
      );
      expect(concordTags, contains('JSON-RPC / REST'));

      final singBoxNativeTags = VynBoxCoreCapabilityStrip.capabilityTags(
        CoreRegistry.adapterFor(CoreKind.singBox).capability,
        CoreConfigMode.native,
        isZh: true,
      );
      expect(singBoxNativeTags, contains('原生 JSON'));
    });

    testWidgets('VynBoxTrafficBeatChart & VynBoxLatencyBadge render real metrics', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                VynBoxTrafficBeatChart(
                  history: [
                    Traffic(up: 1024, down: 4096),
                    Traffic(up: 2048, down: 16384),
                    Traffic(up: 512, down: 8192),
                  ],
                ),
                const VynBoxLatencyBadge(delayMs: 42),
                const VynBoxLatencyBadge(delayMs: -1),
                const VynBoxLatencyBadge(delayMs: null),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(VynBoxTrafficBeatChart), findsOneWidget);
      expect(find.text('42ms'), findsOneWidget);
      expect(find.text('Timeout'), findsOneWidget);
      expect(find.text('--'), findsOneWidget);
    });

    testWidgets('DashboardStylePreviewGrid switches across all 4 styles', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: DashboardStylePreviewGrid()),
          ),
        ),
      );

      expect(container.read(appSettingProvider).dashboardStyle, DashboardStyle.landmark);

      await tester.tap(find.text(DashboardStyle.classic.label(isZh: false)));
      await tester.pumpAndSettle();
      expect(container.read(appSettingProvider).dashboardStyle, DashboardStyle.classic);

      await tester.tap(find.text(DashboardStyle.spotlight.label(isZh: false)));
      await tester.pumpAndSettle();
      expect(container.read(appSettingProvider).dashboardStyle, DashboardStyle.spotlight);

      await tester.tap(find.text(DashboardStyle.minimal.label(isZh: false)));
      await tester.pumpAndSettle();
      expect(container.read(appSettingProvider).dashboardStyle, DashboardStyle.minimal);

      await tester.tap(find.text(DashboardStyle.landmark.label(isZh: false)));
      await tester.pumpAndSettle();
      expect(container.read(appSettingProvider).dashboardStyle, DashboardStyle.landmark);
    });
  });
}
