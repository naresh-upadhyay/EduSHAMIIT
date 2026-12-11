import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers/auth_provider.dart';
import 'providers/message_queue_provider.dart';
import 'widgets/mq_kpi_cards.dart';
import 'widgets/mq_channel_tabs.dart';
import 'widgets/mq_data_table.dart';
import 'widgets/mq_config_panel.dart';
import 'widgets/dialogs/schedules_and_analytics_dialogs.dart';

class MessageQueueScreen extends ConsumerStatefulWidget {
  final String userRole;

  const MessageQueueScreen({super.key, required this.userRole});

  @override
  ConsumerState<MessageQueueScreen> createState() => _MessageQueueScreenState();
}

class _MessageQueueScreenState extends ConsumerState<MessageQueueScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final instituteId = ref.read(authProvider).userData?['institute_id']?.toString();
      ref.read(messageQueueProvider.notifier).init(instituteId: instituteId);
    });
  }

  void _openSchedules() {
    showDialog(
      context: context,
      builder: (_) => const RecurringSchedulesDialog(),
    );
  }

  void _openAnalytics() {
    showDialog(
      context: context,
      builder: (_) => const CostAnalyticsDialog(),
    );
  }

  void _openFailedDeadLetter() {
    ref.read(messageQueueProvider.notifier).applyKpiFilter('DEAD_LETTER');
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 1180;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Auto-refresh & Quick Refresh Bar
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  'Auto-refresh: ',
                  style: TextStyle(fontSize: 11.5, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                ),
                DropdownButton<int>(
                  value: [0, 5, 15, 30, 60].contains(state.autoRefreshSeconds) ? state.autoRefreshSeconds : 15,
                  underline: const SizedBox.shrink(),
                  isDense: true,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('Off', style: TextStyle(fontSize: 11.5))),
                    DropdownMenuItem(value: 5, child: Text('5s', style: TextStyle(fontSize: 11.5))),
                    DropdownMenuItem(value: 15, child: Text('15s', style: TextStyle(fontSize: 11.5))),
                    DropdownMenuItem(value: 30, child: Text('30s', style: TextStyle(fontSize: 11.5))),
                    DropdownMenuItem(value: 60, child: Text('60s', style: TextStyle(fontSize: 11.5))),
                  ],
                  onChanged: (v) {
                    if (v != null) notifier.setAutoRefreshSeconds(v);
                  },
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: notifier.refreshAll,
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('Refresh Queue', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // 1. 6 Clickable KPI Cards
            const MqKpiCards(),
            const SizedBox(height: 14),

            // 2. Channel Tabs
            const MqChannelTabs(),
            const SizedBox(height: 14),

            // 3. 2-Column Main Workspace (Data Table + Outgoing Configuration Panel)
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: MqDataTable(
                      onOpenAnalytics: _openAnalytics,
                      onOpenSchedules: _openSchedules,
                      onOpenFailedDeadLetter: _openFailedDeadLetter,
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 345,
                    child: MqConfigPanel(onOpenSchedules: _openSchedules),
                  ),
                ],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MqDataTable(
                    onOpenAnalytics: _openAnalytics,
                    onOpenSchedules: _openSchedules,
                    onOpenFailedDeadLetter: _openFailedDeadLetter,
                  ),
                  const SizedBox(height: 16),
                  MqConfigPanel(onOpenSchedules: _openSchedules),
                ],
              ),
          ],
        );
      },
    );
  }
}
