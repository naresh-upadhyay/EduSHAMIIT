import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformNotificationsScreen extends ConsumerStatefulWidget {
  const PlatformNotificationsScreen({super.key});

  @override
  ConsumerState<PlatformNotificationsScreen> createState() =>
      _PlatformNotificationsScreenState();
}

class _PlatformNotificationsScreenState
    extends ConsumerState<PlatformNotificationsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _notifications = [];
  List<Map<String, dynamic>> _templates = [];
  List<Map<String, dynamic>> _institutes = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get('/platform/notifications', useCache: false);
      final sRes = await ApiService().get('/platform/institutes', query: {'page_size': 100}, useCache: false);
      setState(() {
        _notifications = (res['data']?['notifications'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _templates = (res['data']?['templates'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _institutes = (sRes['data']?['items'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _composeNotification() async {
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    final lookups = ref.read(platformLookupsProvider);
    final catOpts = lookups.optionsFor('NOTIFICATION_CATEGORY').map((e) => e.code).toList();
    String category = catOpts.isNotEmpty ? catOpts.first : 'announcement';
    String severity = 'info';
    String targetScope = 'all_institutes';
    final selectedInstitutes = <String>{};
    final selectedChannels = <String>{'in_app', 'email'};

    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
          title: const Text('Dispatch Platform Notification'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title *')),
                  const SizedBox(height: 10),
                  TextField(controller: msgCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Message *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: category,
                          labelText: 'Category',
                          items: catOpts.isNotEmpty ? catOpts : const ['announcement', 'maintenance', 'subscription', 'security'],
                          onChanged: (v) {
                            if (v != null) setS(() => category = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: severity,
                          labelText: 'Severity',
                          items: const ['info', 'warning', 'critical', 'success'],
                          onChanged: (v) {
                            if (v != null) setS(() => severity = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<String>(
                    value: targetScope,
                    labelText: 'Audience',
                    items: const ['all_institutes', 'selected_institutes', 'platform_staff'],
                    onChanged: (v) {
                      if (v != null) setS(() => targetScope = v);
                    },
                  ),
                  if (targetScope == 'selected_institutes') ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: _institutes.map((s) {
                        final id = s['id'].toString();
                        return FilterChip(
                          label: Text('${s['name']}'),
                          selected: selectedInstitutes.contains(id),
                          onSelected: (v) => setS(() => v ? selectedInstitutes.add(id) : selectedInstitutes.remove(id)),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 10),
                  const Text('Channels:', style: TextStyle(fontWeight: FontWeight.w700)),
                  Wrap(
                    spacing: 8,
                    children: ['in_app', 'email', 'sms'].map((ch) => FilterChip(
                      label: Text(ch.toUpperCase()),
                      selected: selectedChannels.contains(ch),
                      onSelected: (v) => setS(() => v ? selectedChannels.add(ch) : selectedChannels.remove(ch)),
                    )).toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService().post('/platform/notifications', {
                    'title': titleCtrl.text.trim(),
                    'message': msgCtrl.text.trim(),
                    'category': category,
                    'severity': severity,
                    'target_scope': targetScope,
                    'target_institute_ids': selectedInstitutes.toList(),
                    'channels': selectedChannels.toList(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Send Broadcast'),
            ),
          ],
        ),
      ),
    );
    if (sent == true) {
      if (mounted) showPlatformToast(context, 'Notification dispatched.');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Platform Communications',
            title: 'Platform Notifications & Broadcasts',
            subtitle: 'Send platform-wide announcements, maintenance alerts, renewal reminders, and track multi-channel delivery.',
            icon: Icons.campaign_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: _composeNotification,
                icon: Icons.send_rounded,
                label: 'New Broadcast',
              ),
            ],
          ),
          const SizedBox(height: 16),
          PlatformSectionCard(
            title: 'Notification Templates (${_templates.length})',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _templates.map((t) => Chip(label: Text('${t['name']} (${t['code']})'))).toList(),
            ),
          ),
          const SizedBox(height: 16),
          PlatformSectionCard(
            title: 'Dispatched Notifications (${_notifications.length})',
            child: _notifications.isEmpty
                ? const Text('No platform broadcasts sent yet.')
                : Column(
                    children: _notifications.map((n) => ListTile(
                      title: Text('${n['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${n['message']}\nScope: ${n['target_scope']} • Delivered: ${n['delivered_count'] ?? 0} • Failed: ${n['failed_count'] ?? 0}'),
                      trailing: PlatformStatusBadge('${n['severity']}'),
                    )).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}
