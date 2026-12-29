import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

import '../platform_providers.dart';


class PlatformSupportSessionsScreen extends ConsumerStatefulWidget {
  final String? preselectedInstituteId;
  final String? detailSessionId;
  const PlatformSupportSessionsScreen({
    super.key,
    this.preselectedInstituteId,
    this.detailSessionId,
  });

  @override
  ConsumerState<PlatformSupportSessionsScreen> createState() =>
      _PlatformSupportSessionsScreenState();
}

class _PlatformSupportSessionsScreenState
    extends ConsumerState<PlatformSupportSessionsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _sessions = [];
  List<Map<String, dynamic>> _permDefs = [];
  List<Map<String, dynamic>> _institutes = [];
  Map<String, dynamic>? _detail;
  String _statusFilter = 'All';
  String _sortBy = 'created_at';
  String _sortDir = 'DESC';
  int _gridResetVer = 0;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.preselectedInstituteId != null && widget.preselectedInstituteId!.isNotEmpty) {
      Future.microtask(() => _openStartDialog(initialInstituteId: widget.preselectedInstituteId));
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get(
        '/platform/support-sessions',
        query: {
          if (_statusFilter != 'All') 'status': _statusFilter,
          'sort_by': _sortBy,
          'sort_dir': _sortDir,
        },
        useCache: false,
      );
      final sRes = await ApiService().get('/platform/institutes', query: {'page_size': 100}, useCache: false);
      Map<String, dynamic>? det;
      if (widget.detailSessionId != null) {
        final dRes = await ApiService().get('/platform/support-sessions/${widget.detailSessionId}', useCache: false);
        if (dRes['success'] == true && dRes['data'] is Map) {
          det = Map<String, dynamic>.from(dRes['data'] as Map);
        }
      }
      setState(() {
        _sessions = (res['data']?['sessions'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _permDefs = (res['data']?['permission_definitions'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _institutes = (sRes['data']?['items'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _detail = det;
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _launchIntoErp(Map<String, dynamic> session) async {
    try {
      final res = await ApiService().get('/platform/support-sessions/${session['id']}/validate', useCache: false);
      if (res['success'] != true || res['data'] is! Map) {
        if (mounted) showPlatformToast(context, 'Session cannot be activated.', isError: true);
        return;
      }
      final vData = Map<String, dynamic>.from(res['data'] as Map);
      // Ensure auth_token is set for ERP API calls using the platform actor's JWT (preserving actual actor identity!)
      final prefs = await SharedPreferences.getInstance();
      final pToken = prefs.getString('platform_auth_token');
      if (pToken != null) {
        await prefs.setString('auth_token', pToken);
      }
      await ref.read(supportSessionProvider.notifier).activateSession({
        ...session,
        ...vData,
      });
      if (mounted) {
        final instituteId = session['institute_id']?.toString();
        final matchedInstitute = _institutes.firstWhere(
          (s) => s['id']?.toString() == instituteId,
          orElse: () => const <String, dynamic>{},
        );
        final customDomain = (matchedInstitute['custom_domain'] ?? vData['institute_domain'] ?? '').toString().trim();
        final portalHint = customDomain.isNotEmpty ? 'https://$customDomain' : 'the institute portal';
        showPlatformToast(
          context,
          'Support session verified (${session['session_code'] ?? session['id']}). Open $portalHint to inspect tenant diagnostics.',
        );
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, 'Session validation failed: $e', isError: true);
    }
  }

  Future<void> _openStartDialog({String? initialInstituteId}) async {
    if (_institutes.isEmpty) {
      await _load();
    }
    if (_institutes.isEmpty) return;

    String instituteId = initialInstituteId ?? _institutes.first['id'].toString();
    final lookups = ref.read(platformLookupsProvider).optionsFor('SUPPORT_REASON');
    String presetReason = lookups.isNotEmpty ? lookups.first.label : 'Investigating Institute Support Ticket';
    final reasonCtrl = TextEditingController();
    int duration = 30;
    final selectedPerms = <String>{'institute.profile.read', 'students.read'};

    if (!mounted) return;
    final created = await showDialog<Map<String, dynamic>?>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
          title: const Text('Start Controlled Institute Support Session'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Zero password impersonation: your actual Platform identity is preserved and every ERP action is audited.',
                    style: TextStyle(fontSize: 12, color: Color(0xFFF59E0B), fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String>(
                    value: _institutes.any((s) => s['id'].toString() == instituteId) ? instituteId : _institutes.first['id'].toString(),
                    labelText: 'Target Institute *',
                    items: _institutes.map((s) => s['id'].toString()).toList(),
                    itemLabel: (id) {
                      final m = _institutes.firstWhere((s) => s['id'].toString() == id, orElse: () => {});
                      return '${m['name'] ?? ''} (${m['institute_code'] ?? ''})';
                    },
                    onChanged: (v) {
                      if (v != null) setS(() => instituteId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  if (lookups.isNotEmpty) ...[
                    AppSearchableDropdownFormField<String>(
                      value: presetReason,
                      labelText: 'Support Reason Category *',
                      items: lookups.map((e) => e.label).toList(),
                      onChanged: (v) {
                        if (v != null) setS(() => presetReason = v);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Detailed Ticket / Troubleshooting Reason *',
                      hintText: 'e.g. Investigating fee receipt discrepancy on TKT-2026-1042',
                    ),
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<int>(
                    value: duration,
                    labelText: 'Session Expiry Duration',
                    items: const [15, 30, 60, 120],
                    itemLabel: (m) => '$m Minutes',
                    onChanged: (v) {
                      if (v != null) setS(() => duration = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Requested Support Scopes:', style: TextStyle(fontWeight: FontWeight.w700)),
                  ..._permDefs.map((pd) {
                    final k = pd['permission_key'].toString();
                    final isSens = pd['is_sensitive'] == true;
                    return CheckboxListTile(
                      dense: true,
                      value: selectedPerms.contains(k),
                      onChanged: (v) => setS(() => v == true ? selectedPerms.add(k) : selectedPerms.remove(k)),
                      title: Row(
                        children: [
                          Text('${pd['label']}'),
                          if (isSens) ...[
                            const SizedBox(width: 6),
                            const PlatformStatusBadge('REQUIRES APPROVAL'),
                          ],
                        ],
                      ),
                      subtitle: Text('$k • ${pd['description'] ?? ''}'),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final fullReason = '$presetReason${reasonCtrl.text.trim().isNotEmpty ? ': ${reasonCtrl.text.trim()}' : ''}';
                if (fullReason.length < 10) {
                  showPlatformToast(ctx, 'Enter a reason of at least 10 characters.', isError: true);
                  return;
                }
                try {
                  final res = await ApiService().post('/platform/support-sessions', {
                    'institute_id': instituteId,
                    'reason': fullReason,
                    'permission_keys': selectedPerms.toList(),
                    'duration_minutes': duration,
                  });
                  if (ctx.mounted) Navigator.pop(ctx, res['data'] as Map<String, dynamic>?);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Create Support Session'),
            ),
          ],
        ),
      ),
    );

    if (created != null) {
      if (created['status'] == 'active') {
        if (mounted) showPlatformToast(context, 'Support session active. Launching Institute ERP...');
        await _launchIntoErp(created);
      } else {
        if (mounted) showPlatformToast(context, 'Sensitive access requested — awaiting approval.');
        _load();
      }
    }
  }

  Future<void> _decide(String id, String decision) async {
    try {
      await ApiService().post('/platform/support-sessions/$id/decide', {'decision': decision});
      if (mounted) showPlatformToast(context, 'Session ${decision}d.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _endOrRevoke(String id, bool revoke) async {
    try {
      await ApiService().post('/platform/support-sessions/$id/${revoke ? 'revoke' : 'end'}', {'reason': 'Terminated from Support Console'});
      if (mounted) showPlatformToast(context, revoke ? 'Session revoked.' : 'Session ended.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _bulkSessionsAction(
    List<Map<String, dynamic>> selected,
    String action,
  ) async {
    if (selected.isEmpty) return;
    final ok = await showPlatformConfirmDialog(
      context,
      title: '${action.toUpperCase()} ${selected.length} Support Session(s)?',
      message: 'Apply "$action" to all selected support access sessions?',
      confirmLabel: 'Confirm',
      confirmColor: (action == 'reject' || action == 'revoke')
          ? const Color(0xFFEF4444)
          : Theme.of(context).colorScheme.primary,
    );
    if (!ok) return;
    try {
      await ApiService().post('/platform/support-sessions/bulk-action', {
        'session_ids': selected.map((s) => s['id']).toList(),
        'action': action,
      });
      if (mounted) {
        setState(() => _gridResetVer++);
        showPlatformToast(context, 'Updated ${selected.length} session(s).');
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_detail != null && widget.detailSessionId != null) {
      final sess = Map<String, dynamic>.from(_detail!['session'] as Map? ?? {});
      final perms = (_detail!['permissions'] as List<dynamic>? ?? []).whereType<Map>().toList();
      final events = (_detail!['events'] as List<dynamic>? ?? []).whereType<Map>().toList();
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            PlatformPageHeader(
              eyebrow: 'Support Session Detail • ${sess['session_code']}',
              title: '${sess['institute_name']} Support Audit',
              subtitle: 'Actor: ${sess['actor_name']} (${sess['actor_email']}) • Reason: ${sess['reason']}',
              icon: Icons.admin_panel_settings_rounded,
              actions: [
                ShamiitRouteLink(
                  route: '/platform/support-sessions',
                  onTapOverride: () => context.go('/platform/support-sessions'),
                  child: PlatformPageHeader.secondaryButton(
                    context: context,
                    onPressed: () => context.go('/platform/support-sessions'),
                    icon: Icons.arrow_back,
                    label: 'All Sessions',
                  ),
                ),
                if (sess['status'] == 'active')
                  PlatformPageHeader.primaryButton(
                    onPressed: () => _launchIntoErp(sess),
                    icon: Icons.open_in_new,
                    label: 'Enter Institute ERP',
                  ),
              ],
            ),
            const SizedBox(height: 16),
            PlatformSectionCard(
              title: 'Granted Support Scopes',
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: perms.map((p) => Chip(label: Text('${p['permission_key']}'))).toList(),
              ),
            ),
            const SizedBox(height: 16),
            PlatformSectionCard(
              title: 'Recorded Actions Inside Support Session (${events.length})',
              child: events.isEmpty
                  ? const Text('No API events recorded in this session yet.')
                  : Column(
                      children: events.map((e) => ListTile(
                        dense: true,
                        leading: PlatformStatusBadge('${e['http_method']}'),
                        title: Text('${e['endpoint_path']}'),
                        subtitle: Text('${e['action']} • Status ${e['status_code']} • ${e['created_at']}'),
                      )).toList(),
                    ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Zero-Impersonation Troubleshooting',
            title: 'Controlled Institute Support Sessions',
            subtitle: 'Time-bound, permission-scoped, approval-gated support access into any institute ERP.',
            icon: Icons.admin_panel_settings_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              if (ref.watch(platformAuthProvider).canCreate('platform.support.screen.main') ||
                  ref.watch(platformAuthProvider).canUpdate('platform.support.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed: () => _openStartDialog(),
                  icon: Icons.play_circle_outline_rounded,
                  label: 'New Support Session',
                ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: CommonGrid<Map<String, dynamic>>(
              title: 'Support Sessions',
              items: _sessions,
              itemKey: (s) => '${s['id'] ?? s['session_code']}',
              enableSelection: ref.watch(platformAuthProvider).canUpdate('platform.support.screen.main'),
              selectionResetVersion: _gridResetVer,
              loading: _loading,
              onRefresh: _load,
              bulkActions: (bCtx, selected) => [
                PlatformPageHeader.secondaryButton(
                  context: bCtx,
                  onPressed: () => _bulkSessionsAction(selected, 'approve'),
                  icon: Icons.check_circle_outline,
                  label: 'Approve (${selected.length})',
                ),
                PlatformPageHeader.secondaryButton(
                  context: bCtx,
                  onPressed: () => _bulkSessionsAction(selected, 'end'),
                  icon: Icons.stop_circle_outlined,
                  label: 'End',
                ),
                PlatformPageHeader.primaryButton(
                  onPressed: () => _bulkSessionsAction(selected, 'revoke'),
                  icon: Icons.block,
                  label: 'Revoke (${selected.length})',
                  color: const Color(0xFFEF4444),
                ),
              ],
              onSortChanged: (colIdx, sortKey, asc) {
                if (sortKey != null) {
                  setState(() {
                    _sortBy = sortKey;
                    _sortDir = asc ? 'ASC' : 'DESC';
                  });
                  _load();
                }
              },
              extraCommandFilters: [
                SizedBox(
                  width: 170,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: SystemLookupService.instance.cachedCodes(
                      'SUPPORT_SESSION_STATUS',
                      includeAll: true,
                      allValue: 'All',
                      platformMode: true,
                      fallback: const ['active', 'pending_approval', 'ended', 'expired', 'revoked'],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _statusFilter = v);
                        _load();
                      }
                    },
                  ),
                ),
              ],
              columns: [
                CommonGridColumn(label: 'Code', sortKey: 'session_code', width: 120, cellBuilder: (s) => Text('${s['session_code']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                CommonGridColumn(label: 'Institute', sortKey: 'institute_name', width: 200, cellBuilder: (s) => Text('${s['institute_name']}')),
                CommonGridColumn(label: 'Actor', sortKey: 'actor_name', width: 180, cellBuilder: (s) => Text('${s['actor_name']}')),
                CommonGridColumn(label: 'Reason', sortKey: 'reason', width: 220, cellBuilder: (s) => Text('${s['reason']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                CommonGridColumn(label: 'Status', sortKey: 'status', width: 140, cellBuilder: (s) => PlatformStatusBadge('${s['status']}')),
                CommonGridColumn(label: 'Events', sortKey: 'events_count', width: 80, cellBuilder: (s) => Text('${s['events_count'] ?? 0}')),
                CommonGridColumn(
                  label: 'Actions',
                  width: 240,
                  cellBuilder: (s) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ShamiitRouteLink(
                        route: '/platform/support-sessions/${s['id']}',
                        onTapOverride: () => context.go('/platform/support-sessions/${s['id']}'),
                        child: IconButton(
                          tooltip: 'View Session Detail & Events',
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          onPressed: () => context.go('/platform/support-sessions/${s['id']}'),
                        ),
                      ),
                      if (s['status'] == 'active') ...[
                        if (ref.watch(platformAuthProvider).canUpdate('platform.support.screen.main')) ...[
                          TextButton(
                            onPressed: () => _launchIntoErp(s),
                            child: const Text('Enter ERP'),
                          ),
                          IconButton(
                            tooltip: 'Revoke Immediately',
                            icon: const Icon(Icons.block, size: 18, color: Color(0xFFEF4444)),
                            onPressed: () => _endOrRevoke('${s['id']}', true),
                          ),
                        ],
                      ],
                      if (s['status'] == 'pending_approval' &&
                          ref.watch(platformAuthProvider).canUpdate('platform.support.screen.main')) ...[
                        IconButton(
                          tooltip: 'Approve',
                          icon: const Icon(Icons.check_circle, size: 18, color: Color(0xFF10B981)),
                          onPressed: () => _decide('${s['id']}', 'approve'),
                        ),
                        IconButton(
                          tooltip: 'Reject',
                          icon: const Icon(Icons.cancel, size: 18, color: Color(0xFFEF4444)),
                          onPressed: () => _decide('${s['id']}', 'reject'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              mobileCardBuilder: (ctx, s) => Card(
                child: ListTile(
                  title: Text('${s['session_code']} • ${s['institute_name']}'),
                  subtitle: Text('${s['actor_name']} • ${s['reason']}'),
                  trailing: PlatformStatusBadge('${s['status']}'),
                  onTap: () => context.go('/platform/support-sessions/${s['id']}'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
