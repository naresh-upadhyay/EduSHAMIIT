import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../services/payment_lookup_helper.dart';

/// Shared DB-driven communication channel selector for Fee & Salary screens.
/// Reads active channels from lookup key `COMM_CHANNEL`.
class NotificationChannelSelector extends StatefulWidget {
  final bool enabled;
  final ValueChanged<bool> onEnabledChanged;
  final Set<String> selectedChannels;
  final ValueChanged<Set<String>> onChannelsChanged;
  final String title;
  final String subtitle;

  const NotificationChannelSelector({
    super.key,
    required this.enabled,
    required this.onEnabledChanged,
    required this.selectedChannels,
    required this.onChannelsChanged,
    this.title = 'Queue Delivery Notification',
    this.subtitle = 'Dispatches via Announcements > Message Queue using System Configuration sender settings',
  });

  @override
  State<NotificationChannelSelector> createState() => _NotificationChannelSelectorState();
}

class _NotificationChannelSelectorState extends State<NotificationChannelSelector> {
  List<PaymentLookupItem> _channels = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadChannels();
  }

  Future<void> _loadChannels() async {
    final items = await PaymentLookupHelper.instance.getActiveLookup('COMM_CHANNEL');
    if (mounted) {
      setState(() {
        _channels = items.where((i) => i.code.toUpperCase() != 'ALL').toList();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: widget.enabled
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.4)
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.mark_email_read_outlined, size: 18, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      widget.subtitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: widget.enabled,
                activeThumbColor: Colors.white,
                onChanged: widget.onEnabledChanged,
                activeTrackColor: Theme.of(context).colorScheme.primary,
              ),
            ],
          ),
          if (widget.enabled) ...[
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: LinearProgressIndicator(minHeight: 2),
              )
            else if (_channels.isEmpty)
              const Text(
                'No communication channels loaded from lookup table (COMM_CHANNEL).',
                style: TextStyle(fontSize: 11, color: Color(0xFFDC2626)),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _channels.map((ch) {
                  final code = ch.code.toUpperCase();
                  final isSelected = widget.selectedChannels.contains(code);
                  return FilterChip(
                    label: Text(ch.label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                    selected: isSelected,
                    selectedColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                    checkmarkColor: Theme.of(context).colorScheme.primary,
                    onSelected: (v) {
                      final next = Set<String>.from(widget.selectedChannels);
                      if (v) {
                        next.add(code);
                      } else {
                        next.remove(code);
                      }
                      widget.onChannelsChanged(next);
                    },
                  );
                }).toList(),
              ),
          ],
        ],
      ),
    );
  }
}

/// Opens a quick modal dialog to select notification channels from `COMM_CHANNEL`
/// (and optional custom message) before queuing bulk notifications.
Future<({List<String> channels, String customMessage})?> showNotificationChannelPickerDialog(
  BuildContext context, {
  required String title,
  required String subtitle,
  List<String> initialChannels = const ['EMAIL', 'SMS'],
  bool allowCustomMessage = true,
}) async {
  final channels = await PaymentLookupHelper.instance.getActiveLookup('COMM_CHANNEL');
  if (!context.mounted) return null;

  final available = channels.where((c) => c.code.toUpperCase() != 'ALL').toList();
  final selected = Set<String>.from(initialChannels.map((e) => e.toUpperCase()));
  final msgController = TextEditingController();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: math.min(440.0, MediaQuery.sizeOf(ctx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(subtitle, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(height: 12),
              const Text('Select Delivery Channels (Message Queue)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (available.isEmpty)
                const Text('No channels available in COMM_CHANNEL lookup.', style: TextStyle(fontSize: 12, color: Color(0xFFDC2626)))
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: available.map((ch) {
                    final code = ch.code.toUpperCase();
                    return FilterChip(
                      label: Text(ch.label, style: const TextStyle(fontSize: 12)),
                      selected: selected.contains(code),
                      onSelected: (v) => setLocal(() {
                        if (v) {
                          selected.add(code);
                        } else {
                          selected.remove(code);
                        }
                      }),
                    );
                  }).toList(),
                ),
              if (allowCustomMessage) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: msgController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Custom Message Note (Optional)',
                    hintText: 'Leave blank to use the configured system template...',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: selected.isEmpty ? null : () => Navigator.of(ctx).pop(true),
            child: const Text('Queue Messages'),
          ),
        ],
      ),
    ),
  );

  final customMsg = msgController.text.trim();
  msgController.dispose();
  if (confirmed != true) return null;
  return (channels: selected.toList(), customMessage: customMsg);
}
