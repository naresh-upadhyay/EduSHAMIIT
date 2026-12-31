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
  Map<String, dynamic> _summary = {};
  bool _includeArchived = false;
  int _page = 1;
  int _pageSize = 20;
  int _gridSelectionReset = 0;
  final _searchCtrl = TextEditingController();
  String _search = '';
  String _statusFilter = 'All';
  String _planFilter = 'All';
  String _sortBy = 'created_at';
  String _sortDir = 'desc';
  List<String> _planOptions = ['All'];

  @override
  void initState() {
    super.initState();
    _load();
    _loadPlans();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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
          if (_includeArchived) 'include_archived': 'true',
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
          _summary = Map<String, dynamic>.from((d['summary'] as Map?) ?? {});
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

  static const List<Map<String, String>> _lifecycleStatuses = [
    {'code': 'active', 'label': 'Active', 'desc': 'Full institute portal & custom domain access'},
    {'code': 'trial', 'label': 'Trial', 'desc': 'Active evaluation period with trial quota'},
    {'code': 'grace_period', 'label': 'Grace Period', 'desc': 'Temporary billing grace access before suspension'},
    {'code': 'suspended', 'label': 'Suspended', 'desc': 'Block logins & disable custom domain (requires reason)'},
    {'code': 'inactive', 'label': 'Inactive', 'desc': 'Pause institute access without archiving records'},
    {'code': 'archived', 'label': 'Archived', 'desc': 'Soft-delete institute & release domains (recoverable)'},
  ];

  Future<void> _changeStatusDialog(Map<String, dynamic> inst) async {
    final currentStatus = (inst['is_archived'] == true)
        ? 'archived'
        : '${inst['status'] ?? 'active'}'.toLowerCase();
    String selectedStatus = _lifecycleStatuses.any((s) => s['code'] == currentStatus)
        ? currentStatus
        : 'active';
    final reasonCtrl = TextEditingController();
    final suspPresets = ref.read(platformLookupsProvider).optionsFor('SUSPENSION_REASON');
    String selectedPreset = suspPresets.isNotEmpty ? suspPresets.first.label : 'Subscription Non-Payment';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 480),
          title: Text('Change Institute Status', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${inst['name']} (${inst['institute_code'] ?? ''})',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String>(
                    value: selectedStatus,
                    labelText: 'Target Lifecycle Status',
                    items: _lifecycleStatuses.map((e) => e['code']!).toList(),
                    itemLabel: (c) => _lifecycleStatuses.firstWhere((e) => e['code'] == c)['label']!,
                    onChanged: (v) {
                      if (v != null) setS(() => selectedStatus = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _lifecycleStatuses.firstWhere((e) => e['code'] == selectedStatus, orElse: () => {'desc': ''})['desc'] ?? '',
                    style: TextStyle(
                      fontSize: 12,
                      color: (selectedStatus == 'archived' || selectedStatus == 'suspended')
                          ? const Color(0xFFEF4444)
                          : const Color(0xFF64748B),
                    ),
                  ),
                  if (selectedStatus == 'suspended' && suspPresets.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    AppSearchableDropdownFormField<String>(
                      value: selectedPreset,
                      labelText: 'Suspension Reason Category',
                      items: suspPresets.map((e) => e.label).toList(),
                      onChanged: (v) {
                        if (v != null) setS(() => selectedPreset = v);
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: selectedStatus == 'suspended' ? 'Audit / Suspension Reason *' : 'Audit Note / Reason',
                      hintText: selectedStatus == 'suspended'
                          ? 'Specify mandatory reason for suspension...'
                          : 'Reason for status transition',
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
                backgroundColor: (selectedStatus == 'archived' || selectedStatus == 'suspended')
                    ? const Color(0xFFEF4444)
                    : Theme.of(ctx).colorScheme.primary,
                foregroundColor: Colors.white,
              ),
              child: Text(selectedStatus == 'archived' ? 'Archive Institute' : 'Apply Status'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    final reason = selectedStatus == 'suspended'
        ? '$selectedPreset${reasonCtrl.text.trim().isNotEmpty ? " - ${reasonCtrl.text.trim()}" : ""}'
        : (reasonCtrl.text.trim().isEmpty ? 'Status changed to $selectedStatus' : reasonCtrl.text.trim());

    try {
      await ApiService().post('/platform/institutes/${inst['id']}/status', {
        'action': selectedStatus,
        'reason': reason,
      });
      if (mounted) {
        showPlatformToast(
          context,
          selectedStatus == 'archived'
              ? 'Institute archived cleanly & domains released.'
              : 'Institute status updated to $selectedStatus.',
        );
      }
      setState(() => _gridSelectionReset++);
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkChangeStatusDialog(List<Map<String, dynamic>> selected) async {
    String selectedStatus = 'active';
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 440),
          title: Text('Change Status (${selected.length} Institutes)', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppSearchableDropdownFormField<String>(
                value: selectedStatus,
                labelText: 'New Status for Selected',
                items: _lifecycleStatuses.map((e) => e['code']!).toList(),
                itemLabel: (c) => _lifecycleStatuses.firstWhere((e) => e['code'] == c)['label']!,
                onChanged: (v) {
                  if (v != null) setS(() => selectedStatus = v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: selectedStatus == 'suspended' ? 'Audit Reason *' : 'Audit Reason (optional)',
                  hintText: 'Reason for bulk update...',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: (selectedStatus == 'archived' || selectedStatus == 'suspended')
                    ? const Color(0xFFEF4444)
                    : Theme.of(ctx).colorScheme.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Apply Bulk Status'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    final reason = reasonCtrl.text.trim().isEmpty
        ? 'Bulk status change to $selectedStatus from Institute Directory'
        : reasonCtrl.text.trim();
    try {
      await ApiService().post('/platform/institutes/bulk-status', {
        'institute_ids': selected.map((e) => e['id']).toList(),
        'action': selectedStatus,
        'reason': reason,
      });
      if (mounted) showPlatformToast(context, 'Updated ${selected.length} institute(s) to $selectedStatus.');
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
    final statusOpts = ['All', 'all_incl_archived', ...lookups.optionsFor('INSTITUTE_STATUS').map((e) => e.code)];
    for (final st in const ['active', 'trial', 'grace_period', 'suspended', 'inactive', 'archived']) {
      if (!statusOpts.any((s) => s.toLowerCase() == st)) {
        statusOpts.add(st);
      }
    }
    final activeTotal = (_summary['active_total'] as num?)?.toInt() ?? _total;
    final archivedCount = (_summary['archived_count'] as num?)?.toInt() ?? 0;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'Tenant Ecosystem',
            title: 'Institute Directory',
            subtitle: 'Manage multi-tenant institutes, subscription states, quotas, audited support access & archived recovery.',
            icon: Icons.apartment_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              ShamiitRouteLink(
                route: '/platform/subscriptions',
                onTapOverride: () => context.go('/platform/subscriptions'),
                child: PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: () => context.go('/platform/subscriptions'),
                  icon: Icons.workspace_premium_outlined,
                  label: 'Subscriptions & Billing',
                ),
              ),
              PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: _exportCsv,
                icon: Icons.download_rounded,
                label: 'Export CSV',
              ),
              ShamiitRouteLink(
                route: '/platform/institutes/register',
                onTapOverride: () => context.go('/platform/institutes/register'),
                child: PlatformPageHeader.primaryButton(
                  onPressed: () => context.go('/platform/institutes/register'),
                  icon: Icons.add_business_rounded,
                  label: 'Register Institute',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text('Active Institutes ($activeTotal)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                selected: _statusFilter.toLowerCase() != 'archived' && !_includeArchived,
                onSelected: (_) {
                  setState(() {
                    _statusFilter = 'All';
                    _includeArchived = false;
                    _page = 1;
                  });
                  _load();
                },
              ),
              ChoiceChip(
                label: Text('Archived ($archivedCount)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                selected: _statusFilter.toLowerCase() == 'archived',
                selectedColor: const Color(0xFFD97706).withValues(alpha: 0.2),
                onSelected: (_) {
                  setState(() {
                    _statusFilter = 'archived';
                    _includeArchived = false;
                    _page = 1;
                  });
                  _load();
                },
              ),
              ChoiceChip(
                label: const Text('All (incl. Archived)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                selected: _includeArchived,
                onSelected: (_) {
                  setState(() {
                    _statusFilter = 'all_incl_archived';
                    _includeArchived = true;
                    _page = 1;
                  });
                  _load();
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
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
                    controller: _searchCtrl,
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
                  width: 170,
                  child: AppSearchableDropdown<String>(
                    value: statusOpts.contains(_statusFilter) ? _statusFilter : 'All',
                    label: 'Status',
                    items: statusOpts,
                    itemLabel: (c) => c == 'all_incl_archived' ? 'All (incl. Archived)' : (c == 'All' ? 'Active (Non-Archived)' : c),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _statusFilter = v;
                          _includeArchived = v == 'all_incl_archived';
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
                if (_search.isNotEmpty || _statusFilter != 'All' || _planFilter != 'All')
                  TextButton.icon(
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() {
                        _search = '';
                        _statusFilter = 'All';
                        _planFilter = 'All';
                        _page = 1;
                      });
                      _load();
                    },
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                    label: const Text('Clear Filters'),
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
                    onPressed: () => _bulkChangeStatusDialog(selected),
                    icon: Icons.published_with_changes_rounded,
                    label: 'Change Status (${selected.length})',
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
                  width: 180,
                  sortKey: 'name',
                  cellBuilder: (s) => ShamiitRouteLink(
                    route: '/platform/institutes/${s['id']}',
                    onTapOverride: () => context.go('/platform/institutes/${s['id']}'),
                    child: InkWell(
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
                ),
                CommonGridColumn(
                  label: 'Status',
                  width: 122,
                  sortKey: 'status',
                  cellBuilder: (s) {
                    final isArch = s['is_archived'] == true || '${s['status']}'.toLowerCase() == 'archived';
                    return Tooltip(
                      message: isArch ? 'Click to restore archived institute' : 'Click to change institute status',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => isArch ? _restoreInstitute(s) : _changeStatusDialog(s),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlatformStatusBadge('${s['status'] ?? 'active'}'),
                            if (!isArch)
                              const Padding(
                                padding: EdgeInsets.only(left: 2),
                                child: Icon(Icons.arrow_drop_down_rounded, size: 15, color: Color(0xFF64748B)),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                CommonGridColumn(
                  label: 'Plan & Billing',
                  width: 138,
                  cellBuilder: (s) => InkWell(
                    onTap: () => context.go('/platform/billing?institute_id=${s['id']}'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        '${s['plan_name'] ?? s['plan_code'] ?? 'Premium'} →',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary),
                      ),
                    ),
                  ),
                ),
                CommonGridColumn(
                  label: 'Students',
                  width: 90,
                  sortKey: 'students_count',
                  cellBuilder: (s) => Text('${s['students_count'] ?? 0} / ${s['max_students'] ?? 500}'),
                ),
                CommonGridColumn(
                  label: 'Teachers',
                  width: 72,
                  cellBuilder: (s) => Text('${s['teachers_count'] ?? 0}'),
                ),
                CommonGridColumn(
                  label: 'Primary Admin',
                  width: 134,
                  cellBuilder: (s) => Text('${s['owner_email'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                CommonGridColumn(
                  label: 'Actions',
                  width: 138,
                  cellBuilder: (s) {
                    final isArchived = s['is_archived'] == true || '${s['status']}'.toLowerCase() == 'archived';
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Open Institute Tenant 360',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          icon: const Icon(Icons.visibility_outlined, size: 17),
                          onPressed: () => context.go('/platform/institutes/${s['id']}'),
                        ),
                        if (isArchived)
                          IconButton(
                            tooltip: 'Restore Archived Institute',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            icon: const Icon(Icons.restore_from_trash_rounded, size: 18, color: Color(0xFF10B981)),
                            onPressed: () => _restoreInstitute(s),
                          )
                        else ...[
                          IconButton(
                            tooltip: 'Change Institute Status',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            icon: const Icon(Icons.published_with_changes_rounded, size: 17, color: Color(0xFF3B82F6)),
                            onPressed: () => _changeStatusDialog(s),
                          ),
                          IconButton(
                            tooltip: 'Archive Institute',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            icon: const Icon(Icons.archive_outlined, size: 17, color: Color(0xFFEF4444)),
                            onPressed: () => _deleteInstitute(s),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'More Actions',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            icon: const Icon(Icons.more_vert_rounded, size: 17),
                            onSelected: (choice) async {
                              if (choice == 'status') {
                                await _changeStatusDialog(s);
                              } else if (choice == 'plan') {
                                if (await showChangeSubscriptionPlanDialog(
                                  context,
                                  instituteId: '${s['id']}',
                                  currentPlanCode: '${s['plan_code'] ?? 'premium'}',
                                  currentCycle: '${s['billing_cycle'] ?? 'yearly'}',
                                )) {
                                  await _load();
                                }
                              } else if (choice == 'billing') {
                                if (mounted) context.go('/platform/billing?institute_id=${s['id']}');
                              } else if (choice == 'support') {
                                if (mounted) context.go('/platform/support-sessions?institute_id=${s['id']}');
                              } else if (choice == 'archive') {
                                await _deleteInstitute(s);
                              }
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(value: 'status', child: Row(children: [Icon(Icons.published_with_changes_rounded, size: 16, color: Color(0xFF3B82F6)), SizedBox(width: 8), Text('Change Status')])),
                              PopupMenuItem(value: 'plan', child: Row(children: [Icon(Icons.workspace_premium_outlined, size: 16, color: Theme.of(ctx).colorScheme.primary), const SizedBox(width: 8), const Text('Change Plan')])),
                              const PopupMenuItem(value: 'billing', child: Row(children: [Icon(Icons.receipt_long_outlined, size: 16, color: Color(0xFF3B82F6)), SizedBox(width: 8), Text('View Billing & Invoices')])),
                              const PopupMenuItem(value: 'support', child: Row(children: [Icon(Icons.admin_panel_settings_outlined, size: 16, color: Color(0xFFF59E0B)), SizedBox(width: 8), Text('Start Support Session')])),
                              const PopupMenuItem(value: 'archive', child: Row(children: [Icon(Icons.archive_outlined, size: 16, color: Color(0xFFEF4444)), SizedBox(width: 8), Text('Archive Institute', style: TextStyle(color: Color(0xFFEF4444)))])),
                            ],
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
