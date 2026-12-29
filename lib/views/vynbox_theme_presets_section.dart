import 'dart:async';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/common/vynbox_theme_preset.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Maps a cross-platform [VynBoxThemeConfig] onto VynBox's persisted [ThemeProps]
/// while preserving all existing user wallpaper, icon, font, and layout settings.
ThemeProps applyVynBoxThemeConfig(
  ThemeProps current,
  VynBoxThemeConfig config,
) {
  final mode = switch (config.appearance) {
    VynBoxThemeAppearance.system => ThemeMode.system,
    VynBoxThemeAppearance.light => ThemeMode.light,
    VynBoxThemeAppearance.dark ||
    VynBoxThemeAppearance.pureBlack => ThemeMode.dark,
  };
  final pureBlack = config.appearance == VynBoxThemeAppearance.pureBlack;
  final variant = switch (config.id) {
    'vynbox-minimal' => DynamicSchemeVariant.monochrome,
    'vynbox-glass' || 'vynbox-tech' => DynamicSchemeVariant.vibrant,
    'vynbox-pure-black' => DynamicSchemeVariant.tonalSpot,
    _ => DynamicSchemeVariant.content,
  };
  final colors = List<int>.from(current.primaryColors);
  if (!colors.contains(config.primaryColorValue)) {
    colors.add(config.primaryColorValue);
  }
  return current.copyWith(
    themeMode: mode,
    pureBlackDark: pureBlack,
    primaryColor: config.primaryColorValue,
    primaryColors: colors,
    schemeVariant: variant,
  );
}

/// Exports the active [ThemeProps] into the shared `vynbox.theme.v1` JSON schema
/// so Android, Windows, and OpenWrt Web UI can exchange theme presets safely.
VynBoxThemeConfig exportVynBoxThemeConfig(ThemeProps props) {
  final appearance = switch (props.themeMode) {
    ThemeMode.system => VynBoxThemeAppearance.system,
    ThemeMode.light => VynBoxThemeAppearance.light,
    ThemeMode.dark =>
      props.pureBlackDark
          ? VynBoxThemeAppearance.pureBlack
          : VynBoxThemeAppearance.dark,
  };
  final primary =
      props.primaryColor ?? VynBoxThemePresets.official.first.primaryColorValue;
  return VynBoxThemeConfig(
    id: 'custom-flutter',
    name: 'VynBox Exported Theme',
    nameZh: 'VynBox 导出主题',
    appearance: appearance,
    primaryColorValue: primary,
    accentColorValue: primary,
  );
}

/// 8 curated personalized accent swatches tuned for light, dark, and OLED modes.
class VynBoxAccentSwatch {
  final String nameZh;
  final String nameEn;
  final int colorValue;

  const VynBoxAccentSwatch({
    required this.nameZh,
    required this.nameEn,
    required this.colorValue,
  });

  static const List<VynBoxAccentSwatch> curated = [
    VynBoxAccentSwatch(nameZh: '海蓝', nameEn: 'Blue', colorValue: 0xFF007AFF),
    VynBoxAccentSwatch(nameZh: '灵枢青', nameEn: 'Teal', colorValue: 0xFF00897B),
    VynBoxAccentSwatch(nameZh: '紫罗兰', nameEn: 'Purple', colorValue: 0xFF9333EA),
    VynBoxAccentSwatch(nameZh: '玫红', nameEn: 'Pink', colorValue: 0xFFFF2D55),
    VynBoxAccentSwatch(nameZh: '珊瑚红', nameEn: 'Red', colorValue: 0xFFFF383C),
    VynBoxAccentSwatch(nameZh: '暖橙', nameEn: 'Orange', colorValue: 0xFFEB7C16),
    VynBoxAccentSwatch(nameZh: '翠绿', nameEn: 'Green', colorValue: 0xFF28B84E),
    VynBoxAccentSwatch(nameZh: '石墨', nameEn: 'Graphite', colorValue: 0xFF636366),
  ];
}

/// Bettbox-native section inside [ThemeView] adding VynBox's 7 official presets
/// and cross-platform `vynbox.theme.v1` JSON import/export.
class VynBoxThemePresetsSection extends ConsumerWidget {
  const VynBoxThemePresetsSection({super.key});

  void _applyPreset(
    BuildContext context,
    WidgetRef ref,
    VynBoxThemeConfig preset,
  ) {
    ref
        .read(themeSettingProvider.notifier)
        .updateState((s) => applyVynBoxThemeConfig(s, preset));
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final label = isZh ? preset.nameZh : preset.name;
    globalState.showNotifier('${appLocalizations.vynboxThemeApplied}: $label');
  }

  Future<void> _handleExport(WidgetRef ref) async {
    final props = ref.read(themeSettingProvider);
    final raw = exportVynBoxThemeConfig(props).toPrettyJson();
    await Clipboard.setData(ClipboardData(text: raw));
    globalState.showNotifier(appLocalizations.vynboxThemeExported);
  }

  Future<void> _handleImport(BuildContext context, WidgetRef ref) async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return;
    final initial = (clip?.text ?? '').trim().startsWith('{')
        ? clip!.text!.trim()
        : '';
    final raw = await globalState.showCommonDialog<String>(
      child: InputDialog(
        title: appLocalizations.vynboxThemeImport,
        value: initial,
        hintText: '{"schema":"vynbox.theme.v1", ...}',
      ),
    );
    if (raw == null || raw.trim().isEmpty || !context.mounted) return;

    final result = VynBoxThemePresets.importJson(raw);
    if (!result.success) {
      await globalState.showMessage(
        title: appLocalizations.vynboxThemeImport,
        message: TextSpan(text: result.errors.join('\n')),
        cancelable: false,
      );
      return;
    }

    ref
        .read(themeSettingProvider.notifier)
        .updateState((s) => applyVynBoxThemeConfig(s, result.config!));

    if (result.warnings.isNotEmpty) {
      await globalState.showMessage(
        title: appLocalizations.vynboxThemeApplied,
        message: TextSpan(text: result.warnings.join('\n')),
        cancelable: false,
      );
      return;
    }
    globalState.showNotifier(appLocalizations.vynboxThemeApplied);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final props = ref.watch(themeSettingProvider);
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    return SectionContainer(
      title: appLocalizations.vynboxThemePresets,
      items: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in VynBoxThemePresets.official)
                ChoiceChip(
                  avatar: CircleAvatar(
                    radius: 8,
                    backgroundColor: Color(preset.primaryColorValue),
                  ),
                  label: Text(isZh ? preset.nameZh : preset.name),
                  selected: props.primaryColor == preset.primaryColorValue,
                  onSelected: (_) => _applyPreset(context, ref, preset),
                ),
            ],
          ),
        ),
        ListItem(
          leading: const AppIcon(Icons.ios_share_outlined),
          title: Text(appLocalizations.vynboxThemeExport),
          subtitle: Text(appLocalizations.vynboxThemeExportDesc),
          onTap: () => unawaited(_handleExport(ref)),
        ),
        ListItem(
          leading: const AppIcon(Icons.file_download_outlined),
          title: Text(appLocalizations.vynboxThemeImport),
          subtitle: Text(appLocalizations.vynboxThemeImportDesc),
          onTap: () => unawaited(_handleImport(context, ref)),
        ),
      ],
    );
  }
}
