import 'dart:math';

import 'package:flutter/material.dart';

import 'common.dart';

/// Geçmiş ayların harcaması (dolu) ve yanında gelecek ayın tahmini (çerçeveli); tutarlar bin TL'dir.
class ForecastChart extends StatelessWidget {
  const ForecastChart({super.key, required this.history, required this.targetMonth, required this.forecast});
  final List history;
  final String targetMonth;
  final int forecast;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme.labelMedium!;
    final highest = [forecast, for (final h in history) h['total'] as int].reduce(max);
    Widget bar(String month, int total, {bool predicted = false}) {
      final style = predicted ? text.copyWith(fontWeight: FontWeight.bold, color: colors.primary) : text;
      return Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
          Text((total / 100000).toStringAsFixed(1).replaceAll('.', ','), style: style),
          Container(
            height: highest == 0 ? 2 : max(2, 120 * total / highest),
            constraints: const BoxConstraints(maxWidth: 56),
            decoration: BoxDecoration(
              color: predicted ? colors.primaryContainer : colors.primary,
              border: predicted ? Border.all(color: colors.primary, width: 2) : null,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
            ),
          ),
          Text(months[int.parse(month.split('-')[1]) - 1].substring(0, 3), style: style),
        ]),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, spacing: 8, children: [
        for (final h in history) bar(h['month'] as String, h['total'] as int),
        bar(targetMonth, forecast, predicted: true),
      ]),
      Wrap(spacing: 16, children: [
        _Legend('Gerçekleşen', colors.primary, colors.primary),
        _Legend('Tahmin', colors.primaryContainer, colors.primary),
        Text('bin TL', style: text),
      ]),
    ]);
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.fill, this.border);
  final String label;
  final Color fill;
  final Color border;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
              color: fill, border: Border.all(color: border, width: 2), borderRadius: BorderRadius.circular(3)),
        ),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ]);
}

/// Kategori dağılımı; renkler altındaki listenin simgeleriyle aynıdır.
class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.parts, required this.child});
  final List<(Color, int)> parts;
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
        child: SizedBox.square(
          dimension: 190,
          child: CustomPaint(painter: _DonutPainter(parts), child: Center(child: child)),
        ),
      );
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.parts);
  final List<(Color, int)> parts;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 22.0;
    final total = parts.fold(0, (sum, p) => sum + p.$2);
    final visible = parts.where((p) => p.$2 > 0).toList();
    final gap = visible.length > 1 ? 0.04 : 0.0;
    var start = -pi / 2;
    for (final (color, amount) in visible) {
      final sweep = 2 * pi * amount / total;
      canvas.drawArc(
        (Offset.zero & size).deflate(width / 2),
        start + gap / 2,
        max(sweep - gap, 0.01),
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.parts != parts;
}
