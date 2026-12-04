import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../providers/message_queue_provider.dart';

class MqKpiCards extends ConsumerWidget {
  const MqKpiCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    final kpis = state.kpis;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fmt = NumberFormat('#,##0');

    final cards = [
      _KpiSpec(
        title: 'Total Queued',
        value: fmt.format(kpis.totalQueued),
        icon: Icons.send_rounded,
        color: Theme.of(context).colorScheme.primary,
        filterStatus: 'PENDING_QUEUE',
      ),
      _KpiSpec(
        title: 'Delivered',
        value: fmt.format(kpis.delivered),
        icon: Icons.check_circle_outline_rounded,
        color: const Color(0xFF10B981),
        filterStatus: 'DELIVERED_ALL',
      ),
      _KpiSpec(
        title: 'Scheduled',
        value: fmt.format(kpis.scheduled),
        icon: Icons.access_time_rounded,
        color: const Color(0xFF3B82F6),
        filterStatus: 'SCHEDULED',
      ),
      _KpiSpec(
        title: 'In Progress',
        value: fmt.format(kpis.inProgress),
        icon: Icons.sync_rounded,
        color: const Color(0xFFF59E0B),
        filterStatus: 'IN_PROGRESS',
      ),
      _KpiSpec(
        title: 'Failed',
        value: fmt.format(kpis.failed),
        icon: Icons.error_outline_rounded,
        color: const Color(0xFFEF4444),
        filterStatus: 'FAILED_OR_DLQ',
      ),
      _KpiSpec(
        title: 'Delivery Success',
        value: '${kpis.deliverySuccessPct.toStringAsFixed(1)}%',
        icon: Icons.analytics_outlined,
        color: const Color(0xFF06B6D4),
        filterStatus: 'ALL',
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 900;
        if (isNarrow) {
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: cards.map((c) {
              final width = (constraints.maxWidth - 10) / 2;
              return SizedBox(
                width: width.clamp(140, 280),
                child: _buildCard(c, state.statusFilter == c.filterStatus, isDark, () => notifier.applyKpiFilter(c.filterStatus)),
              );
            }).toList(),
          );
        }
        return Row(
          children: cards.asMap().entries.map((e) {
            final idx = e.key;
            final c = e.value;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: idx < cards.length - 1 ? 12 : 0),
                child: _buildCard(
                  c,
                  state.statusFilter == c.filterStatus,
                  isDark,
                  () => notifier.applyKpiFilter(c.filterStatus),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Widget _buildCard(_KpiSpec c, bool isSelected, bool isDark, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? c.color
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.5 : 1,
          ),
          boxShadow: [
            if (!isDark)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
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
                color: c.color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.color.withValues(alpha: 0.3)),
              ),
              child: Icon(c.icon, color: c.color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    c.value,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    c.title,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    ),
                    maxLines: 1,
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

class _KpiSpec {
  final String title;
  final String value;
  final IconData icon;
  final Color color;
  final String filterStatus;

  const _KpiSpec({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
    required this.filterStatus,
  });
}
