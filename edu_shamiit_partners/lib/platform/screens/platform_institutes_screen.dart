import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


import '../platform_providers.dart';

import 'platform_institute_detail_dialogs.dart';

class PlatformInstitutesScreen extends ConsumerStatefulWidget {
  const PlatformInstitutesScreen({super.key});

  @override
  ConsumerState<PlatformInstitutesScreen> createState() => _PlatformInstitutesScreenState();
}

class _PlatformInstitutesScreenState extends ConsumerState<PlatformInstitutesScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _institutes = [];
  int _total = 0;
  int _page = 1;
  int _pageSize = 20;
  int _gridSelectionReset = 0;
  String _search = '';
  String _statusFilter = 'All';
  String _planFilter = 'All';
  String _sortBy = 'created_at';
  String _sortDir = 'desc';
  List<String> _planOptions = ['All', 'basic', 'premium', 'enterprise'];

  @override
  void initState() {
    super.initState();
    _load();
    _loadPlans();
  }

  Future<void> _loadPlans() async {
    try {
      final res = await ApiService().get('/platform/subscriptions', useCache: false);
      final plans = (res['data']?['plans'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => '${e['code']}')
          .where((c) => c.isNotEmpty)
          .toList();
      if (mounted && plans.isNotEmpty) {
        setState(() => _planOptions = ['All', ...plans]);
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get(
        '/platform/institutes',
        query: {
          if (_search.isNotEmpty) 'search': _search,
          if (_statusFilter != 'All') 'status': _statusFilter,
          if (_planFilter != 'All') 'plan_code': _planFilter,
          'sort_by': _sortBy,
          'sort_dir': _sortDir,
          'page': _page,
          'page_size': _pageSize,
        },
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map) {
        final d = res['data'] as Map;
        setState(() {
          _institutes = (d['items'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _total = (d['total'] as num?)?.toInt() ?? _institutes.length;
          _loading = false;
        });
      }
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, 'Failed to load institutes: $e', isError: true);
    }
  }

  Future<void> _exportCsv() async {
    try {
      final csvText = await ApiService().getString('/platform/institutes/export');
      downloadFile(csvText, 'platform_institutes_directory.csv');
      if (mounted) showPlatformToast(context, 'Institutes report exported.');
    } catch (e) {
      if (mounted) showPlatformToast(context, 'Export failed: $e', isError: true);
    }
  }

  Future<void> _suspendOrReactivate(Map<String, dynamic> institute) async {
    final isSuspended = '${institute['status']}'.toLowerCase() == 'suspended';
    final reasonCtrl = TextEditingController();
    final lookups = ref.read(platformLookupsProvider).optionsFor('SUSPENSION_REASON');
    String selectedPreset = lookups.isNotEmpty ? lookups.first.label : 'Subscription Non-Payment';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text(isSuspended ? 'Reactivate Institute' : 'Suspend Institute'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${institute['name']} (${institute['institute_code'] ?? ''})'),
                  const SizedBox(height: 12),
                  if (!isSuspended && lookups.isNotEmpty) ...[
                    AppSearchableDropdownFormField<String>(
                      value: selectedPreset,
                      labelText: 'Suspension Reason Category',
                      items: lookups.map((e) => e.label).toList(),
                      onChanged: (v) {
                        if (v != null) setS(() => selectedPreset = v);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: isSuspended ? 'Reactivation Note' : 'Detailed Reason *',
                      hintText: isSuspended ? 'Payment cleared / verified' : 'Specify reason for suspension...',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: isSuspended ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                foregroundColor: Colors.white,
              ),
              child: Text(isSuspended ? 'Reactivate' : 'Suspend'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;

    final reason = isSuspended
        ? (reasonCtrl.text.trim().isEmpty ? 'Reactivated by Platform Admin' : reasonCtrl.text.trim())
        : '$selectedPreset${reasonCtrl.text.trim().isNotEmpty ? " - ${reasonCtrl.text.trim()}" : ""}';

    try {
      await ApiService().post('/platform/institutes/${institute['id']}/status', {
        'action': isSuspended ? 'reactivate' : 'suspend',
        'reason': reason,
      });
      if (mounted) showPlatformToast(context, isSuspended ? 'Institute reactivated.' : 'Institute suspended.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkStatus(List<Map<String, dynamic>> selected, String action) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: '${action == 'suspend' ? 'Suspend' : 'Activate'} ${selected.length} Institutes?',
      message: 'This will update tenant access for all selected institutes and record an audit entry.',
      confirmLabel: action == 'suspend' ? 'Suspend Selected' : 'Activate Selected',
      confirmColor: action == 'suspend' ? const Color(0xFFEF4444) : const Color(0xFF10B981),
    );
    if (!confirm) return;
    try {
      await ApiService().post('/platform/institutes/bulk-status', {
        'institute_ids': selected.map((e) => e['id']).toList(),
        'action': action,
        'reason': 'Bulk $action from Institute Directory',
      });
      if (mounted) showPlatformToast(context, 'Updated ${selected.length} institutes.');
      setState(() => _gridSelectionReset++);
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkDelete(List<Map<String, dynamic>> selected) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Archive ${selected.length} Institute(s)?',
      message: 'This will archive selected institutes, release their custom domains, and revoke active sessions. Data is preserved and recoverable anytime from the Archived filter.',
      confirmLabel: 'Archive Selected',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!confirm) return;
    try {
      await ApiService().post('/platform/institutes/bulk-delete', {
        'institute_ids': selected.map((e) => e['id']).toList(),
        'reason': 'Bulk archive from Institute Directory',
      });
      if (mounted) showPlatformToast(context, 'Archived ${selected.length} institute(s).');
      setState(() => _gridSelectionReset++);
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _deleteInstitute(Map<String, dynamic> inst) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Archive Institute?',
      message: 'Archive "${inst['name']}" and release its custom domain bindings? All records stay preserved for recovery under Status: Archived.',
      confirmLabel: 'Archive Institute',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!confirm) return;
    try {
      await ApiService().delete('/platform/institutes/${inst['id']}');
      if (mounted) showPlatformToast(context, 'Institute archived cleanly.');
      setState(() => _gridSelectionReset++);
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _restoreInstitute(Map<String, dynamic> inst) async {
    final prevDom = '${inst['archived_custom_domain'] ?? ''}'.trim();
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Restore Archived Institute?',
      message: prevDom.isNotEmpty
          ? 'Restore "${inst['name']}" from archive? Previous domain "$prevDom" will be re-bound if still unclaimed.'
          : 'Restore "${inst['name']}" from archive and reactivate access?',
      confirmLabel: 'Restore Institute',
      confirmColor: const Color(0xFF10B981),
    );
    if (!confirm) return;
    try {
      final res = await ApiService().post('/platform/institutes/${inst['id']}/restore', {});
      final skipped = res['data']?['domain_conflict_skipped'] == true;
      if (mounted) {
        showPlatformToast(
          context,
          skipped
              ? 'Institute restored without previous domain (now assigned elsewhere).'
              : 'Institute restored successfully.',
        );
      }
      setState(() => _gridSelectionReset++);
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkRestore(List<Map<String, dynamic>> selected) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Restore ${selected.length} Archived Institute(s)?',
      message: 'This will recover the selected institutes from archive and re-attach previous domains if available.',
      confirmLabel: 'Restore Selected',
      confirmColor: const Color(0xFF10B981),
    );
    if (!confirm) return;
    try {
      final res = await ApiService().post('/platform/institutes/bulk-restore', {
        'institute_ids': selected.map((e) => e['id']).toList(),
        'reason': 'Bulk restore from Institute Directory',
      });
      final cnt = res['data']?['restored_count'] ?? selected.length;
      if (mounted) showPlatformToast(context, 'Restored $cnt institute(s).');
      setState(() => _gridSelectionReset++);
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lookups = ref.watch(platformLookupsProvider);
    final statusOpts = ['All', ...lookups.optionsFor('INSTITUTE_STATUS').map((e) => e.code)];
    if (statusOpts.length == 1) {
      statusOpts.addAll(['active', 'trial', 'grace_period', 'suspended', 'inactive', 'archived']);
    } else if (!statusOpts.any((s) => s.toLowerCase() == 'archived')) {
      statusOpts.add('archived');
    }

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Tenant Ecosystem',
            title: 'Institute Directory',
            subtitle: 'Manage multi-tenant institutes, subscription states, quotas, and audited support access.',
            icon: Icons.apartment_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: () => context.go('/platform/subscriptions'),
                icon: Icons.workspace_premium_outlined,
                label: 'Subscriptions & Billing',
              ),
              PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: _exportCsv,
                icon: Icons.download_rounded,
                label: 'Export CSV',
              ),
              PlatformPageHeader.primaryButton(
                onPressed: () => context.go('/platform/institutes/register'),
                icon: Icons.add_business_rounded,
                label: 'Register Institute',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: CommonGrid<Map<String, dynamic>>(
              title: 'Registered Institutes',
              items: _institutes,
              itemKey: (s) => '${s['id'] ?? s['institute_code']}',
              selectionResetVersion: _gridSelectionReset,
              loading: _loading,
              enableSelection: true,
              onRowTap: (s) => context.go('/platform/institutes/${s['id']}'),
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
                  });
                  _load();
                }
              },
              extraCommandFilters: [
                SizedBox(
                  width: 210,
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search name, code, email...',
                      prefixIcon: Icon(Icons.search, size: 16),
                      isDense: true,
                    ),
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
                  width: 150,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: statusOpts,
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
                SizedBox(
                  width: 150,
                  child: AppSearchableDropdown<String>(
                    value: _planOptions.contains(_planFilter) ? _planFilter : 'All',
                    label: 'Plan',
                    items: _planOptions,
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _planFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
              ],
              bulkActions: (ctx, selected) {
                final hasArchived = selected.any((s) => s['is_archived'] == true || '${s['status']}'.toLowerCase() == 'archived');
                if (hasArchived || _statusFilter.toLowerCase() == 'archived') {
                  return [
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _bulkRestore(selected),
                      icon: Icons.restore_from_trash_rounded,
                      label: 'Restore (${selected.length})',
                      color: const Color(0xFF10B981),
                    ),
                  ];
                }
                return [
                  PlatformPageHeader.secondaryButton(
                    context: ctx,
                    onPressed: () => _bulkStatus(selected, 'activate'),
                    icon: Icons.check_circle_outline,
                    label: 'Activate (${selected.length})',
                  ),
                  PlatformPageHeader.secondaryButton(
                    context: ctx,
                    onPressed: () => _bulkStatus(selected, 'suspend'),
                    icon: Icons.pause_circle_outline,
                    label: 'Suspend (${selected.length})',
                  ),
                  PlatformPageHeader.primaryButton(
                    onPressed: () => _bulkDelete(selected),
                    icon: Icons.archive_outlined,
                    label: 'Archive (${selected.length})',
                    color: const Color(0xFFEF4444),
                  ),
                ];
              },
              columns: [
                CommonGridColumn(
                  label: 'Institute',
                  width: 230,
                  sortKey: 'name',
                  cellBuilder: (s) => InkWell(
                    onTap: () => context.go('/platform/institutes/${s['id']}'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('${s['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
                        Text('${s['institute_code'] ?? ''} • ${s['board'] ?? 'CBSE'}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                ),
                CommonGridColumn(
                  label: 'Status',
                  width: 130,
                  sortKey: 'status',
                  cellBuilder: (s) => PlatformStatusBadge('${s['status'] ?? 'active'}'),
                ),
                CommonGridColumn(
                  label: 'Plan & Billing',
                  width: 165,
                  cellBuilder: (s) => InkWell(
                    onTap: () => context.go('/platform/billing?institute_id=${s['id']}'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        '${s['plan_name'] ?? s['plan_code'] ?? 'Premium'} →',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary),
                      ),
                    ),
                  ),
                ),
                CommonGridColumn(
                  label: 'Students',
                  width: 100,
                  sortKey: 'students_count',
                  cellBuilder: (s) => Text('${s['students_count'] ?? 0} / ${s['max_students'] ?? 500}'),
                ),
                CommonGridColumn(
                  label: 'Teachers',
                  width: 90,
                  cellBuilder: (s) => Text('${s['teachers_count'] ?? 0}'),
                ),
                CommonGridColumn(
                  label: 'Primary Admin',
                  width: 200,
                  cellBuilder: (s) => Text('${s['owner_email'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                CommonGridColumn(
                  label: 'Actions',
                  width: 280,
                  cellBuilder: (s) {
                    final isArchived = s['is_archived'] == true || '${s['status']}'.toLowerCase() == 'archived';
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Open Institute Tenant 360',
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          onPressed: () => context.go('/platform/institutes/${s['id']}'),
                        ),
                        if (isArchived)
                          IconButton(
                            tooltip: 'Restore Archived Institute',
                            icon: const Icon(Icons.restore_from_trash_rounded, size: 19, color: Color(0xFF10B981)),
                            onPressed: () => _restoreInstitute(s),
                          )
                        else ...[
                          IconButton(
                            tooltip: 'Change Subscription Plan',
                            icon: Icon(Icons.workspace_premium_outlined, size: 18, color: Theme.of(context).colorScheme.primary),
                            onPressed: () async {
                              if (await showChangeSubscriptionPlanDialog(
                                context,
                                instituteId: '${s['id']}',
                                currentPlanCode: '${s['plan_code'] ?? 'premium'}',
                                currentCycle: '${s['billing_cycle'] ?? 'yearly'}',
                              )) {
                                await _load();
                              }
                            },
                          ),
                          IconButton(
                            tooltip: 'View Billing & Invoices',
                            icon: const Icon(Icons.receipt_long_outlined, size: 18, color: Color(0xFF3B82F6)),
                            onPressed: () => context.go('/platform/billing?institute_id=${s['id']}'),
                          ),
                          IconButton(
                            tooltip: 'Start Support Session',
                            icon: const Icon(Icons.admin_panel_settings_outlined, size: 18, color: Color(0xFFF59E0B)),
                            onPressed: () => context.go('/platform/support-sessions?institute_id=${s['id']}'),
                          ),
                          IconButton(
                            tooltip: '${s['status']}'.toLowerCase() == 'suspended' ? 'Reactivate' : 'Suspend',
                            icon: Icon(
                              '${s['status']}'.toLowerCase() == 'suspended' ? Icons.play_circle_outline : Icons.pause_circle_outline,
                              size: 18,
                              color: '${s['status']}'.toLowerCase() == 'suspended' ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                            ),
                            onPressed: () => _suspendOrReactivate(s),
                          ),
                          IconButton(
                            tooltip: 'Archive Institute',
                            icon: const Icon(Icons.archive_outlined, size: 18, color: Color(0xFFEF4444)),
                            onPressed: () => _deleteInstitute(s),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ],
              mobileCardBuilder: (ctx, s) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  title: Text('${s['name']}', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
                  subtitle: Text('${s['institute_code'] ?? ''} • ${s['plan_name'] ?? ''} • ${s['students_count'] ?? 0} students'),
                  trailing: PlatformStatusBadge('${s['status'] ?? 'active'}'),
                  onTap: () => context.go('/platform/institutes/${s['id']}'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
