import 'dart:math' as math;
import 'package:flutter/material.dart';

class AppDonutSegment {
  final double value;
  final Color color;
  final String? label;

  const AppDonutSegment({
    required this.value,
    required this.color,
    this.label,
  });
}

class AppDonutChart extends StatelessWidget {
  final List<AppDonutSegment> segments;
  final double size;
  final double strokeWidth;
  final Color? trackColor;
  final Widget? center;

  const AppDonutChart({
    super.key,
    required this.segments,
    this.size = 110,
    this.strokeWidth = 14,
    this.trackColor,
    this.center,
  });

  @override
  Widget build(BuildContext context) {
    final fallbackTrack = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(size),
            painter: _AppDonutPainter(
              segments: segments,
              strokeWidth: strokeWidth,
              trackColor: trackColor ?? fallbackTrack,
            ),
          ),
          if (center != null) center!,
        ],
      ),
    );
  }
}

class _AppDonutPainter extends CustomPainter {
  final List<AppDonutSegment> segments;
  final double strokeWidth;
  final Color trackColor;

  _AppDonutPainter({
    required this.segments,
    required this.strokeWidth,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);

    final total = segments.fold<double>(0.0, (s, seg) => s + math.max(0.0, seg.value));
    if (total <= 0) return;

    var startAngle = -math.pi / 2;
    for (final seg in segments) {
      final v = math.max(0.0, seg.value);
      if (v <= 0) continue;
      final sweep = (v / total) * math.pi * 2;
      final paint = Paint()
        ..color = seg.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _AppDonutPainter oldDelegate) =>
      oldDelegate.segments != segments ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.trackColor != trackColor;
}
