import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';




class PlatformAuditLogsScreen extends ConsumerStatefulWidget {
  const PlatformAuditLogsScreen({super.key});

  @override
  ConsumerState<PlatformAuditLogsScreen> createState() =>
      _PlatformAuditLogsScreenState();
}

class _PlatformAuditLogsScreenState
    extends ConsumerState<PlatformAuditLogsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _logs = [];
  int _total = 0;
  int _page = 1;
  int _pageSize = 25;
  String _search = '';
  String _statusFilter = 'All';
  String _actorTypeFilter = 'All';
  String _sortBy = 'created_at';
  String _sortDir = 'desc';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get(
        '/platform/audit-logs',
        query: {
          if (_search.isNotEmpty) 'search': _search,
          if (_statusFilter != 'All') 'status': _statusFilter,
          if (_actorTypeFilter != 'All') 'actor_type': _actorTypeFilter,
          'page': _page,
          'page_size': _pageSize,
          'sort_by': _sortBy,
          'sort_dir': _sortDir,
        },
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map) {
        final d = res['data'] as Map;
        setState(() {
          _logs = (d['items'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          _total = (d['total'] as num?)?.toInt() ?? _logs.length;
          _loading = false;
        });
      }
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _exportCsv() async {
    try {
      final csv = await ApiService().getString('/platform/audit-logs/export');
      downloadFile(csv, 'platform_audit_logs.csv');
      if (mounted) showPlatformToast(context, 'Audit logs exported.');
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  void _showLogDetail(Map<String, dynamic> log) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
        title: Text('${log['action']}'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(log),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Immutable Governance Ledger',
            title: 'Platform Audit Logs',
            subtitle: 'Append-only audit trail protected by database triggers against modification or deletion.',
            icon: Icons.policy_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: _exportCsv,
                icon: Icons.download_rounded,
                label: 'Export CSV',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: CommonGrid<Map<String, dynamic>>(
              title: 'Audit Events',
              items: _logs,
              loading: _loading,
              totalItemsOverride: _total,
              currentPageOverride: _page - 1,
              pageSizeOverride: _pageSize,
              onRefresh: _load,
              onPageChanged: (p) {
                setState(() => _page = p + 1);
                _load();
              },
              onPageSizeChanged: (ps) {
                setState(() {
                  _pageSize = ps;
                  _page = 1;
                });
                _load();
              },
              onSortChanged: (colIdx, sortKey, asc) {
                if (sortKey != null) {
                  setState(() {
                    _sortBy = sortKey;
                    _sortDir = asc ? 'asc' : 'desc';
                    _page = 1;
                  });
                  _load();
                }
              },
              extraCommandFilters: [
                SizedBox(
                  width: 210,
                  child: TextField(
                    decoration: const InputDecoration(hintText: 'Search actor, action, correlation...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                    onSubmitted: (v) {
                      setState(() {
                        _search = v.trim();
                        _page = 1;
                      });
                      _load();
                    },
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: AppSearchableDropdown<String>(
                    value: _actorTypeFilter,
                    label: 'Actor Type',
                    items: ref.watch(platformLookupsProvider).codesFor(
                      'AUDIT_ACTOR_TYPE',
                      includeAll: true,
                      allValue: 'All',
                      fallback: const ['platform_user', 'institute_user', 'system', 'webhook'],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _actorTypeFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 130,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: ref.watch(platformLookupsProvider).codesFor(
                      'AUDIT_STATUS',
                      includeAll: true,
                      allValue: 'All',
                      fallback: const ['success', 'failed', 'denied'],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _statusFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
              ],
              columns: [
                CommonGridColumn(label: 'Timestamp', sortKey: 'created_at', width: 170, cellBuilder: (l) => Text('${l['created_at']}'.replaceAll('T', ' ').split('.').first)),
                CommonGridColumn(label: 'Actor', sortKey: 'actor_email', width: 200, cellBuilder: (l) => Text('${l['actor_email'] ?? l['actor_type']}')),
                CommonGridColumn(label: 'Action', sortKey: 'action', width: 210, cellBuilder: (l) => Text('${l['action']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                CommonGridColumn(label: 'Resource', sortKey: 'resource', width: 160, cellBuilder: (l) => Text('${l['resource']}')),
                CommonGridColumn(label: 'Institute', sortKey: 'target_institute_name', width: 170, cellBuilder: (l) => Text('${l['target_institute_name'] ?? '-'}')),
                CommonGridColumn(label: 'Status', sortKey: 'status', width: 110, cellBuilder: (l) => PlatformStatusBadge('${l['status']}')),
                CommonGridColumn(
                  label: 'Inspect',
                  width: 80,
                  cellBuilder: (l) => IconButton(icon: const Icon(Icons.code, size: 18), onPressed: () => _showLogDetail(l)),
                ),
              ],
              mobileCardBuilder: (ctx, l) => Card(
                child: ListTile(
                  title: Text('${l['action']}'),
                  subtitle: Text('${l['actor_email'] ?? ''} • ${l['resource']}'),
                  trailing: PlatformStatusBadge('${l['status']}'),
                  onTap: () => _showLogDetail(l),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
