import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformNotificationsScreen extends ConsumerStatefulWidget {
  const PlatformNotificationsScreen({super.key});

  @override
  ConsumerState<PlatformNotificationsScreen> createState() =>
      _PlatformNotificationsScreenState();
}

class _PlatformNotificationsScreenState
    extends ConsumerState<PlatformNotificationsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  List<Map<String, dynamic>> _inbox = [];
  List<Map<String, dynamic>> _notifications = [];
  List<Map<String, dynamic>> _templates = [];
  List<Map<String, dynamic>> _institutes = [];
  String _search = '';
  String _statusFilter = 'All';
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService().get('/platform/notifications/inbox', query: {'page': 1, 'page_size': 100}, useCache: false),
        ApiService().get('/platform/notifications', useCache: false),
        ApiService().get('/platform/institutes', query: {'page_size': 100}, useCache: false),
      ]);
      final inboxRes = results[0];
      final res = results[1];
      final sRes = results[2];
      setState(() {
        final rawInbox = inboxRes['data']?['notifications'] ?? inboxRes['notifications'] ?? inboxRes['items'] ?? [];
        _inbox = (rawInbox is List ? rawInbox : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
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

  Future<void> _openInboxItem(Map<String, dynamic> n) async {
    final id = n['id']?.toString();
    if (id != null && id.isNotEmpty && n['is_read'] != true) {
      try {
        await ApiService().patch('/platform/notifications/inbox/$id/read', {'is_read': true});
      } catch (_) {}
    }
    final target = NotificationDeepLinkResolver.resolveFromMap(n, portalPrefix: '/platform');
    if (mounted && target.isNotEmpty) {
      context.go(target);
    }
  }

  Future<void> _composeNotification() async {
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    final actionUrlCtrl = TextEditingController(text: '/platform/announcements');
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
                          items: (() {
                            final opts = ref
                                .read(platformLookupsProvider)
                                .optionsFor('NOTIFICATION_SEVERITY')
                                .map((e) => e.code)
                                .toList();
                            return opts.isNotEmpty
                                ? opts
                                : const ['info', 'warning', 'critical', 'success'];
                          })(),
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
                    items: (() {
                      final opts = ref
                          .read(platformLookupsProvider)
                          .optionsFor('TARGET_AUDIENCE')
                          .map((e) => e.code)
                          .toList();
                      return opts.isNotEmpty
                          ? opts
                          : const ['all_institutes', 'selected_institutes', 'platform_staff'];
                    })(),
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
                  TextField(
                    controller: actionUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Target Slug / URL',
                      hintText: '/platform/institutes or /platform/announcements',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: const [
                      '/platform/announcements',
                      '/platform/institutes',
                      '/platform/subscriptions',
                      '/platform/calendar',
                      '/platform/tickets',
                      '/platform/work/board',
                    ].map((slug) {
                      return ActionChip(
                        label: Text(slug, style: const TextStyle(fontSize: 11)),
                        onPressed: () => setS(() => actionUrlCtrl.text = slug),
                        visualDensity: VisualDensity.compact,
                      );
                    }).toList(),
                  ),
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
                    'action_url': actionUrlCtrl.text.trim(),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final filteredInbox = _inbox.where((n) {
      if (_statusFilter == 'Unread' && n['is_read'] == true) return false;
      if (_statusFilter == 'Read' && n['is_read'] != true) return false;
      final q = _search.trim().toLowerCase();
      if (q.isEmpty) return true;
      return '${n['title'] ?? ''}'.toLowerCase().contains(q) ||
          '${n['message'] ?? ''}'.toLowerCase().contains(q) ||
          '${n['action_url'] ?? ''}'.toLowerCase().contains(q) ||
          '${n['category'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    final filteredBroadcasts = _notifications.where((n) {
      final q = _search.trim().toLowerCase();
      if (q.isEmpty) return true;
      return '${n['title'] ?? ''}'.toLowerCase().contains(q) ||
          '${n['message'] ?? ''}'.toLowerCase().contains(q) ||
          '${n['action_url'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: PlatformPageHeader(
              eyebrow: 'Platform Communications',
              title: 'Alerts Inbox & Platform Broadcasts',
              subtitle: 'Open actionable alerts directly to target screens, or compose platform-wide multi-channel broadcasts.',
              icon: Icons.notifications_active_rounded,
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
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      hintText: 'Search alerts, broadcasts or categories...',
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                DropdownButton<String>(
                  value: _statusFilter,
                  items: const ['All', 'Unread', 'Read']
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _statusFilter = v ?? 'All'),
                ),
                if (_search.isNotEmpty || _statusFilter != 'All') ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() {
                        _search = '';
                        _statusFilter = 'All';
                      });
                    },
                    icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                    label: const Text('Reset Filters'),
                  ),
                ],
              ],
            ),
          ),
          TabBar(
            controller: _tabCtrl,
            tabs: [
              Tab(text: 'My Alerts Inbox (${filteredInbox.length})'),
              Tab(text: 'Broadcasts & Templates (${filteredBroadcasts.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (filteredInbox.isEmpty)
                      const PlatformSectionCard(
                        title: 'My Alerts Inbox',
                        child: Text('No alerts match your active filters.'),
                      )
                    else
                      ...filteredInbox.map((n) {
                        final isUnread = n['is_read'] != true;
                        final targetSlug = NotificationDeepLinkResolver.resolveFromMap(
                          n,
                          portalPrefix: '/platform',
                        );
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: isUnread
                                  ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.45)
                                  : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                            ),
                          ),
                          child: ListTile(
                            onTap: () => _openInboxItem(n),
                            leading: Icon(
                              isUnread ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
                              color: isUnread ? Theme.of(context).colorScheme.primary : Colors.grey,
                            ),
                            title: Text('${n['title'] ?? 'Alert'}', style: TextStyle(fontWeight: isUnread ? FontWeight.w800 : FontWeight.w600)),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${n['message'] ?? ''}\nCategory: ${n['category'] ?? 'System'}'),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'Slug: $targetSlug',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: Theme.of(context).colorScheme.primary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    InkWell(
                                      onTap: () {
                                        Clipboard.setData(ClipboardData(text: targetSlug));
                                        showPlatformToast(context, 'Copied slug: $targetSlug');
                                      },
                                      child: const Icon(Icons.copy_rounded, size: 14, color: Colors.grey),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            trailing: FilledButton.tonalIcon(
                              onPressed: () => _openInboxItem(n),
                              icon: const Icon(Icons.open_in_new_rounded, size: 14),
                              label: const Text('Open Screen'),
                            ),
                          ),
                        );
                      }),
                  ],
                ),
                ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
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
                      title: 'Dispatched Notifications (${filteredBroadcasts.length})',
                      child: filteredBroadcasts.isEmpty
                          ? const Text('No platform broadcasts match your filter.')
                          : Column(
                              children: filteredBroadcasts.map((n) {
                                final slug = NotificationDeepLinkResolver.resolveFromMap(
                                  n,
                                  portalPrefix: '/platform',
                                );
                                return ListTile(
                                  title: Text('${n['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text('${n['message']}\nSlug: $slug • Scope: ${n['target_scope']} • Delivered: ${n['delivered_count'] ?? 0} • Failed: ${n['failed_count'] ?? 0}'),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PlatformStatusBadge('${n['severity']}'),
                                      const SizedBox(width: 8),
                                      IconButton(
                                        tooltip: 'Open $slug',
                                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                                        onPressed: () => context.go(slug),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
