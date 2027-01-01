import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';

/// Unified "My Approvals" Operational Inbox pooling pending decisions across
/// Support Sessions, Module Requests, DPDP Erasure Requests, HR Leave,
/// Finance Vouchers, HR Policies, Work Item Reviews, and Notices.
class PlatformApprovalsScreen extends ConsumerStatefulWidget {
  const PlatformApprovalsScreen({super.key});

  @override
  ConsumerState<PlatformApprovalsScreen> createState() =>
      _PlatformApprovalsScreenState();
}

class _PlatformApprovalsScreenState
    extends ConsumerState<PlatformApprovalsScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _isGridView = false;
  String? _error;
  String _selectedDomain = 'All';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().get(
        '/platform/approvals/pending',
        useCache: false,
      );
      if (!mounted) return;
      final d = res['data'];
      setState(() {
        _data = d is Map ? Map<String, dynamic>.from(d) : {};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> _listFor(String key) {
    final raw = _data[key];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  String _domainLabelOf(Map<String, dynamic> item) {
    final explicit = '${item['domain_label'] ?? item['_domain'] ?? ''}'.trim();
    if (explicit.isNotEmpty) return explicit;
    switch ('${item['domain'] ?? ''}') {
      case 'support_session':
        return 'Support Access';
      case 'module_request':
        return 'Module Request';
      case 'dpdp_deletion':
        return 'DPDP Erasure';
      case 'leave_application':
        return 'Leave Approval';
      case 'finance_voucher':
        return 'Voucher Approval';
      case 'hr_policy':
        return 'HR Policy';
      case 'work_review':
        return 'Work Review';
      case 'notice_approval':
        return 'Notice Approval';
      case 'document_approval':
        return 'Document Approval';
      case 'space_booking':
        return 'Space Booking';
      case 'schedule_approval':
        return 'Schedule Approval';
      case 'xp_transaction':
        return 'XP Approval';
      case 'xp_goal_milestone':
        return 'Goal Milestone';
      case 'xp_reward_redemption':
        return 'XP Reward Redemption';
      case 'xp_appeal':
        return 'XP Appeal';
      case 'institute_onboarding':
        return 'Institute Onboarding';
      default:
        return 'Approval';
    }
  }

  String _inspectRouteFor(Map<String, dynamic> item) {
    var raw = '${item['action_url'] ?? item['_route'] ?? ''}'.trim();
    if (raw == '/platform/announcements' &&
        '${item['id'] ?? ''}'.trim().isNotEmpty) {
      raw = '/platform/announcements?notice_id=${item['id']}';
    }
    if ('${item['domain'] ?? ''}' == 'institute_onboarding' &&
        (raw.isEmpty || raw == '/platform/institutes') &&
        '${item['id'] ?? ''}'.trim().isNotEmpty) {
      raw = '/platform/institutes/${item['id']}';
    }
    if (raw.isEmpty ||
        raw == '/platform/dashboard' ||
        raw == '/admin/dashboard') {
      return '';
    }
    return raw;
  }

  List<Map<String, dynamic>> _allItems() {
    final explicitItems = _listFor('items');
    if (explicitItems.isNotEmpty) {
      return explicitItems
          .map((item) => {
                ...item,
                '_domain': _domainLabelOf(item),
                '_route': _inspectRouteFor(item),
              })
          .toList();
    }
    final combined = <Map<String, dynamic>>[];
    void addAll(String key, String domainKey, String label, String route) {
      for (final item in _listFor(key)) {
        combined.add({
          ...item,
          'domain': item['domain'] ?? domainKey,
          '_domain': item['domain_label'] ?? label,
          '_route': item['action_url'] ?? route,
        });
      }
    }

    addAll('support_sessions', 'support_session', 'Support Access', '/platform/support-sessions');
    addAll('module_requests', 'module_request', 'Module Request', '/platform/modules?tab=3');
    addAll('deletion_requests', 'dpdp_deletion', 'DPDP Erasure', '/platform/data-management/deletions');
    addAll('leave_applications', 'leave_application', 'Leave Approval', '');
    addAll('vouchers', 'finance_voucher', 'Voucher Approval', '');
    addAll('hr_policies', 'hr_policy', 'HR Policy', '');
    addAll('work_items', 'work_review', 'Work Review', '/platform/work/board');
    addAll('notices', 'notice_approval', 'Notice Approval', '/platform/announcements');
    addAll('institutes', 'institute_onboarding', 'Institute Onboarding', '/platform/institutes');
    return combined;
  }

  bool _canDecide(PlatformAuthState auth) {
    return auth.canUpdate('platform.approvals.screen.main') ||
        auth.canUseFeature('platform.approvals.feature.decide') ||
        auth.isPlatformOwner;
  }

  void _inspectItem(Map<String, dynamic> item) {
    final route = _inspectRouteFor(item);
    if (route.isNotEmpty && route.startsWith('/platform/')) {
      context.go(route);
      return;
    }
    final canDecide = _canDecide(ref.read(platformAuthProvider));
    showApprovalPreviewDialog(
      context,
      item: item,
      domainLabel: _domainLabelOf(item),
      canDecide: canDecide,
      busy: _busy,
      onApprove: () => _decideItem(item, true),
      onReject: () => _decideItem(item, false),
    );
  }

  Future<bool> _dispatchDecision(
    ApiService api,
    Map<String, dynamic> item,
    bool approve,
    String? reason,
  ) async {
    final rawDomain = '${item['domain'] ?? ''}'.trim();
    final id = '${item['id'] ?? ''}'.trim();
    if (id.isEmpty) return false;
    final instId = '${item['institute_id'] ?? ''}'.trim();
    final extraHeaders = instId.isNotEmpty ? {'X-Institute-Id': instId} : null;
    final meta = item['metadata'] is Map
        ? Map<String, dynamic>.from(item['metadata'] as Map)
        : const <String, dynamic>{};

    switch (rawDomain) {
      case 'support_session':
      case 'Support Sessions':
      case 'Support Access':
        await api.post('/platform/support-sessions/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'note': reason,
        });
        return true;
      case 'module_request':
      case 'Module Requests':
      case 'Module Request':
        await api.put('/platform/modules/requests/$id', {
          'status': approve ? 'Approved' : 'Rejected',
          if (reason != null) 'rejection_reason': reason,
        });
        return true;
      case 'dpdp_deletion':
      case 'DPDP Deletions':
      case 'DPDP Erasure':
        await api.post('/platform/data-storage/deletion-requests/$id/process', {
          'action': approve ? 'approve' : 'reject',
          'legal_hold': false,
          if (reason != null) 'legal_hold_reason': reason,
        });
        return true;
      case 'finance_voucher':
      case 'Finance Vouchers':
      case 'Voucher Approval':
        await api.post(
          '/finance/vouchers/$id/decide',
          {
            if (instId.isNotEmpty) 'institute_id': instId,
            'decision': approve ? 'approve' : 'reject',
            if (reason != null) 'reason': reason,
          },
          extraHeaders: extraHeaders,
        );
        return true;
      case 'hr_policy':
      case 'HR Policies':
      case 'HR Policy':
        await api.post(
          '/hr/policies/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'rejection_reason': reason},
          extraHeaders: extraHeaders,
        );
        return true;
      case 'leave_application':
      case 'Leave Approval':
      case 'Leave Requests':
        await api.post(
          '/attendance/leave-requests/$id/action',
          {
            'action': approve ? 'APPROVE' : 'REJECT',
            'remarks': approve ? 'Approved via My Approvals inbox' : reason,
          },
          extraHeaders: extraHeaders,
        );
        return true;
      case 'work_review':
      case 'Work Reviews':
      case 'Work Review':
        final workScope = '${meta['work_scope'] ?? 'platform'}'.toLowerCase();
        if (workScope == 'institute') {
          await api.post(
            '/work-management/items/$id/transition',
            {
              'new_status': approve ? 'DONE' : 'IN_PROGRESS',
              if (reason != null) 'notes': reason,
            },
            extraHeaders: extraHeaders,
          );
        } else {
          await api.post('/v1/work/items/$id/transition', {
            'new_status': approve ? 'DONE' : 'IN_PROGRESS',
            if (reason != null) 'notes': reason,
          });
        }
        return true;
      case 'notice_approval':
      case 'Notices':
      case 'Notice Approval':
        await api.post(
          '/notices/$id/${approve ? 'approve' : 'reject'}',
          approve ? {} : {'reason': reason},
          extraHeaders: extraHeaders,
        );
        return true;
      case 'document_approval':
        await api.post(
          '/documents/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'reason': reason},
          extraHeaders: extraHeaders,
        );
        return true;
      case 'space_booking':
        await api.post(
          '/space-bookings/decision/$id',
          {
            'action': approve ? 'APPROVE' : 'REJECT',
            if (reason != null) 'comments': reason,
          },
          extraHeaders: extraHeaders,
        );
        return true;
      case 'schedule_approval':
        await api.post(
          '/schedules/$id/decision',
          {
            'decision': approve ? 'approve' : 'reject',
            if (reason != null) 'reason': reason,
          },
          extraHeaders: extraHeaders,
        );
        return true;
      case 'xp_transaction':
        await api.post(
          '/v1/xp/transactions/$id/${approve ? 'approve' : 'reject'}',
          {'comments': approve ? 'Approved via My Approvals inbox' : reason},
          extraHeaders: extraHeaders,
        );
        return true;
      case 'xp_goal_milestone':
        final goalId = '${meta['goal_id'] ?? ''}'.trim();
        if (goalId.isEmpty) return false;
        await api.post(
          '/v1/xp/goals/$goalId/milestones/$id/${approve ? 'approve' : 'reject'}',
          approve ? {} : {'reason': reason, 'comments': reason},
          extraHeaders: extraHeaders,
        );
        return true;
      case 'xp_reward_redemption':
        await api.post(
          '/v1/xp/rewards/redemptions/$id/${approve ? 'approve' : 'reject'}',
          {'comments': approve ? 'Approved via My Approvals inbox' : reason},
          extraHeaders: extraHeaders,
        );
        return true;
      case 'xp_appeal':
        await api.post(
          '/v1/xp/appeals/$id/resolve',
          {
            'decision': approve ? 'APPROVED' : 'REJECTED',
            'resolution_notes':
                approve ? 'Approved via My Approvals inbox' : reason,
          },
          extraHeaders: extraHeaders,
        );
        return true;
      case 'institute_onboarding':
        await api.post(
          '/platform/institutes/$id/${approve ? 'approve' : 'reject'}',
          approve ? {} : {'reason': reason},
        );
        return true;
      default:
        return false;
    }
  }

  Future<void> _decideItem(Map<String, dynamic> item, bool approve) async {
    final label = _domainLabelOf(item);
    final id = '${item['id'] ?? ''}'.trim();
    if (id.isEmpty) return;

    String? reason;
    if (!approve) {
      reason = await showApprovalRejectReasonDialog(
        context,
        domainLabel: label,
      );
      if (reason == null || reason.isEmpty) return;
    }

    setState(() => _busy = true);
    try {
      final api = ApiService();
      final dispatched = await _dispatchDecision(api, item, approve, reason);
      if (!dispatched) {
        if (mounted) {
          setState(() => _busy = false);
          _inspectItem(item);
        }
        return;
      }
      if (mounted) {
        showPlatformToast(
          context,
          approve ? '$label item approved.' : '$label item rejected.',
        );
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _bulkDecideItems(
    List<Map<String, dynamic>> targets,
    bool approve,
    String? reason,
  ) async {
    if (targets.isEmpty) return;
    var effectiveReason = reason?.trim();
    if (!approve && (effectiveReason == null || effectiveReason.isEmpty)) {
      effectiveReason = await showApprovalRejectReasonDialog(
        context,
        domainLabel: '${targets.length} selected items',
      );
      if (effectiveReason == null || effectiveReason.trim().isEmpty) return;
    }

    setState(() => _busy = true);
    var succeeded = 0;
    var skipped = 0;
    var failed = 0;
    try {
      final api = ApiService();
      for (final item in targets) {
        try {
          final ok = await _dispatchDecision(api, item, approve, effectiveReason);
          if (ok) {
            succeeded++;
          } else {
            skipped++;
          }
        } catch (_) {
          failed++;
        }
      }
      await _load();
      if (mounted) {
        final actionLabel = approve ? 'Approved' : 'Rejected';
        final notes = <String>[
          '$actionLabel $succeeded item${succeeded == 1 ? '' : 's'}',
          if (skipped > 0) '$skipped require manual inspection',
          if (failed > 0) '$failed failed',
        ];
        showPlatformToast(
          context,
          notes.join(' • '),
          isError: failed > 0 && succeeded == 0,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _allItems();
    final counts = <String, int>{'All': items.length};
    for (final it in items) {
      final dom = _domainLabelOf(it);
      counts[dom] = (counts[dom] ?? 0) + 1;
    }

    final filtered = items.where((it) {
      final dom = _domainLabelOf(it);
      if (_selectedDomain != 'All' && dom != _selectedDomain) return false;
      final q = _searchQuery.trim().toLowerCase();
      if (q.isEmpty) return true;
      final title =
          '${it['title'] ?? it['module_id'] ?? it['session_code'] ?? it['request_code'] ?? ''}'
              .toLowerCase();
      final sub =
          '${it['subtitle'] ?? it['reason'] ?? it['requester_email'] ?? it['requester_name'] ?? ''}'
              .toLowerCase();
      return title.contains(q) || sub.contains(q) || dom.toLowerCase().contains(q);
    }).toList();

    final canDecide = _canDecide(ref.watch(platformAuthProvider));

    return ResponsiveApprovalInboxView(
      eyebrow: 'GOVERNANCE & DECISIONS',
      title: 'My Pending Approvals',
      subtitle:
          'Action every pending decision across Support Sessions, Modules, DPDP Erasure, Leave, Vouchers & Notices.',
      emptySubtitle: 'Zero pending approvals in this queue.',
      searchHint: 'Filter by title, code, requester or institute...',
      loading: _loading,
      busy: _busy,
      error: _error,
      isGridView: _isGridView,
      onViewModeChanged: (v) => setState(() => _isGridView = v),
      allItems: items,
      filteredItems: filtered,
      domainCounts: counts,
      selectedDomain: _selectedDomain,
      onSelectDomain: (d) => setState(() => _selectedDomain = d),
      searchQuery: _searchQuery,
      searchCtrl: _searchCtrl,
      onSearchChanged: (v) => setState(() => _searchQuery = v),
      onResetFilters: () {
        _searchCtrl.clear();
        setState(() {
          _searchQuery = '';
          _selectedDomain = 'All';
        });
      },
      onRefresh: _load,
      domainLabelOf: _domainLabelOf,
      canDecide: canDecide,
      onInspect: _inspectItem,
      onApprove: (it) => _decideItem(it, true),
      onReject: (it) => _decideItem(it, false),
      onBulkDecide: _bulkDecideItems,
    );
  }
}
