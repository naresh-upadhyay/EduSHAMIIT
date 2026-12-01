import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../widgets/lms_palette.dart';

class LmsKpiItem {
  final IconData icon;
  final String value;
  final String label;
  final Color color;
  final String? sublabel;
  final VoidCallback? onTap;

  const LmsKpiItem({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
    this.sublabel,
    this.onTap,
  });
}

class LmsStudioKpiStrip extends StatelessWidget {
  final List<LmsKpiItem> items;
  const LmsStudioKpiStrip({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return LayoutBuilder(
      builder: (ctx, c) {
        final wide = c.maxWidth >= 900;
        if (wide) {
          return Row(
            children: items.asMap().entries.map((e) {
              final it = e.value;
              return Expanded(
                child: Padding(
                  padding:
                      EdgeInsets.only(right: e.key < items.length - 1 ? 10 : 0),
                  child: _KpiTile(item: it, p: p),
                ),
              );
            }).toList(),
          );
        }
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: items
              .map((it) => SizedBox(
                    width: (c.maxWidth < 520) ? (c.maxWidth - 10) / 2 : 185,
                    child: _KpiTile(item: it, p: p),
                  ))
              .toList(),
        );
      },
    );
  }
}

class _KpiTile extends StatelessWidget {
  final LmsKpiItem item;
  final LmsPalette p;
  const _KpiTile({required this.item, required this.p});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: item.onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.isDark ? 0.18 : 0.03),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: item.color.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(item.icon, color: item.color, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.value,
                    style: TextStyle(
                        color: p.text,
                        fontWeight: FontWeight.w900,
                        fontSize: 16.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    item.label,
                    style: TextStyle(
                        color: p.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (item.sublabel != null)
                    Text(
                      item.sublabel!,
                      style: TextStyle(
                          color: item.color,
                          fontSize: 10,
                          fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LmsStatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  const LmsStatusBadge(this.label, this.color, {super.key, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12.5, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
                color: color, fontWeight: FontWeight.w800, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class LmsServerPaginationBar extends StatelessWidget {
  final int page;
  final int totalPages;
  final int totalCount;
  final int visibleCount;
  final int pageSize;
  final String itemLabel;
  final ValueChanged<int> onPageChanged;

  const LmsServerPaginationBar({
    super.key,
    required this.page,
    required this.totalPages,
    required this.totalCount,
    required this.visibleCount,
    this.pageSize = 15,
    this.itemLabel = 'items',
    required this.onPageChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final start = totalCount == 0 ? 0 : ((page - 1) * pageSize + 1);
    final end = ((page - 1) * pageSize + visibleCount);
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Showing $start–$end of $totalCount $itemLabel',
            style: TextStyle(
                color: p.textMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PgBtn(
                  icon: Icons.first_page_rounded,
                  enabled: page > 1,
                  p: p,
                  onTap: () => onPageChanged(1)),
              _PgBtn(
                  icon: Icons.chevron_left_rounded,
                  enabled: page > 1,
                  p: p,
                  onTap: () => onPageChanged(page - 1)),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                    color: p.primary, borderRadius: BorderRadius.circular(8)),
                child: Text('$page / $totalPages',
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12)),
              ),
              _PgBtn(
                  icon: Icons.chevron_right_rounded,
                  enabled: page < totalPages,
                  p: p,
                  onTap: () => onPageChanged(page + 1)),
              _PgBtn(
                  icon: Icons.last_page_rounded,
                  enabled: page < totalPages,
                  p: p,
                  onTap: () => onPageChanged(totalPages)),
            ],
          ),
        ],
      ),
    );
  }
}

class _PgBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final LmsPalette p;
  final VoidCallback onTap;
  const _PgBtn(
      {required this.icon,
      required this.enabled,
      required this.p,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: p.border),
          ),
          child: Icon(icon,
              size: 17,
              color: enabled ? p.text : p.textMuted.withValues(alpha: 0.4)),
        ),
      ),
    );
  }
}

class LmsExportDropdownButton extends StatelessWidget {
  final String label;
  final VoidCallback onExportXlsx;
  final VoidCallback onExportCsv;
  const LmsExportDropdownButton({
    super.key,
    this.label = 'Export Report',
    required this.onExportXlsx,
    required this.onExportCsv,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return PopupMenuButton<String>(
      onSelected: (v) {
        if (v == 'xlsx') onExportXlsx();
        if (v == 'csv') onExportCsv();
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
            value: 'xlsx',
            child: ListTile(
                dense: true,
                leading: Icon(Icons.table_view_rounded, size: 18),
                title: Text('Export to Excel (.xlsx)'))),
        PopupMenuItem(
            value: 'csv',
            child: ListTile(
                dense: true,
                leading: Icon(Icons.download_rounded, size: 18),
                title: Text('Export to CSV (.csv)'))),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: p.primary,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.download_rounded, color: Colors.white, size: 17),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5)),
            const SizedBox(width: 4),
            const Icon(Icons.arrow_drop_down_rounded,
                color: Colors.white, size: 18),
          ],
        ),
      ),
    );
  }
}

class LmsDonutSegment {
  final String key;
  final String label;
  final double value;
  final Color color;
  const LmsDonutSegment(
      {required this.key,
      required this.label,
      required this.value,
      required this.color});
}

class LmsDonutChartCard extends StatelessWidget {
  final String title;
  final String centerPrimary;
  final String centerSecondary;
  final List<LmsDonutSegment> segments;
  final ValueChanged<String>? onSegmentTap;

  const LmsDonutChartCard({
    super.key,
    required this.title,
    required this.centerPrimary,
    required this.centerSecondary,
    required this.segments,
    this.onSegmentTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final total = segments.fold<double>(0, (s, e) => s + e.value);
    final safeTotal = total <= 0 ? 1.0 : total;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 136,
                height: 136,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 42,
                        sectionsSpace: 2,
                        pieTouchData: PieTouchData(
                          touchCallback: (ev, resp) {
                            if (ev is FlTapUpEvent &&
                                resp?.touchedSection != null &&
                                onSegmentTap != null) {
                              final idx =
                                  resp!.touchedSection!.touchedSectionIndex;
                              if (idx >= 0 && idx < segments.length) {
                                onSegmentTap!(segments[idx].key);
                              }
                            }
                          },
                        ),
                        sections: total <= 0
                            ? [
                                PieChartSectionData(
                                    value: 1,
                                    color: p.border,
                                    radius: 22,
                                    showTitle: false)
                              ]
                            : segments
                                .map((s) => PieChartSectionData(
                                      value: s.value <= 0 ? 0.01 : s.value,
                                      color: s.color,
                                      radius: 22,
                                      showTitle: false,
                                    ))
                                .toList(),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(centerPrimary,
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 17)),
                        Text(centerSecondary,
                            style: TextStyle(
                                color: p.textMuted,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600),
                            textAlign: TextAlign.center),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: segments.map((s) {
                    final pct = ((s.value / safeTotal) * 100).round();
                    return InkWell(
                      onTap: onSegmentTap != null
                          ? () => onSegmentTap!(s.key)
                          : null,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: 4, horizontal: 4),
                        child: Row(
                          children: [
                            Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                    color: s.color,
                                    borderRadius: BorderRadius.circular(3))),
                            const SizedBox(width: 7),
                            Expanded(
                                child: Text(s.label,
                                    style: TextStyle(
                                        color: p.text,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600),
                                    overflow: TextOverflow.ellipsis)),
                            Text('${s.value.round()} ($pct%)',
                                style: TextStyle(
                                    color: p.textMuted,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class LmsTrendLineChartCard extends StatelessWidget {
  final String title;
  final List<Map<String, dynamic>> points;
  final String suffix;
  final Color? lineColor;

  const LmsTrendLineChartCard({
    super.key,
    required this.title,
    required this.points,
    this.suffix = '%',
    this.lineColor,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final clr = lineColor ?? p.primary;
    final spots = <FlSpot>[];
    double maxY = suffix == '%' ? 100 : 10;
    for (int i = 0; i < points.length; i++) {
      final v = (points[i]['value'] as num?)?.toDouble() ?? 0.0;
      if (v > maxY) maxY = v * 1.15;
      spots.add(FlSpot(i.toDouble(), v));
    }
    if (spots.isEmpty) spots.add(const FlSpot(0, 0));

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(title,
                      style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5))),
              if (points.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: clr, borderRadius: BorderRadius.circular(8)),
                  child: Text('${points.last['value']}$suffix',
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 146,
            child: LineChart(
              LineChartData(
                minY: 0,
                maxY: maxY,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) => FlLine(
                      color: p.border.withValues(alpha: 0.6), strokeWidth: 0.8),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 34,
                      getTitlesWidget: (v, _) => Text('${v.round()}$suffix',
                          style: TextStyle(color: p.textMuted, fontSize: 9.5)),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      interval: 1,
                      getTitlesWidget: (v, _) {
                        final i = v.toInt();
                        if (i < 0 || i >= points.length) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(points[i]['label']?.toString() ?? '',
                              style:
                                  TextStyle(color: p.textMuted, fontSize: 9.5)),
                        );
                      },
                    ),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    color: clr,
                    barWidth: 2.8,
                    dotData: const FlDotData(show: true),
                    belowBarData: BarAreaData(
                      show: true,
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          clr.withValues(alpha: 0.28),
                          clr.withValues(alpha: 0.0)
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class LmsBarChartCard extends StatelessWidget {
  final String title;
  final List<Map<String, dynamic>> bars; // {label, value, color?}
  final String suffix;

  const LmsBarChartCard({
    super.key,
    required this.title,
    required this.bars,
    this.suffix = '%',
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    double maxY = suffix == '%' ? 100 : 10;
    for (final b in bars) {
      final v = (b['value'] as num?)?.toDouble() ?? 0.0;
      if (v > maxY) maxY = v * 1.2;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
          const SizedBox(height: 12),
          SizedBox(
            height: 146,
            child: bars.isEmpty
                ? Center(
                    child: Text('No analytics data for current filters',
                        style: TextStyle(color: p.textMuted, fontSize: 12)))
                : BarChart(
                    BarChartData(
                      maxY: maxY,
                      gridData: FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          getDrawingHorizontalLine: (_) => FlLine(
                              color: p.border.withValues(alpha: 0.6),
                              strokeWidth: 0.8)),
                      borderData: FlBorderData(show: false),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 34,
                            getTitlesWidget: (v, _) => Text(
                                '${v.round()}$suffix',
                                style: TextStyle(
                                    color: p.textMuted, fontSize: 9.5)),
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            getTitlesWidget: (v, _) {
                              final i = v.toInt();
                              if (i < 0 || i >= bars.length) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: Text(
                                  bars[i]['label']?.toString() ?? '',
                                  style: TextStyle(
                                      color: p.textMuted,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: List.generate(bars.length, (i) {
                        final v = (bars[i]['value'] as num?)?.toDouble() ?? 0.0;
                        final c = bars[i]['color'] is Color
                            ? bars[i]['color'] as Color
                            : p.primary;
                        return BarChartGroupData(
                          x: i,
                          barRods: [
                            BarChartRodData(
                              toY: v,
                              width: 24,
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(6)),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [c, c.withValues(alpha: 0.55)],
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class LmsSearchableFilterDropdown extends StatelessWidget {
  final String label;
  final String? value;
  final List<(String, String)> items;
  final ValueChanged<String?> onChanged;
  const LmsSearchableFilterDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
        key: ValueKey('lms_flt_${label}_${value ?? 'all'}'),
        initialValue: value,
        isDense: true,
        isExpanded: true,
        allowClear: true,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        items: [
          DropdownMenuItem(
              value: null,
              child: Text('All $label', overflow: TextOverflow.ellipsis)),
          ...items.map((e) => DropdownMenuItem(
              value: e.$1, child: Text(e.$2, overflow: TextOverflow.ellipsis))),
        ],
        onChanged: onChanged,
      ),
    );
  }
}
