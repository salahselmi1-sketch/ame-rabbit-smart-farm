import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Row(children: [
          Expanded(
              child: Text(text,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
          if (trailing != null) trailing!,
        ]),
      );
}

class KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color? color;
  final VoidCallback? onTap;
  const KpiTile({super.key, required this.label, required this.value, required this.icon, this.color, this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Icon(icon, color: c, size: 28),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: c)),
                Text(label, style: Theme.of(context).textTheme.bodySmall, maxLines: 2),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final String text;
  final IconData icon;
  const EmptyState(this.text, {super.key, this.icon = Icons.inbox_outlined});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 48, color: Colors.grey),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)),
          ]),
        ),
      );
}

class InfoBanner extends StatelessWidget {
  final String text;
  final Color color;
  final IconData icon;
  const InfoBanner(this.text, {super.key, this.color = AppColors.warning, this.icon = Icons.info_outline});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withOpacity(0.10),
          border: Border.all(color: color.withOpacity(0.5)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]),
      );
}

class SeverityChip extends StatelessWidget {
  final String severity;
  const SeverityChip(this.severity, {super.key});
  @override
  Widget build(BuildContext context) => Chip(
        visualDensity: VisualDensity.compact,
        backgroundColor: AppColors.severity(severity).withOpacity(0.15),
        side: BorderSide(color: AppColors.severity(severity)),
        label: Text(Labels.of(Labels.severity, severity, context.isAr),
            style: TextStyle(color: AppColors.severity(severity), fontSize: 12)),
      );
}

Future<bool> confirm(BuildContext context, String message) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('تأكيد', 'Confirm'))),
      ],
    ),
  );
  return r == true;
}

Future<String?> promptText(BuildContext context, String title, {String hint = '', bool required = true}) async {
  final ctl = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctl, decoration: InputDecoration(hintText: hint), maxLines: 3, autofocus: true),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(context.tr('إلغاء', 'Cancel'))),
        FilledButton(
            onPressed: () {
              if (required && ctl.text.trim().isEmpty) return;
              Navigator.pop(c, ctl.text.trim());
            },
            child: Text(context.tr('حفظ', 'Save'))),
      ],
    ),
  );
  return r;
}

void toast(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg),
    backgroundColor: error ? AppColors.danger : null,
  ));
}

String fmt(num? v, {int digits = 1, String empty = '-'}) {
  if (v == null || (v is double && (v.isNaN || v.isInfinite))) return empty;
  if (v is int) return '$v';
  return v.toStringAsFixed(digits);
}

String fmtDate(DateTime? d) => d == null
    ? '-'
    : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Minimal dependency-free line / bar chart.
class SimpleChart extends StatelessWidget {
  final List<double> values;
  final List<String> labels;
  final bool bars;
  final double height;
  final Color? color;
  final double? refLine;
  const SimpleChart({super.key, required this.values, this.labels = const [], this.bars = false, this.height = 160, this.color, this.refLine});
  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return SizedBox(height: height, child: EmptyState(context.tr('لا توجد بيانات', 'No data')));
    return SizedBox(
      height: height,
      child: CustomPaint(
        painter: _ChartPainter(values, labels, bars, color ?? Theme.of(context).colorScheme.primary,
            Theme.of(context).textTheme.bodySmall?.color ?? Colors.grey, refLine),
        size: Size.infinite,
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  final List<double> v;
  final List<String> labels;
  final bool bars;
  final Color color;
  final Color textColor;
  final double? refLine;
  _ChartPainter(this.v, this.labels, this.bars, this.color, this.textColor, this.refLine);

  @override
  void paint(Canvas canvas, Size size) {
    const left = 40.0, bottom = 22.0, top = 8.0;
    final w = size.width - left - 8;
    final h = size.height - bottom - top;
    var mn = v.reduce(math.min), mx = v.reduce(math.max);
    if (refLine != null) {
      mn = math.min(mn, refLine!);
      mx = math.max(mx, refLine!);
    }
    if (bars) mn = math.min(0.0, mn);
    if (mx == mn) {
      mx += 1;
      mn -= bars ? 0 : 1;
    }
    double y(double val) => top + h - (val - mn) / (mx - mn) * h;
    final axis = Paint()
      ..color = textColor.withOpacity(0.3)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(left, top), Offset(left, top + h), axis);
    canvas.drawLine(Offset(left, top + h), Offset(left + w, top + h), axis);
    void label(String s, Offset o) {
      final tp = TextPainter(
          text: TextSpan(text: s, style: TextStyle(fontSize: 9, color: textColor)),
          textDirection: TextDirection.ltr)
        ..layout(maxWidth: 60);
      tp.paint(canvas, o);
    }

    label(mx.toStringAsFixed(1), const Offset(0, top - 4));
    label(mn.toStringAsFixed(1), Offset(0, top + h - 10));
    final p = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final n = v.length;
    final step = n > 1 ? w / (n - 1) : w;
    if (bars) {
      final bw = math.max(2.0, w / n * 0.7);
      for (var i = 0; i < n; i++) {
        final x = left + (i + 0.5) * w / n;
        canvas.drawRect(Rect.fromLTRB(x - bw / 2, y(v[i]), x + bw / 2, y(math.max(0.0, mn))), Paint()..color = color);
      }
    } else {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final pt = Offset(left + i * step, y(v[i]));
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
        canvas.drawCircle(pt, 2.5, Paint()..color = color);
      }
      canvas.drawPath(path, p);
    }
    if (refLine != null) {
      canvas.drawLine(Offset(left, y(refLine!)), Offset(left + w, y(refLine!)),
          Paint()
            ..color = AppColors.danger
            ..strokeWidth = 1);
    }
    if (labels.isNotEmpty) {
      final every = math.max(1, (labels.length / 6).ceil());
      for (var i = 0; i < labels.length && i < n; i += every) {
        final x = bars ? left + (i + 0.5) * w / n : left + i * step;
        label(labels[i], Offset(x - 14, top + h + 4));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChartPainter old) => old.v != v || old.bars != bars;
}
