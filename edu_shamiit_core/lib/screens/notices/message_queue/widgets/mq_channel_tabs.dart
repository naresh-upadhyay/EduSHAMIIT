import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../models/message_queue_models.dart';
import '../providers/message_queue_provider.dart';

class MqChannelTabs extends ConsumerWidget {
  const MqChannelTabs({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fmt = NumberFormat('#,##0');

    final statsByChannel = <String, ChannelStatModel>{
      for (final cs in state.channelStats) cs.channel: cs,
    };

    final totalAll = state.channelStats.fold<int>(0, (sum, c) => sum + c.totalCount);

    final tabs = [
      _ChanTabSpec('ALL', 'All Messages', totalAll, Icons.all_inbox_rounded, Theme.of(context).colorScheme.primary),
      _ChanTabSpec('EMAIL', 'Email', statsByChannel['EMAIL']?.totalCount ?? 0, Icons.mail_outline_rounded, const Color(0xFF38BDF8)),
      _ChanTabSpec('SMS', 'SMS', statsByChannel['SMS']?.totalCount ?? 0, Icons.sms_outlined, const Color(0xFFA855F7)),
      _ChanTabSpec('WHATSAPP', 'WhatsApp', statsByChannel['WHATSAPP']?.totalCount ?? 0, Icons.chat_outlined, const Color(0xFF10B981)),
      _ChanTabSpec('IN_APP', 'In-App', statsByChannel['IN_APP']?.totalCount ?? 0, Icons.notifications_none_rounded, const Color(0xFFF59E0B)),
      _ChanTabSpec('PUSH', 'Push', statsByChannel['PUSH']?.totalCount ?? 0, Icons.mobile_friendly_rounded, const Color(0xFFEC4899)),
      _ChanTabSpec('OTHER', 'Others', statsByChannel['OTHER']?.totalCount ?? 0, Icons.more_horiz_rounded, const Color(0xFF64748B)),
    ];

    final activeStat = state.activeChannel == 'ALL' ? null : statsByChannel[state.activeChannel];
    final showConfigWarning = activeStat != null && (!activeStat.config.isConfigured || !activeStat.config.isEnabled);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: tabs.map((t) {
                final isSelected = state.activeChannel == t.id;
                final stat = statsByChannel[t.id];
                final isConfigured = t.id == 'ALL' || (stat?.config.isConfigured ?? true);
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: InkWell(
                    onTap: () => notifier.setChannel(t.id),
                    borderRadius: BorderRadius.circular(8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            t.icon,
                            size: 16,
                            color: isSelected ? Colors.white : t.color,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            '${t.label} (${fmt.format(t.count)})',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                              color: isSelected
                                  ? Colors.white
                                  : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
                            ),
                          ),
                          if (!isConfigured) ...[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 14,
                              color: isSelected ? Colors.amber.shade200 : const Color(0xFFF59E0B),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        if (showConfigWarning) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Color(0xFFF59E0B), size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    !activeStat.config.isEnabled
                        ? '${activeStat.channel} channel is currently disabled. Enable it in Channel Settings to resume dispatch.'
                        : '${activeStat.channel} provider (${activeStat.config.providerName}) is not fully configured or verified yet. Configure sender details in System Configuration or Channel Settings.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.amber.shade200 : const Color(0xFF92400E),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ChanTabSpec {
  final String id;
  final String label;
  final int count;
  final IconData icon;
  final Color color;

  const _ChanTabSpec(this.id, this.label, this.count, this.icon, this.color);
}
