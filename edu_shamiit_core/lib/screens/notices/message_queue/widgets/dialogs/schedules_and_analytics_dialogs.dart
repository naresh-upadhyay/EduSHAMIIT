import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../models/message_queue_models.dart';
import '../../services/message_queue_api_service.dart';

class RecurringSchedulesDialog extends ConsumerStatefulWidget {
  const RecurringSchedulesDialog({super.key});

  @override
  ConsumerState<RecurringSchedulesDialog> createState() => _RecurringSchedulesDialogState();
}

class _RecurringSchedulesDialogState extends ConsumerState<RecurringSchedulesDialog> {
  bool _loading = true;
  List<RecurringScheduleModel> _schedules = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await MessageQueueApiService.instance.listSchedules();
      if (mounted) {
        setState(() {
          _schedules = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 560),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
              child: Row(
                children: [
                  const Icon(Icons.event_repeat_rounded, color: Color(0xFF3B82F6)),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Recurring Communication Schedules & Rules', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded, size: 18)),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _schedules.isEmpty
                      ? const Center(child: Text('No recurring schedules created yet. Use Compose Message > Recurring Schedule to add one.'))
                      : ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: _schedules.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final s = _schedules[idx];
                            final active = s.status == 'ACTIVE';
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('${s.scheduleCode} • ${s.title}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${s.channel} • ${s.messageType} • ${s.frequency} • Rate: ${s.sendRate}/${s.rateInterval.toLowerCase()} • Runs: ${s.occurrencesCreated}${s.maxOccurrences != null ? "/${s.maxOccurrences}" : ""}',
                                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                        ),
                                        if (s.nextRunAt != null)
                                          Text(
                                            'Next run: ${DateFormat('dd MMM yyyy, hh:mm a').format(s.nextRunAt!.toLocal())}',
                                            style: const TextStyle(fontSize: 11, color: Color(0xFF3B82F6)),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: (active ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(s.status, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: active ? const Color(0xFF10B981) : const Color(0xFFF59E0B))),
                                  ),
                                  const SizedBox(width: 8),
                                  if (s.status == 'ACTIVE')
                                    OutlinedButton(
                                      onPressed: () async {
                                        await MessageQueueApiService.instance.pauseSchedule(s.id);
                                        _load();
                                      },
                                      child: const Text('Pause', style: TextStyle(fontSize: 11.5)),
                                    )
                                  else if (s.status == 'PAUSED')
                                    ElevatedButton(
                                      onPressed: () async {
                                        await MessageQueueApiService.instance.resumeSchedule(s.id);
                                        _load();
                                      },
                                      child: const Text('Resume', style: TextStyle(fontSize: 11.5)),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class CostAnalyticsDialog extends StatefulWidget {
  const CostAnalyticsDialog({super.key});

  @override
  State<CostAnalyticsDialog> createState() => _CostAnalyticsDialogState();
}

class _CostAnalyticsDialogState extends State<CostAnalyticsDialog> {
  bool _loading = true;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await MessageQueueApiService.instance.getAnalytics(days: 30);
      if (mounted) {
        setState(() {
          _data = res;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sum = _data['summary'] as Map<String, dynamic>? ?? {};
    final byChannel = List<Map<String, dynamic>>.from(_data['by_channel'] ?? []);

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 560),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
              child: Row(
                children: [
                  const Icon(Icons.insights_rounded, color: Color(0xFF10B981)),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Cost & Delivery Usage Analytics (Last 30 Days)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              _statCard('Total Messages', '${sum['total_messages'] ?? 0}', Theme.of(context).colorScheme.primary, isDark),
                              _statCard('Delivered', '${sum['successful_deliveries'] ?? 0}', const Color(0xFF10B981), isDark),
                              _statCard('Failed / DLQ', '${sum['failed_deliveries'] ?? 0}', const Color(0xFFEF4444), isDark),
                              _statCard('Retried', '${sum['retried_messages'] ?? 0}', const Color(0xFFF59E0B), isDark),
                              _statCard('Est. Cost', '₹${((sum['estimated_cost'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}', const Color(0xFF06B6D4), isDark),
                              _statCard('Actual Cost', '₹${((sum['actual_cost'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}', const Color(0xFF8B5CF6), isDark),
                            ],
                          ),
                          const SizedBox(height: 16),
                          const Text('Usage & Cost by Channel', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          ...byChannel.map((c) => ListTile(
                                dense: true,
                                title: Text('${c['channel']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Text('Total: ${c['total']} • Delivered: ${c['delivered']} • Failed: ${c['failed']}'),
                                trailing: Text('Est ₹${((c['estimated_cost'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              )),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(String label, String val, Color color, bool isDark) {
    return Container(
      width: 155,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          const SizedBox(height: 4),
          Text(val, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }
}
