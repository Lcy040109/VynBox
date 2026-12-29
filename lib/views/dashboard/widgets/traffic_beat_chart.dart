import 'dart:math' as math;

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/models/models.dart';
import 'package:material_ui/material_ui.dart';

/// Smooth dual-curve cubic Bezier live traffic waveform driven by real
/// [Traffic] samples (download + upload rates).
class VynBoxTrafficBeatChart extends StatelessWidget {
  final List<Traffic> history;
  final double height;
  final Color? downloadColor;
  final Color? uploadColor;

  const VynBoxTrafficBeatChart({
    super.key,
    required this.history,
    this.height = 84,
    this.downloadColor,
    this.uploadColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final downColor = downloadColor ?? scheme.primary;
    final upColor =
        uploadColor ?? scheme.onSurfaceVariant.withValues(alpha: 0.45);
    final gridColor = scheme.outlineVariant.withValues(alpha: 0.32);

    return SizedBox(
      width: double.infinity,
      height: height,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _TrafficBeatPainter(
            history: history,
            downloadColor: downColor,
            uploadColor: upColor,
            gridColor: gridColor,
          ),
        ),
      ),
    );
  }
}

class _TrafficBeatPainter extends CustomPainter {
  final List<Traffic> history;
  final Color downloadColor;
  final Color uploadColor;
  final Color gridColor;

  const _TrafficBeatPainter({
    required this.history,
    required this.downloadColor,
    required this.uploadColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 1 || h <= 1) return;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;
    for (var i = 1; i <= 2; i++) {
      final y = h * (i / 3.0);
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }

    // Pad to at least 2 points so idle state still draws a crisp calm baseline.
    final samples = history.length >= 2
        ? history
        : [Traffic(), ...history, Traffic()];
    final count = samples.length;

    var maxRate = 16 * 1024;
    for (final s in samples) {
      if (s.down.value > maxRate) maxRate = s.down.value;
      if (s.up.value > maxRate) maxRate = s.up.value;
    }
    final maxVal = maxRate.toDouble();
    final stepX = w / math.max(1, count - 1);
    final usableH = h * 0.84;
    final bottomPad = h * 0.08;

    void drawSeries({
      required bool isDown,
      required Color color,
      required double strokeWidth,
      required double fillTopAlpha,
    }) {
      final stroke = Path();
      final fill = Path();

      double valueAt(int idx) =>
          (isDown ? samples[idx].down.value : samples[idx].up.value).toDouble();

      var prevX = 0.0;
      var prevY = h - (valueAt(0) / maxVal).clamp(0.0, 1.0) * usableH - bottomPad;
      stroke.moveTo(prevX, prevY);
      fill
        ..moveTo(prevX, h)
        ..lineTo(prevX, prevY);

      for (var i = 1; i < count; i++) {
        final x = i * stepX;
        final y = h - (valueAt(i) / maxVal).clamp(0.0, 1.0) * usableH - bottomPad;
        final midX = (prevX + x) * 0.5;
        stroke.cubicTo(midX, prevY, midX, y, x, y);
        fill.cubicTo(midX, prevY, midX, y, x, y);
        prevX = x;
        prevY = y;
      }
      fill
        ..lineTo(prevX, h)
        ..close();

      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: fillTopAlpha),
              color.withValues(alpha: 0.01),
            ],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        stroke,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    drawSeries(
      isDown: true,
      color: downloadColor,
      strokeWidth: 2.3,
      fillTopAlpha: 0.26,
    );
    drawSeries(
      isDown: false,
      color: uploadColor,
      strokeWidth: 1.7,
      fillTopAlpha: 0.16,
    );
  }

  @override
  bool shouldRepaint(covariant _TrafficBeatPainter oldDelegate) => true;
}

/// Real-time color-coded latency pill driven by actual proxy delay results.
class VynBoxLatencyBadge extends StatelessWidget {
  final int? delayMs;
  final bool testing;
  final VoidCallback? onTap;

  const VynBoxLatencyBadge({
    super.key,
    required this.delayMs,
    this.testing = false,
    this.onTap,
  });

  Color _colorFor(int? ms, ColorScheme scheme, bool isDark) {
    if (ms == null) return scheme.onSurfaceVariant;
    if (ms <= 0) return scheme.error;
    if (ms < 160) return isDark ? const Color(0xFF34D399) : const Color(0xFF15803D);
    if (ms < 360) return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    return isDark ? const Color(0xFFFB923C) : const Color(0xFFC2410C);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final color = _colorFor(delayMs, scheme, isDark);
    final text = switch (delayMs) {
      null => '--',
      <= 0 => 'Timeout',
      final ms => '${ms}ms',
    };

    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: testing
          ? SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.8, color: color),
            )
          : Text(
              text,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
    );

    if (onTap == null) return child;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: child,
    );
  }
}

/// Dynamic 5-core capability strip showing ONLY real capabilities supported by
/// the currently active proxy core ([CoreCapability]).
class VynBoxCoreCapabilityStrip extends StatelessWidget {
  final CoreKind activeCore;
  final CoreConfigMode configMode;
  final bool compact;
  final VoidCallback? onTap;

  const VynBoxCoreCapabilityStrip({
    super.key,
    required this.activeCore,
    required this.configMode,
    this.compact = false,
    this.onTap,
  });

  static List<String> capabilityTags(
    CoreCapability cap,
    CoreConfigMode configMode, {
    required bool isZh,
  }) {
    final tags = <String>[];
    if (cap.supportsSmartGroup) {
      tags.add(isZh ? 'Smart 策略' : 'Smart Group');
    }
    if (cap.supportsTun) {
      tags.add('TUN');
    }
    if (cap.supportsDialerProxy) {
      tags.add(isZh ? '链式前置' : 'Chain Proxy');
    }
    if (cap.supportsNativeIpc) {
      tags.add('Clash API');
    } else if (cap.kind == CoreKind.concord) {
      tags.add('JSON-RPC / REST');
    } else if (cap.kind == CoreKind.singBox || cap.kind == CoreKind.xray) {
      tags.add(
        configMode == CoreConfigMode.native
            ? (isZh ? '原生 JSON' : 'Native JSON')
            : (isZh ? '统一配置转换' : 'Unified YAML'),
      );
    }
    return tags;
  }

  @override
  Widget build(BuildContext context) {
    final cap = CoreRegistry.adapterFor(activeCore).capability;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final tags = capabilityTags(cap, configMode, isZh: isZh);

    final content = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 3 : 4,
          ),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: isDark ? 0.20 : 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.memory_rounded, size: 13, color: scheme.primary),
              const SizedBox(width: 5),
              Text(
                activeCore.displayName,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        for (final tag in tags)
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 7 : 8,
              vertical: compact ? 3 : 4,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(
                alpha: isDark ? 0.65 : 0.75,
              ),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              tag,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );

    if (onTap == null) return content;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: content,
      ),
    );
  }
}
