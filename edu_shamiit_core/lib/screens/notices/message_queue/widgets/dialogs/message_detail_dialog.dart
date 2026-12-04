import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/message_queue_provider.dart';
import '../../services/message_queue_api_service.dart';

class MessageDetailDialog extends ConsumerStatefulWidget {
  final String queueId;

  const MessageDetailDialog({super.key, required this.queueId});

  @override
  ConsumerState<MessageDetailDialog> createState() =>
      _MessageDetailDialogState();
}

class _MessageDetailDialogState extends ConsumerState<MessageDetailDialog> {
  bool _loading = true;
  Map<String, dynamic>? _detail;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await MessageQueueApiService.instance
          .getMessageDetail(widget.queueId);
      if (mounted) {
        setState(() {
          _detail = res;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  String _fmtDt(dynamic v) {
    if (v == null) return '-';
    final dt = DateTime.tryParse(v.toString());
    if (dt == null) return v.toString();
    return DateFormat('dd MMM yyyy, hh:mm:ss a').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final msg = _detail?['message'] as Map<String, dynamic>? ?? {};
    final attempts =
        List<Map<String, dynamic>>.from(_detail?['attempts'] ?? []);
    final timeline =
        List<Map<String, dynamic>>.from(_detail?['timeline'] ?? []);
    final status = (msg['status'] ?? '').toString();

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: 780,
            maxHeight: MediaQuery.of(context).size.height * 0.88),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Icon(Icons.mark_email_unread_outlined,
                      color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          msg['queue_code']?.toString() ?? 'Message Details',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        if (msg['message_title'] != null)
                          Text(msg['message_title'].toString(),
                              style: const TextStyle(
                                  fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                  IconButton(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded, size: 18)),
                  IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Text(_error!,
                              style: const TextStyle(color: Colors.red)))
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                spacing: 14,
                                runSpacing: 10,
                                children: [
                                  _metaChip('Channel',
                                      '${msg['channel'] ?? '-'}', isDark),
                                  _metaChip('Status', status, isDark),
                                  _metaChip('Priority',
                                      '${msg['priority'] ?? '-'}', isDark),
                                  _metaChip(
                                      'Sender',
                                      '${msg['sender_identity'] ?? 'Default'}',
                                      isDark),
                                  _metaChip(
                                      'Recipient',
                                      '${msg['recipient_name']} (${msg['recipient_type']})',
                                      isDark),
                                  _metaChip(
                                      'Contact',
                                      '${msg['recipient_contact_masked'] ?? '-'}',
                                      isDark),
                                  _metaChip('Source',
                                      '${msg['source_module'] ?? '-'}', isDark),
                                  _metaChip(
                                      'Attempts',
                                      '${msg['attempt_count'] ?? 0}/${msg['max_attempts'] ?? 3}',
                                      isDark),
                                  _metaChip('Scheduled',
                                      _fmtDt(msg['scheduled_at']), isDark),
                                  _metaChip('Delivered',
                                      _fmtDt(msg['delivered_at']), isDark),
                                ],
                              ),
                              const SizedBox(height: 16),
                              if (msg['failure_reason'] != null) ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEF4444)
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: const Color(0xFFEF4444)
                                            .withValues(alpha: 0.4)),
                                  ),
                                  child: Text(
                                    'Failure (${msg['failure_category'] ?? 'ERROR'}): ${msg['failure_reason']}',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFFEF4444),
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],
                              const Text('Message Body',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: isDark
                                          ? const Color(0xFF334155)
                                          : const Color(0xFFE2E8F0)),
                                ),
                                child: SelectableText(
                                  msg['message_body']?.toString() ?? '',
                                  style: const TextStyle(
                                      fontSize: 12.5, height: 1.5),
                                ),
                              ),
                              const SizedBox(height: 18),
                              const Text('Delivery Timeline',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              if (timeline.isEmpty)
                                const Text('No timeline events recorded yet.',
                                    style: TextStyle(fontSize: 12))
                              else
                                ...timeline.map((ev) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(Icons.fiber_manual_record,
                                              size: 10,
                                              color: Theme.of(context).colorScheme.primary),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                    '${ev['title']} (${_fmtDt(ev['created_at'])})',
                                                    style: const TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700)),
                                                if (ev['description'] != null)
                                                  Text(
                                                      ev['description']
                                                          .toString(),
                                                      style: const TextStyle(
                                                          fontSize: 11.5,
                                                          color: Color(
                                                              0xFF64748B))),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    )),
                              const SizedBox(height: 14),
                              const Text('Delivery Attempts',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              if (attempts.isEmpty)
                                const Text('No delivery attempts executed yet.',
                                    style: TextStyle(fontSize: 12))
                              else
                                ...attempts.map((a) => Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? const Color(0xFF0F172A)
                                            : const Color(0xFFF8FAFC),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                            color: isDark
                                                ? const Color(0xFF334155)
                                                : const Color(0xFFE2E8F0)),
                                      ),
                                      child: Text(
                                        'Attempt #${a['attempt_number']} • ${a['attempt_status']} • ${a['provider'] ?? '-'} • ${_fmtDt(a['completed_at'] ?? a['started_at'])}${a['failure_message'] != null ? '\nError: ${a['failure_message']}' : ''}',
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                    )),
                            ],
                          ),
                        ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (['FAILED', 'DEAD_LETTER', 'RETRY_PENDING']
                      .contains(status))
                    ElevatedButton.icon(
                      onPressed: () async {
                        await MessageQueueApiService.instance
                            .retryMessage(widget.queueId);
                        if (mounted) {
                          ref.read(messageQueueProvider.notifier).refreshAll();
                          _load();
                        }
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry Now'),
                    ),
                  const SizedBox(width: 8),
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metaChip(String label, String val, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 10,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w600)),
          Text(val,
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
