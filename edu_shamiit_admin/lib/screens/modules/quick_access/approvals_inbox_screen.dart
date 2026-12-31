import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Unified "My Approvals" Operational Inbox for Institute Admins & Approvers,
/// pooling pending decisions across Leave, Notices, Finance Vouchers, Policies,
/// Work Reviews, Documents, Space Bookings, Schedules, XP, Inventory, Hostel,
/// Visitors, and Library Requests.
class AdminApprovalsInboxScreen extends ConsumerStatefulWidget {
  const AdminApprovalsInboxScreen({super.key});

  @override
  ConsumerState<AdminApprovalsInboxScreen> createState() =>
      _AdminApprovalsInboxScreenState();
}

class _AdminApprovalsInboxScreenState
    extends ConsumerState<AdminApprovalsInboxScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _isGridView = false;
  String? _error;
  String _selectedDomain = 'All';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _items = [];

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
        '/admin/institutes/approvals/pending',
        useCache: false,
      );
      if (!mounted) return;
      final data = res['data'];
      final rawItems = data is Map ? (data['items'] as List?) : null;
      setState(() {
        _items = (rawItems ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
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

  String _domainLabelOf(Map<String, dynamic> item) {
    final explicit = '${item['domain_label'] ?? ''}'.trim();
    if (explicit.isNotEmpty) return explicit;
    switch ('${item['domain'] ?? ''}') {
      case 'leave_application':
        return 'Leave Approval';
      case 'notice_approval':
        return 'Notice Approval';
      case 'finance_voucher':
        return 'Voucher Approval';
      case 'hr_policy':
        return 'HR Policy';
      case 'work_review':
        return 'Work Review';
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
      case 'inventory_po':
        return 'Purchase Order';
      case 'hostel_outing':
        return 'Hostel Outing';
      case 'hostel_refund':
        return 'Hostel Refund';
      case 'visitor_appointment':
        return 'Visitor Request';
      case 'library_request':
        return 'Library Request';
      default:
        return 'Approval';
    }
  }

  bool _canDecide(PermissionState perm) {
    return perm.canUpdate('approvals.screen.main') ||
        perm.canUseFeature('approvals.feature.decide') ||
        perm.isSystemRoot;
  }

  void _inspectItem(Map<String, dynamic> item) {
    final route = '${item['action_url'] ?? ''}'.trim();
    if (route.isNotEmpty &&
        route != '/admin/dashboard' &&
        route.startsWith('/')) {
      context.go(route);
      return;
    }
    final canDecide = _canDecide(ref.read(permissionProvider));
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

  Future<void> _decideItem(Map<String, dynamic> item, bool approve) async {
    final rawDomain = '${item['domain'] ?? ''}'.trim();
    final label = _domainLabelOf(item);
    final id = '${item['id'] ?? ''}'.trim();
    final meta = item['metadata'] is Map
        ? Map<String, dynamic>.from(item['metadata'] as Map)
        : const <String, dynamic>{};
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
      switch (rawDomain) {
        case 'finance_voucher':
          await api.post('/finance/vouchers/$id/decide', {
            'decision': approve ? 'approve' : 'reject',
            if (reason != null) 'reason': reason,
          });
          break;
        case 'leave_application':
          await api.post(
            '/attendance/leave-requests/$id/action',
            {
              'action': approve ? 'APPROVE' : 'REJECT',
              'remarks': approve ? 'Approved via My Approvals inbox' : reason,
            },
          );
          break;
        case 'notice_approval':
          await api.post(
            '/notices/$id/${approve ? 'approve' : 'reject'}',
            approve ? {} : {'reason': reason},
          );
          break;
        case 'hr_policy':
          await api.post(
            '/hr/policies/$id/${approve ? 'approve' : 'reject'}',
            approve
                ? {'comments': 'Approved via My Approvals inbox'}
                : {'rejection_reason': reason},
          );
          break;
        case 'work_review':
          await api.post('/work-management/items/$id/transition', {
            'new_status': approve ? 'DONE' : 'IN_PROGRESS',
            if (reason != null) 'notes': reason,
          });
          break;
        case 'document_approval':
          await api.post(
            '/documents/$id/${approve ? 'approve' : 'reject'}',
            approve
                ? {'comments': 'Approved via My Approvals inbox'}
                : {'reason': reason},
          );
          break;
        case 'space_booking':
          await api.post('/space-bookings/decision/$id', {
            'action': approve ? 'APPROVE' : 'REJECT',
            if (reason != null) 'comments': reason,
          });
          break;
        case 'schedule_approval':
          await api.post('/schedules/$id/decision', {
            'decision': approve ? 'approve' : 'reject',
            if (reason != null) 'reason': reason,
          });
          break;
        case 'xp_transaction':
          await api.post(
            '/v1/xp/transactions/$id/${approve ? 'approve' : 'reject'}',
            {
              'comments': approve ? 'Approved via My Approvals inbox' : reason,
            },
          );
          break;
        case 'xp_goal_milestone':
          final goalId = '${meta['goal_id'] ?? ''}'.trim();
          if (goalId.isEmpty) {
            _inspectItem(item);
            return;
          }
          await api.post(
            '/v1/xp/goals/$goalId/milestones/$id/${approve ? 'approve' : 'reject'}',
            approve ? {} : {'reason': reason, 'comments': reason},
          );
          break;
        case 'inventory_po':
          await api.post(
            '/inventory/purchase-orders/$id/${approve ? 'approve' : 'reject'}',
            approve
                ? {'comments': 'Approved via My Approvals inbox'}
                : {'reason': reason},
          );
          break;
        case 'hostel_outing':
          await api.post(
            '/hostel/leave-outing/$id/${approve ? 'approve' : 'reject'}',
            approve
                ? {'remarks': 'Approved via My Approvals inbox'}
                : {'reason': reason},
          );
          break;
        case 'hostel_refund':
          await api.patch('/hostel/refunds/$id/approve', {
            'action': approve ? 'APPROVE' : 'REJECT',
            if (!approve && reason != null) 'rejection_reason': reason,
          });
          break;
        case 'visitor_appointment':
          await api.post(
            '/visitors/appointments/$id/${approve ? 'approve' : 'reject'}',
            {'reason': approve ? 'Approved via My Approvals inbox' : reason},
          );
          break;
        case 'library_request':
          await api.post('/library/requests/$id/approve', {
            'approved': approve,
            'comments': approve ? 'Approved via My Approvals inbox' : reason,
          });
          break;
        default:
          _inspectItem(item);
          return;
      }
      if (mounted) {
        showPlatformToast(
          context,
          approve ? '$label approved.' : '$label rejected.',
        );
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{'All': _items.length};
    for (final it in _items) {
      final dom = _domainLabelOf(it);
      counts[dom] = (counts[dom] ?? 0) + 1;
    }

    final filtered = _items.where((it) {
      final dom = _domainLabelOf(it);
      if (_selectedDomain != 'All' && dom != _selectedDomain) return false;
      final q = _searchQuery.trim().toLowerCase();
      if (q.isEmpty) return true;
      final title = '${it['title'] ?? ''}'.toLowerCase();
      final sub =
          '${it['subtitle'] ?? ''} ${it['requester_name'] ?? ''}'.toLowerCase();
      return title.contains(q) || sub.contains(q) || dom.toLowerCase().contains(q);
    }).toList();

    final canDecide = _canDecide(ref.watch(permissionProvider));

    return ResponsiveApprovalInboxView(
      eyebrow: 'INSTITUTE WORKFLOW INBOX',
      title: 'My Pending Approvals',
      subtitle:
          'Review and decide pending Leave Applications, Notices, Finance Vouchers, Policies, Bookings, Inventory & Hostel requests.',
      emptySubtitle: 'Zero pending approvals in your queue.',
      searchHint: 'Filter by title, requester or detail...',
      loading: _loading,
      busy: _busy,
      error: _error,
      isGridView: _isGridView,
      onViewModeChanged: (v) => setState(() => _isGridView = v),
      allItems: _items,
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
    );
  }
}
