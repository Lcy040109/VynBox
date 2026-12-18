import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Official cross-platform theme schema version shared between Flutter
/// (Android / Windows / macOS / Linux) and VynBox OpenWrt Web UI.
const String vynboxThemeSchemaVersion = 'vynbox.theme.v1';

/// Maximum byte size accepted when importing a VynBox theme JSON payload.
const int vynboxThemeMaxBytes = 64 * 1024;

/// Theme appearance mode across all VynBox clients.
enum VynBoxThemeAppearance {
  system('system'),
  light('light'),
  dark('dark'),
  pureBlack('pure-black');

  final String id;
  const VynBoxThemeAppearance(this.id);

  static VynBoxThemeAppearance fromId(String? value) {
    for (final mode in values) {
      if (mode.id == value) return mode;
    }
    return system;
  }
}

/// Layout density profile across mobile, desktop, and OpenWrt browsers.
enum VynBoxDensityMode {
  standard('standard'),
  compact('compact'),
  lowResource('low-resource');

  final String id;
  const VynBoxDensityMode(this.id);

  static VynBoxDensityMode fromId(String? value) {
    for (final mode in values) {
      if (mode.id == value) return mode;
    }
    return standard;
  }
}

/// Cross-platform theme configuration model (`vynbox.theme.v1`).
///
/// Strictly stores visual tokens only — never proxy credentials, subscriptions,
/// or executable code.
@immutable
class VynBoxThemeConfig {
  final String id;
  final String name;
  final String nameZh;
  final VynBoxThemeAppearance appearance;
  final int primaryColorValue;
  final int accentColorValue;
  final double cardRadius;
  final double cardOpacity;
  final bool cardShadow;
  final double cardGap;
  final VynBoxDensityMode density;
  final bool animationsEnabled;
  final double animationScale;
  final bool glassEffect;

  const VynBoxThemeConfig({
    required this.id,
    required this.name,
    required this.nameZh,
    required this.appearance,
    required this.primaryColorValue,
    required this.accentColorValue,
    this.cardRadius = 24.0,
    this.cardOpacity = 1.0,
    this.cardShadow = true,
    this.cardGap = 14.0,
    this.density = VynBoxDensityMode.standard,
    this.animationsEnabled = true,
    this.animationScale = 1.0,
    this.glassEffect = false,
  });

  static String toHexRgb(int argb) {
    final rgb = argb & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static int? parseHexRgb(String? raw) {
    if (raw == null) return null;
    final clean = raw.trim();
    final match = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(clean);
    if (match == null) return null;
    return 0xFF000000 | int.parse(match.group(1)!, radix: 16);
  }

  Map<String, Object?> toJson() => {
    'schema': vynboxThemeSchemaVersion,
    'id': id,
    'name': name,
    'nameZh': nameZh,
    'appearance': appearance.id,
    'primaryColor': toHexRgb(primaryColorValue),
    'accentColor': toHexRgb(accentColorValue),
    'cardRadius': cardRadius,
    'cardOpacity': cardOpacity,
    'cardShadow': cardShadow,
    'cardGap': cardGap,
    'density': density.id,
    'animationsEnabled': animationsEnabled,
    'animationScale': animationScale,
    'glassEffect': glassEffect,
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Result of safely validating and importing a `vynbox.theme.v1` JSON payload.
@immutable
class VynBoxThemeImportResult {
  final VynBoxThemeConfig? config;
  final List<String> errors;
  final List<String> warnings;

  const VynBoxThemeImportResult({
    this.config,
    this.errors = const [],
    this.warnings = const [],
  });

  bool get success => config != null && errors.isEmpty;
}

/// Official VynBox preset themes & safe cross-platform JSON importer.
class VynBoxThemePresets {
  static const List<String> _forbiddenSecretKeys = [
    'password',
    'secret',
    'token',
    'uuid',
    'privatekey',
    'subscription',
    'script',
    'javascript',
    'html',
  ];

  static const List<VynBoxThemeConfig> official = [
    VynBoxThemeConfig(
      id: 'vynbox-classic',
      name: 'VynBox Classic',
      nameZh: 'VynBox 经典',
      appearance: VynBoxThemeAppearance.system,
      primaryColorValue: 0xFF1F6FEB,
      accentColorValue: 0xFF0EA5E9,
      cardRadius: 24,
      cardOpacity: 1.0,
      cardShadow: true,
      cardGap: 14,
    ),
    VynBoxThemeConfig(
      id: 'vynbox-minimal',
      name: 'VynBox Minimal',
      nameZh: 'VynBox 极简',
      appearance: VynBoxThemeAppearance.light,
      primaryColorValue: 0xFF18181B,
      accentColorValue: 0xFF52525B,
      cardRadius: 18,
      cardOpacity: 1.0,
      cardShadow: false,
      cardGap: 12,
      density: VynBoxDensityMode.compact,
    ),
    VynBoxThemeConfig(
      id: 'vynbox-pure-black',
      name: 'VynBox Pure Black',
      nameZh: 'VynBox 纯黑',
      appearance: VynBoxThemeAppearance.pureBlack,
      primaryColorValue: 0xFF60A5FA,
      accentColorValue: 0xFF38BDF8,
      cardRadius: 22,
      cardOpacity: 1.0,
      cardShadow: false,
      cardGap: 14,
    ),
    VynBoxThemeConfig(
      id: 'vynbox-glass',
      name: 'VynBox Glass',
      nameZh: 'VynBox 玻璃',
      appearance: VynBoxThemeAppearance.system,
      primaryColorValue: 0xFF4F46E5,
      accentColorValue: 0xFF06B6D4,
      cardRadius: 24,
      cardOpacity: 0.82,
      cardShadow: true,
      cardGap: 16,
      glassEffect: true,
    ),
    VynBoxThemeConfig(
      id: 'vynbox-tech',
      name: 'VynBox Tech',
      nameZh: 'VynBox 科技',
      appearance: VynBoxThemeAppearance.dark,
      primaryColorValue: 0xFF00B8A9,
      accentColorValue: 0xFF22D3EE,
      cardRadius: 20,
      cardOpacity: 0.96,
      cardShadow: true,
      cardGap: 14,
    ),
    VynBoxThemeConfig(
      id: 'vynbox-fresh',
      name: 'VynBox Fresh',
      nameZh: 'VynBox 清新',
      appearance: VynBoxThemeAppearance.light,
      primaryColorValue: 0xFF0F9D8A,
      accentColorValue: 0xFF34D399,
      cardRadius: 24,
      cardOpacity: 1.0,
      cardShadow: true,
      cardGap: 14,
    ),
    VynBoxThemeConfig(
      id: 'classic-bettbox',
      name: 'Classic Layout',
      nameZh: '经典布局',
      appearance: VynBoxThemeAppearance.system,
      primaryColorValue: 0xFF6750A4,
      accentColorValue: 0xFF625B71,
      cardRadius: 24,
      cardOpacity: 1.0,
      cardShadow: true,
      cardGap: 14,
    ),
  ];

  static VynBoxThemeConfig byId(String id) {
    for (final preset in official) {
      if (preset.id == id) return preset;
    }
    return official.first;
  }

  /// Validates and parses an untrusted JSON string into a [VynBoxThemeConfig].
  ///
  /// Rejects oversized payloads, non-object JSON, unsupported schemas,
  /// suspicious secret/code keys, and clamps numeric ranges safely.
  static VynBoxThemeImportResult importJson(String rawJson) {
    final bytes = utf8.encode(rawJson);
    if (bytes.isEmpty) {
      return const VynBoxThemeImportResult(
        errors: ['Theme JSON payload is empty.'],
      );
    }
    if (bytes.length > vynboxThemeMaxBytes) {
      return const VynBoxThemeImportResult(
        errors: ['Theme JSON exceeds 64 KiB safety limit.'],
      );
    }

    Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return const VynBoxThemeImportResult(
        errors: ['Invalid JSON syntax in theme payload.'],
      );
    }
    if (decoded is! Map) {
      return const VynBoxThemeImportResult(
        errors: ['Theme root must be a JSON object.'],
      );
    }

    final map = decoded.cast<String, Object?>();
    for (final key in map.keys) {
      final lower = key.toLowerCase();
      if (_forbiddenSecretKeys.any(lower.contains)) {
        return VynBoxThemeImportResult(
          errors: ['Rejected forbidden field "$key" in theme configuration.'],
        );
      }
    }

    final schema = map['schema']?.toString().trim() ?? '';
    if (schema != vynboxThemeSchemaVersion) {
      return VynBoxThemeImportResult(
        errors: [
          'Unsupported theme schema "$schema" (expected "$vynboxThemeSchemaVersion").',
        ],
      );
    }

    final warnings = <String>[];
    final knownKeys = const {
      'schema',
      'id',
      'name',
      'nameZh',
      'appearance',
      'primaryColor',
      'accentColor',
      'cardRadius',
      'cardOpacity',
      'cardShadow',
      'cardGap',
      'density',
      'animationsEnabled',
      'animationScale',
      'glassEffect',
    };
    for (final key in map.keys) {
      if (!knownKeys.contains(key)) {
        warnings.add('Ignored unrecognized theme field "$key".');
      }
    }

    final primary =
        VynBoxThemeConfig.parseHexRgb(map['primaryColor']?.toString()) ??
        official.first.primaryColorValue;
    if (map['primaryColor'] != null &&
        VynBoxThemeConfig.parseHexRgb(map['primaryColor']?.toString()) ==
            null) {
      warnings.add('Invalid primaryColor; reverted to safe default.');
    }
    final accent =
        VynBoxThemeConfig.parseHexRgb(map['accentColor']?.toString()) ??
        official.first.accentColorValue;
    if (map['accentColor'] != null &&
        VynBoxThemeConfig.parseHexRgb(map['accentColor']?.toString()) == null) {
      warnings.add('Invalid accentColor; reverted to safe default.');
    }

    double clampDouble(
      Object? raw,
      double fallback,
      double minVal,
      double maxVal,
      String field,
    ) {
      if (raw is! num) return fallback;
      final v = raw.toDouble();
      if (v.isNaN || v.isInfinite) {
        warnings.add('Invalid $field; reverted to default.');
        return fallback;
      }
      if (v < minVal || v > maxVal) {
        warnings.add('$field clamped to [$minVal, $maxVal].');
        return v.clamp(minVal, maxVal);
      }
      return v;
    }

    final rawId = (map['id']?.toString().trim() ?? 'custom-theme').replaceAll(
      RegExp(r'[^a-zA-Z0-9_-]'),
      '-',
    );
    final safeId = rawId.isEmpty ? 'custom-theme' : rawId;
    final safeName = (map['name']?.toString().trim() ?? 'Custom Theme')
        .replaceAll(RegExp(r'[<>]'), '');
    final safeNameZh = (map['nameZh']?.toString().trim() ?? safeName)
        .replaceAll(RegExp(r'[<>]'), '');

    return VynBoxThemeImportResult(
      config: VynBoxThemeConfig(
        id: safeId.length > 48 ? safeId.substring(0, 48) : safeId,
        name: safeName.isEmpty
            ? 'Custom Theme'
            : (safeName.length > 48 ? safeName.substring(0, 48) : safeName),
        nameZh: safeNameZh.isEmpty
            ? '自定义主题'
            : (safeNameZh.length > 48
                  ? safeNameZh.substring(0, 48)
                  : safeNameZh),
        appearance: VynBoxThemeAppearance.fromId(map['appearance']?.toString()),
        primaryColorValue: primary,
        accentColorValue: accent,
        cardRadius: clampDouble(map['cardRadius'], 24.0, 8.0, 32.0, 'cardRadius'),
        cardOpacity: clampDouble(
          map['cardOpacity'],
          1.0,
          0.55,
          1.0,
          'cardOpacity',
        ),
        cardShadow: map['cardShadow'] is bool
            ? map['cardShadow']! as bool
            : true,
        cardGap: clampDouble(map['cardGap'], 14.0, 8.0, 24.0, 'cardGap'),
        density: VynBoxDensityMode.fromId(map['density']?.toString()),
        animationsEnabled: map['animationsEnabled'] is bool
            ? map['animationsEnabled']! as bool
            : true,
        animationScale: clampDouble(
          map['animationScale'],
          1.0,
          0.5,
          2.0,
          'animationScale',
        ),
        glassEffect: map['glassEffect'] is bool
            ? map['glassEffect']! as bool
            : false,
      ),
      warnings: List.unmodifiable(warnings),
    );
  }
}
