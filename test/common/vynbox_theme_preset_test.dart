import 'dart:convert';

import 'package:bett_box/common/vynbox_theme_preset.dart';
import 'package:flutter_test/flutter_test.dart';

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
  });
}
