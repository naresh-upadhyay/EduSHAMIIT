import 'package:flutter/material.dart';
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';
import 'schedule_broadcast_dialog.dart';

class ScheduledBroadcastsTabView extends StatelessWidget {
  final BroadcastProvider provider;

  const ScheduledBroadcastsTabView({super.key, required this.provider});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = provider.scheduledList;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Scheduled Live Broadcasts',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Manage upcoming scheduled live classes and go live directly on schedule',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => ScheduleBroadcastDialog(provider: provider),
                ),
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('Schedule New Stream'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (provider.isLoading)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (list.isEmpty)
            Container(
              padding: const EdgeInsets.all(40),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.65)),
              ),
              child: Column(
                children: [
                  Icon(Icons.event_busy,
                      size: 48, color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
                  const SizedBox(height: 12),
                  Text(
                    'No Scheduled Broadcasts Found',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Click "Schedule New Stream" to plan an upcoming live broadcast session.',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 660;
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, index) => _buildScheduledCard(
                    context,
                    list[index],
                    isCompact: isCompact,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildScheduledCard(
    BuildContext context,
    ScheduledBroadcastItem item, {
    required bool isCompact,
  }) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.live_tv, color: cs.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          item.title,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            item.platform.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF15803D)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.classSubject,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        _iconMeta(
                            cs, Icons.calendar_today, item.scheduledDate),
                        _iconMeta(cs, Icons.access_time, item.scheduledTime),
                        if (item.privacy != null)
                          _iconMeta(cs, Icons.lock_outline, item.privacy!),
                        if (item.quality != null)
                          _iconMeta(
                              cs, Icons.high_quality_outlined, item.quality!),
                      ],
                    ),
                  ],
                ),
              ),
              if (!isCompact) ...[
                const SizedBox(width: 12),
                _buildActionsRow(context, item),
              ],
            ],
          ),
          if (isCompact) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: _buildActionsRow(context, item),
            ),
          ],
        ],
      ),
    );
  }

  Widget _iconMeta(ColorScheme cs, IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13.5, color: cs.onSurfaceVariant),
        const SizedBox(width: 5),
        Text(text, style: TextStyle(fontSize: 12, color: cs.onSurface)),
      ],
    );
  }

  Widget _buildActionsRow(BuildContext context, ScheduledBroadcastItem item) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: () async {
            final ok = await provider.goLiveScheduledBroadcast(item.id);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(ok
                    ? '"${item.title}" is now LIVE!'
                    : 'Failed to go live from schedule.'),
                backgroundColor:
                    ok ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
              ),
            );
          },
          icon: const Icon(Icons.play_arrow_rounded, size: 17),
          label: const Text('Go Live'),
          style: OutlinedButton.styleFrom(
            foregroundColor: cs.primary,
            side: BorderSide(color: cs.primary.withValues(alpha: 0.6)),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
        ),
        const SizedBox(width: 4),
        PopupMenuButton<String>(
          icon: Icon(Icons.more_vert, color: cs.onSurfaceVariant),
          tooltip: 'Broadcast Actions',
          onSelected: (value) async {
            if (value == 'edit') {
              await showDialog(
                context: context,
                builder: (_) => ScheduleBroadcastDialog(
                  provider: provider,
                  existing: item,
                ),
              );
            } else if (value == 'go_live') {
              final ok = await provider.goLiveScheduledBroadcast(item.id);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                      ok ? 'Broadcast started!' : 'Could not start broadcast.'),
                  backgroundColor:
                      ok ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                ),
              );
            } else if (value == 'delete') {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Cancel Scheduled Broadcast?'),
                  content: Text(
                      'This will permanently cancel "${item.title}". Continue?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Keep'),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Cancel Broadcast'),
                    ),
                  ],
                ),
              );
              if (confirm == true) {
                final ok = await provider.deleteScheduledBroadcast(item.id);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(ok
                        ? 'Scheduled broadcast deleted.'
                        : 'Failed to delete broadcast.'),
                  ),
                );
              }
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit Details')),
            PopupMenuItem(value: 'go_live', child: Text('Go Live Now')),
            PopupMenuItem(
              value: 'delete',
              child: Text('Cancel Broadcast',
                  style: TextStyle(color: Color(0xFFDC2626))),
            ),
          ],
        ),
      ],
    );
  }
}
