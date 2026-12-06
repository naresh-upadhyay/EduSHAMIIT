import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/widgets/azure_grid.dart';
import '../platform_providers.dart';
import '../platform_widgets.dart';

class PlatformTicketsScreen extends ConsumerStatefulWidget {
  const PlatformTicketsScreen({super.key});

  @override
  ConsumerState<PlatformTicketsScreen> createState() => _PlatformTicketsScreenState();
}

class _PlatformTicketsScreenState extends ConsumerState<PlatformTicketsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _tickets = [];
  String _statusFilter = 'All';
  String _priorityFilter = 'All';
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get(
        '/platform/tickets',
        query: {
          if (_statusFilter != 'All') 'status': _statusFilter,
          if (_priorityFilter != 'All') 'priority': _priorityFilter,
          if (_search.isNotEmpty) 'search': _search,
        },
        useCache: false,
      );
      setState(() {
        _tickets = (res['data']?['tickets'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _openTicketDetail(Map<String, dynamic> tkt) async {
    Map<String, dynamic>? detail;
    try {
      final res = await ApiService().get('/platform/tickets/${tkt['id']}', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        detail = Map<String, dynamic>.from(res['data'] as Map);
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
      return;
    }
    if (detail == null || !mounted) return;

    final replyCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String status = '${detail['ticket']['status']}';
    String priority = '${detail['ticket']['priority']}';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final msgs = (detail!['messages'] as List<dynamic>? ?? []).whereType<Map>().toList();
          final notes = (detail!['internal_notes'] as List<dynamic>? ?? []).whereType<Map>().toList();
          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(maxWidth: 620),
            title: Text('${tkt['ticket_code']} • ${tkt['subject']}'),
            content: SizedBox(
              width: 620,
              height: (MediaQuery.sizeOf(ctx).height -
                      MediaQuery.viewInsetsOf(ctx).bottom -
                      180)
                  .clamp(200.0, 480.0),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: AppSearchableDropdownFormField<String>(
                            value: status,
                            labelText: 'Status',
                            items: const ['Open', 'In Progress', 'Pending User', 'Escalated', 'Resolved', 'Closed'],
                            onChanged: (v) async {
                              if (v == null) return;
                              setS(() => status = v);
                              await ApiService().put('/platform/tickets/${tkt['id']}', {'status': v});
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: AppSearchableDropdownFormField<String>(
                            value: priority,
                            labelText: 'Priority',
                            items: const ['Low', 'Medium', 'High', 'Critical'],
                            onChanged: (v) async {
                              if (v == null) return;
                              setS(() => priority = v);
                              await ApiService().put('/platform/tickets/${tkt['id']}', {'priority': v});
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text('School-Visible Conversation:', style: TextStyle(fontWeight: FontWeight.w700)),
                    ...msgs.map((m) => ListTile(
                      dense: true,
                      title: Text('${m['sender_name']}: ${m['message']}'),
                      subtitle: Text('${m['created_at']}'),
                    )),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: replyCtrl, decoration: const InputDecoration(labelText: 'Reply to School'))),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () async {
                            if (replyCtrl.text.trim().isEmpty) return;
                            await ApiService().post('/platform/tickets/${tkt['id']}/reply', {'message': replyCtrl.text.trim()});
                            replyCtrl.clear();
                            final fresh = await ApiService().get('/platform/tickets/${tkt['id']}', useCache: false);
                            setS(() => detail = Map<String, dynamic>.from(fresh['data'] as Map));
                          },
                          child: const Text('Send Reply'),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    const Text('Internal Platform Notes (Strictly Hidden from School):', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFF59E0B))),
                    ...notes.map((n) => ListTile(
                      dense: true,
                      title: Text('${n['author_name']}: ${n['note']}'),
                      subtitle: Text('${n['created_at']}'),
                    )),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Add Internal Platform Note'))),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            if (noteCtrl.text.trim().isEmpty) return;
                            await ApiService().post('/platform/tickets/${tkt['id']}/notes', {'note': noteCtrl.text.trim()});
                            noteCtrl.clear();
                            final fresh = await ApiService().get('/platform/tickets/${tkt['id']}', useCache: false);
                            setS(() => detail = Map<String, dynamic>.from(fresh['data'] as Map));
                          },
                          child: const Text('Add Note'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
          );
        },
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final lookups = ref.watch(platformLookupsProvider);
    final statusOpts = ['All', ...lookups.optionsFor('TICKET_STATUS').map((e) => e.code)];
    final prioOpts = ['All', ...lookups.optionsFor('TICKET_PRIORITY').map((e) => e.code)];

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Support Operations',
            title: 'Platform Support Tickets',
            subtitle: 'Cross-school support queue with SLA tracking, escalation, school replies, and private internal notes.',
            icon: Icons.support_agent_rounded,
            isLoading: _loading,
            onRefresh: _load,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: AzureGrid<Map<String, dynamic>>(
              title: 'Support Queue',
              items: _tickets,
              loading: _loading,
              onRefresh: _load,
              extraCommandFilters: [
                SizedBox(
                  width: 200,
                  child: TextField(
                    decoration: const InputDecoration(hintText: 'Search code or subject...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                    onSubmitted: (v) {
                      setState(() => _search = v.trim());
                      _load();
                    },
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: statusOpts.length > 1 ? statusOpts : ['All', 'Open', 'In Progress', 'Escalated', 'Resolved'],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _statusFilter = v);
                        _load();
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: AppSearchableDropdown<String>(
                    value: _priorityFilter,
                    label: 'Priority',
                    items: prioOpts.length > 1 ? prioOpts : ['All', 'Low', 'Medium', 'High', 'Critical'],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _priorityFilter = v);
                        _load();
                      }
                    },
                  ),
                ),
              ],
              columns: [
                AzureGridColumn(label: 'Code', width: 130, cellBuilder: (t) => Text('${t['ticket_code']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                AzureGridColumn(label: 'School', width: 190, cellBuilder: (t) => Text('${t['school_name'] ?? 'Platform'}')),
                AzureGridColumn(label: 'Subject', width: 240, cellBuilder: (t) => Text('${t['subject']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                AzureGridColumn(label: 'Category', width: 140, cellBuilder: (t) => Text('${t['category']}')),
                AzureGridColumn(label: 'Priority', width: 110, cellBuilder: (t) => PlatformStatusBadge('${t['priority']}')),
                AzureGridColumn(label: 'Status', width: 130, cellBuilder: (t) => PlatformStatusBadge('${t['status']}')),
                AzureGridColumn(
                  label: 'Actions',
                  width: 110,
                  cellBuilder: (t) => TextButton(onPressed: () => _openTicketDetail(t), child: const Text('Inspect')),
                ),
              ],
              mobileCardBuilder: (ctx, t) => Card(
                child: ListTile(
                  title: Text('${t['ticket_code']} • ${t['subject']}'),
                  subtitle: Text('${t['school_name'] ?? ''} • ${t['priority']}'),
                  trailing: PlatformStatusBadge('${t['status']}'),
                  onTap: () => _openTicketDetail(t),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
