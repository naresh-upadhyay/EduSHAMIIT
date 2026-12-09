import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/broadcast_models.dart';

class LiveAnalyticsChart extends StatelessWidget {
  final List<AnalyticsPoint> points;
  final int currentPeak;

  const LiveAnalyticsChart({
    super.key,
    required this.points,
    required this.currentPeak,
  });

  double _computeMaxY() {
    int maxVal = currentPeak;
    for (final p in points) {
      if (p.viewerCount > maxVal) maxVal = p.viewerCount;
    }
    if (maxVal <= 10) return 50.0;
    if (maxVal <= 50) return 100.0;
    final step = maxVal <= 250 ? 50 : (maxVal <= 1000 ? 100 : 250);
    return ((maxVal / step).ceil() * step).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxY = _computeMaxY();
    final step = maxY / 5.0;
    final labelColor = theme.colorScheme.onSurfaceVariant;
    final gridColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.6);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Live Viewers (Session Telemetry)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: labelColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Peak: $currentPeak',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (points.isEmpty)
          Container(
            height: 110,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: gridColor),
            ),
            child: Text(
              'Viewer curve will populate automatically once live.',
              style: TextStyle(fontSize: 12, color: labelColor),
            ),
          )
        else ...[
          SizedBox(
            height: 112,
            child: Row(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: List.generate(6, (idx) {
                    final val = ((5 - idx) * step).round();
                    return Text(
                      '$val',
                      style: TextStyle(fontSize: 9, color: labelColor),
                    );
                  }),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _ChartPainter(
                      points: points,
                      maxY: maxY,
                      gridColor: gridColor,
                      lineColor: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: _sampleLabels(points).map((p) {
                return Text(
                  p.minuteMark,
                  style: TextStyle(fontSize: 9, color: labelColor),
                );
              }).toList(),
            ),
          ),
        ],
      ],
    );
  }

  List<AnalyticsPoint> _sampleLabels(List<AnalyticsPoint> list) {
    if (list.length <= 6) return list;
    final res = <AnalyticsPoint>[];
    final step = (list.length - 1) / 5.0;
    for (int i = 0; i < 6; i++) {
      final idx = math.min(list.length - 1, (i * step).round());
      res.add(list[idx]);
    }
    return res;
  }
}

class _ChartPainter extends CustomPainter {
  final List<AnalyticsPoint> points;
  final double maxY;
  final Color gridColor;
  final Color lineColor;

  _ChartPainter({
    required this.points,
    required this.maxY,
    required this.gridColor,
    required this.lineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    for (int i = 0; i <= 5; i++) {
      final y = size.height * (i / 5.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final safeMaxY = maxY <= 0 ? 50.0 : maxY;
    final List<Offset> offsets = [];

    for (int i = 0; i < points.length; i++) {
      final x = points.length == 1
          ? size.width / 2
          : size.width * (i / (points.length - 1));
      final normalizedY = (points[i].viewerCount / safeMaxY).clamp(0.0, 1.0);
      final y = size.height - (normalizedY * size.height);
      offsets.add(Offset(x, y));
    }

    if (offsets.isEmpty) return;

    final path = Path();
    path.moveTo(offsets[0].dx, offsets[0].dy);

    for (int i = 0; i < offsets.length - 1; i++) {
      final p0 = offsets[i];
      final p1 = offsets[i + 1];
      final cp1 = Offset(p0.dx + (p1.dx - p0.dx) / 2, p0.dy);
      final cp2 = Offset(p0.dx + (p1.dx - p0.dx) / 2, p1.dy);
      path.cubicTo(cp1.dx, cp1.dy, cp2.dx, cp2.dy, p1.dx, p1.dy);
    }

    if (offsets.length > 1) {
      final fillPath = Path.from(path)
        ..lineTo(offsets.last.dx, size.height)
        ..lineTo(offsets.first.dx, size.height)
        ..close();

      final fillPaint = Paint()
        ..shader = LinearGradient(
          colors: [
            lineColor.withValues(alpha: 0.30),
            lineColor.withValues(alpha: 0.03),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
        ..style = PaintingStyle.fill;

      canvas.drawPath(fillPath, fillPaint);
    }

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, linePaint);

    final lastOffset = offsets.last;
    canvas.drawCircle(lastOffset, 4, Paint()..color = lineColor);
    canvas.drawCircle(
      lastOffset,
      6,
      Paint()
        ..color = lineColor.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _ChartPainter oldDelegate) => true;
}
