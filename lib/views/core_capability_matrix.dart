import 'dart:async';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';

/// Bettbox-native Multi-Core Capability Matrix view for VynBox.
///
/// Strictly reuses Bettbox's native ScrollEdgeRise, SectionContainer, ListItem,
/// AppIcon, ChoiceChip, and colorScheme tokens.
class CoreCapabilityMatrixView extends StatefulWidget {
  const CoreCapabilityMatrixView({super.key});

  @override
  State<CoreCapabilityMatrixView> createState() =>
      _CoreCapabilityMatrixViewState();
}

class _CoreCapabilityMatrixViewState extends State<CoreCapabilityMatrixView> {
  CoreMatrixCategory? _selectedCategory;

  String _categoryLabel(CoreMatrixCategory? category) {
    return switch (category) {
      null => appLocalizations.coreMatrixCategoryAll,
      CoreMatrixCategory.protocols =>
        appLocalizations.coreMatrixCategoryProtocols,
      CoreMatrixCategory.transport =>
        appLocalizations.coreMatrixCategoryTransport,
      CoreMatrixCategory.routing => appLocalizations.coreMatrixCategoryRouting,
      CoreMatrixCategory.platform =>
        appLocalizations.coreMatrixCategoryPlatform,
    };
  }

  String _levelLabel(CoreMatrixSupportLevel level) {
    return switch (level) {
      CoreMatrixSupportLevel.supported =>
        appLocalizations.coreMatrixStatusSupported,
      CoreMatrixSupportLevel.variantSupported =>
        appLocalizations.coreMatrixStatusVariant,
      CoreMatrixSupportLevel.nativeOnly =>
        appLocalizations.coreMatrixStatusNativeOnly,
      CoreMatrixSupportLevel.limited =>
        appLocalizations.coreMatrixStatusLimited,
      CoreMatrixSupportLevel.unsupported =>
        appLocalizations.coreMatrixStatusUnsupported,
      CoreMatrixSupportLevel.experimental =>
        appLocalizations.coreMatrixStatusExperimental,
    };
  }

  String _shortCoreName(CoreKind kind) {
    return switch (kind) {
      CoreKind.mihomo => 'Mihomo',
      CoreKind.mihomoSmart => 'Smart',
      CoreKind.singBox => 'sing-box',
      CoreKind.xray => 'Xray',
      CoreKind.concord => 'Concord',
    };
  }

  (Color, Color) _levelColors(
    ColorScheme scheme,
    CoreMatrixSupportLevel level,
  ) {
    return switch (level) {
      CoreMatrixSupportLevel.supported => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      CoreMatrixSupportLevel.variantSupported => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      CoreMatrixSupportLevel.nativeOnly || CoreMatrixSupportLevel.limited => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      CoreMatrixSupportLevel.unsupported => (
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
      CoreMatrixSupportLevel.experimental => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
  }

  void _showRowDetail(BuildContext context, CoreMatrixRow row) {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    final lines = <String>[
      for (final kind in CoreKind.values)
        '${kind.displayName} [${_levelLabel(row.cellFor(kind).level)}]\n'
            '  ${row.cellFor(kind).localizedNote(isChinese: isChinese)}',
    ];
    unawaited(
      globalState.showMessage(
        title: row.localizedName(isChinese: isChinese),
        message: TextSpan(text: lines.join('\n\n')),
        cancelable: false,
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context) {
    const categories = <CoreMatrixCategory?>[
      null,
      CoreMatrixCategory.protocols,
      CoreMatrixCategory.transport,
      CoreMatrixCategory.routing,
      CoreMatrixCategory.platform,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final cat in categories)
            ChoiceChip(
              label: Text(_categoryLabel(cat)),
              selected: _selectedCategory == cat,
              onSelected: (_) {
                if (_selectedCategory != cat) {
                  setState(() => _selectedCategory = cat);
                }
              },
            ),
        ],
      ),
    );
  }

  Widget _buildRowItem(BuildContext context, CoreMatrixRow row) {
    final isChinese = Localizations.localeOf(context).languageCode == 'zh';
    final scheme = context.colorScheme;
    final labelStyle = context.textTheme.labelSmall;

    return ListItem(
      title: Text(row.localizedName(isChinese: isChinese)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final kind in CoreKind.values)
              _buildCoreBadge(
                scheme: scheme,
                labelStyle: labelStyle,
                coreName: _shortCoreName(kind),
                level: row.cellFor(kind).level,
              ),
          ],
        ),
      ),
      trailing: const AppIcon(Icons.chevron_right, size: 18),
      onTap: () => _showRowDetail(context, row),
    );
  }

  Widget _buildCoreBadge({
    required ColorScheme scheme,
    required TextStyle? labelStyle,
    required String coreName,
    required CoreMatrixSupportLevel level,
  }) {
    final (bg, fg) = _levelColors(scheme, level);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$coreName: ${_levelLabel(level)}',
        style: labelStyle?.copyWith(color: fg, fontWeight: FontWeight.w500),
      ),
    );
  }

  List<Widget> _buildCategorySections(BuildContext context) {
    final visibleCategories = _selectedCategory == null
        ? CoreMatrixCategory.values
        : [_selectedCategory!];

    return [
      for (final category in visibleCategories)
        SectionContainer(
          title: _categoryLabel(category),
          items: [
            for (final row in CoreCapabilityMatrix.rowsForCategory(category))
              _buildRowItem(context, row),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ScrollEdgeRise(
      builder: (context, rise) => ListView(
        padding: EdgeInsets.only(
          bottom: 20.0 + MediaQuery.paddingOf(context).bottom,
          top: 8 + rise,
        ),
        children: [
          _buildFilterBar(context),
          SectionContainer(
            items: [
              ListItem(
                leading: const AppIcon(Icons.info_outline),
                title: Text(appLocalizations.coreMatrixTapRowHint),
              ),
            ],
          ),
          ..._buildCategorySections(context),
          SectionContainer(
            items: [
              ListItem(
                leading: const AppIcon(Icons.verified_user_outlined),
                title: Text(appLocalizations.coreMatrixHonestBoundary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
