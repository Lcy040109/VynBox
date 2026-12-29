import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/providers/config.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Opens the 2×2 visual home-style picker sheet so users can switch between
/// Landmark Panorama, Classic Cards, Spotlight, and Minimal List in one tap.
Future<void> showDashboardStylePickerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetCtx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                Localizations.localeOf(sheetCtx).languageCode == 'zh'
                    ? '主页风格'
                    : 'Home Style',
                style: Theme.of(sheetCtx).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                Localizations.localeOf(sheetCtx).languageCode == 'zh'
                    ? '四种主页风格共用统一视觉体系与五大内核状态，随时一键切换'
                    : 'Four unified dashboard layouts backed by all five proxy cores',
                style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                  color: Theme.of(sheetCtx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              DashboardStylePreviewGrid(
                onSelected: () => Navigator.of(sheetCtx).pop(),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Reusable 2×2 grid of miniature vector wireframe previews for [DashboardStyle].
/// Used both in [showDashboardStylePickerSheet] and inside Appearance Settings.
class DashboardStylePreviewGrid extends ConsumerWidget {
  final VoidCallback? onSelected;

  const DashboardStylePreviewGrid({super.key, this.onSelected});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(
      appSettingProvider.select((s) => s.dashboardStyle),
    );
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    void selectStyle(DashboardStyle style) {
      ref
          .read(appSettingProvider.notifier)
          .updateState((s) => s.copyWith(dashboardStyle: style));
      onSelected?.call();
    }

    final rows = const [
      [DashboardStyle.landmark, DashboardStyle.classic],
      [DashboardStyle.spotlight, DashboardStyle.minimal],
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 12),
          Row(
            children: [
              for (var c = 0; c < rows[r].length; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                Expanded(
                  child: _StylePreviewCard(
                    style: rows[r][c],
                    label: rows[r][c].label(isZh: isZh),
                    selected: rows[r][c] == current,
                    onTap: () => selectStyle(rows[r][c]),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _StylePreviewCard extends StatelessWidget {
  final DashboardStyle style;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _StylePreviewCard({
    required this.style,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final borderColor = selected
        ? scheme.primary
        : scheme.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.7);
    final bgColor = selected
        ? scheme.primary.withValues(alpha: isDark ? 0.14 : 0.08)
        : scheme.surfaceContainerLow;

    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: borderColor,
            width: selected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 76,
              width: double.infinity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: CustomPaint(
                  painter: _StyleThumbnailPainter(
                    style: style,
                    accent: scheme.primary,
                    surface: isDark
                        ? const Color(0xFF161618)
                        : const Color(0xFFF6F7FB),
                    card: isDark ? const Color(0xFF242428) : Colors.white,
                    muted: scheme.onSurfaceVariant.withValues(alpha: 0.25),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected) ...[
                  Icon(
                    Icons.check_circle_rounded,
                    size: 14,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _StyleThumbnailPainter extends CustomPainter {
  final DashboardStyle style;
  final Color accent;
  final Color surface;
  final Color card;
  final Color muted;

  const _StyleThumbnailPainter({
    required this.style,
    required this.accent,
    required this.surface,
    required this.card,
    required this.muted,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = surface);

    switch (style) {
      case DashboardStyle.landmark:
        // Sky tint + skyline silhouette + rounded bottom sheet
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w, h * 0.56),
          Paint()..color = accent.withValues(alpha: 0.14),
        );
        final sky = Path()
          ..moveTo(0, h * 0.56)
          ..lineTo(0, h * 0.42)
          ..lineTo(w * 0.18, h * 0.42)
          ..lineTo(w * 0.24, h * 0.26)
          ..lineTo(w * 0.30, h * 0.42)
          ..lineTo(w * 0.52, h * 0.42)
          ..lineTo(w * 0.62, h * 0.18)
          ..lineTo(w * 0.72, h * 0.42)
          ..lineTo(w, h * 0.38)
          ..lineTo(w, h * 0.56)
          ..close();
        canvas.drawPath(sky, Paint()..color = accent.withValues(alpha: 0.52));
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(0, h * 0.50, w, h * 0.50),
            topLeft: const Radius.circular(10),
            topRight: const Radius.circular(10),
          ),
          Paint()..color = card,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.68, h * 0.10, w * 0.24, h * 0.15),
            const Radius.circular(6),
          ),
          Paint()..color = accent,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.10, h * 0.62, w * 0.80, h * 0.11),
            const Radius.circular(4),
          ),
          Paint()..color = muted,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.10, h * 0.79, w * 0.52, h * 0.10),
            const Radius.circular(4),
          ),
          Paint()..color = accent.withValues(alpha: 0.32),
        );

      case DashboardStyle.classic:
        // Modular 2×2 bento cards
        final pad = 6.0;
        final cw = (w - pad * 3) / 2;
        final ch = (h - pad * 3) / 2;
        for (var r = 0; r < 2; r++) {
          for (var c = 0; c < 2; c++) {
            final rect = Rect.fromLTWH(
              pad + c * (cw + pad),
              pad + r * (ch + pad),
              cw,
              ch,
            );
            canvas.drawRRect(
              RRect.fromRectAndRadius(rect, const Radius.circular(7)),
              Paint()..color = (r == 0 && c == 0)
                  ? accent.withValues(alpha: 0.18)
                  : card,
            );
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(rect.left + 6, rect.top + 6, cw * 0.55, 5),
                const Radius.circular(2.5),
              ),
              Paint()..color = (r == 0 && c == 0) ? accent : muted,
            );
          }
        }

      case DashboardStyle.spotlight:
        // Centered ambient spotlight + glowing prism hero + bottom deck
        final center = Offset(w * 0.5, h * 0.34);
        canvas.drawCircle(
          center,
          h * 0.34,
          Paint()..color = accent.withValues(alpha: 0.16),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: 22, height: 22),
            const Radius.circular(7),
          ),
          Paint()..color = accent,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(0, h * 0.64, w, h * 0.36),
            topLeft: const Radius.circular(11),
            topRight: const Radius.circular(11),
          ),
          Paint()..color = card,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.12, h * 0.76, w * 0.76, h * 0.12),
            const Radius.circular(5),
          ),
          Paint()..color = muted,
        );

      case DashboardStyle.minimal:
        // Swiss typographic header + full-bleed wave + hairline rows
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(8, 8, w * 0.42, 8),
            const Radius.circular(3),
          ),
          Paint()..color = muted,
        );
        canvas.drawCircle(
          Offset(w - 16, 15),
          8,
          Paint()..color = accent,
        );
        final wave = Path()
          ..moveTo(0, h * 0.48)
          ..cubicTo(w * 0.25, h * 0.30, w * 0.55, h * 0.56, w, h * 0.36);
        canvas.drawPath(
          wave,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
        final linePaint = Paint()
          ..color = muted
          ..strokeWidth = 1.0;
        for (final frac in [0.64, 0.78, 0.90]) {
          canvas.drawLine(
            Offset(8, h * frac),
            Offset(w - 8, h * frac),
            linePaint,
          );
        }
    }
  }

  @override
  bool shouldRepaint(covariant _StyleThumbnailPainter oldDelegate) {
    return oldDelegate.style != style ||
        oldDelegate.accent != accent ||
        oldDelegate.surface != surface ||
        oldDelegate.card != card;
  }
}
