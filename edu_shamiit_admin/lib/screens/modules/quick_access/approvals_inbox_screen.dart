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
      case 'support_session':
        return 'Support Access';
      case 'driver_leave':
        return 'Driver Leave';
      case 'permission_request':
        return 'Late/Early Permission';
      case 'attendance_correction':
        return 'Attendance Correction';
      case 'salary_advance':
        return 'Salary Advance';
      case 'fee_concession':
        return 'Fee Concession';
      case 'fee_refund':
        return 'Fee Refund';
      case 'hostel_concession':
        return 'Hostel Concession';
      case 'hostel_staff_leave':
        return 'Hostel Staff Leave';
      case 'transport_change_request':
        return 'Transport Change';
      case 'message_queue_approval':
        return 'Message Queue';
      case 'maintenance_cost':
        return 'Maintenance Cost';
      case 'recruitment_offer':
        return 'Recruitment Offer';
      case 'onboarding_document':
        return 'Onboarding Document';
      case 'marks_moderation':
        return 'Marks Moderation';
      case 'revaluation_request':
        return 'Revaluation Request';
      case 'publication_batch':
        return 'Result Publication';
      case 'question_bank_approval':
        return 'Question Bank';
      case 'exam_issue_report':
        return 'Exam Issue Report';
      case 'report_template_approval':
        return 'Report Template';
      case 'lms_course':
        return 'LMS Course';
      case 'cms_content_approval':
        return 'Website Content';
      case 'cms_page_approval':
        return 'Website Page';
      case 'admission_application':
        return 'Admission Application';
      case 'xp_reward_redemption':
        return 'XP Reward Redemption';
      case 'xp_appeal':
        return 'XP Appeal';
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

  Future<bool> _dispatchDecision(
    ApiService api,
    Map<String, dynamic> item,
    bool approve,
    String? reason,
  ) async {
    final rawDomain = '${item['domain'] ?? ''}'.trim();
    final id = '${item['id'] ?? ''}'.trim();
    if (id.isEmpty) return false;
    final meta = item['metadata'] is Map
        ? Map<String, dynamic>.from(item['metadata'] as Map)
        : const <String, dynamic>{};

    switch (rawDomain) {
      case 'finance_voucher':
        await api.post('/finance/vouchers/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'reason': reason,
        });
        return true;
      case 'leave_application':
        await api.post(
          '/attendance/leave-requests/$id/action',
          {
            'action': approve ? 'APPROVE' : 'REJECT',
            'remarks': approve ? 'Approved via My Approvals inbox' : reason,
          },
        );
        return true;
      case 'notice_approval':
        await api.post(
          '/notices/$id/${approve ? 'approve' : 'reject'}',
          approve ? {} : {'reason': reason},
        );
        return true;
      case 'hr_policy':
        await api.post(
          '/hr/policies/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'rejection_reason': reason},
        );
        return true;
      case 'work_review':
        await api.post('/work-management/items/$id/transition', {
          'new_status': approve ? 'DONE' : 'IN_PROGRESS',
          if (reason != null) 'notes': reason,
        });
        return true;
      case 'document_approval':
        await api.post(
          '/documents/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'reason': reason},
        );
        return true;
      case 'space_booking':
        await api.post('/space-bookings/decision/$id', {
          'action': approve ? 'APPROVE' : 'REJECT',
          if (reason != null) 'comments': reason,
        });
        return true;
      case 'schedule_approval':
        await api.post('/schedules/$id/decision', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'reason': reason,
        });
        return true;
      case 'xp_transaction':
        await api.post(
          '/v1/xp/transactions/$id/${approve ? 'approve' : 'reject'}',
          {
            'comments': approve ? 'Approved via My Approvals inbox' : reason,
          },
        );
        return true;
      case 'xp_goal_milestone':
        final goalId = '${meta['goal_id'] ?? ''}'.trim();
        if (goalId.isEmpty) return false;
        await api.post(
          '/v1/xp/goals/$goalId/milestones/$id/${approve ? 'approve' : 'reject'}',
          approve ? {} : {'reason': reason, 'comments': reason},
        );
        return true;
      case 'inventory_po':
        await api.post(
          '/inventory/purchase-orders/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'reason': reason},
        );
        return true;
      case 'hostel_outing':
        await api.post(
          '/hostel/leave-outing/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'remarks': 'Approved via My Approvals inbox'}
              : {'reason': reason},
        );
        return true;
      case 'hostel_refund':
        await api.patch('/hostel/refunds/$id/approve', {
          'action': approve ? 'APPROVE' : 'REJECT',
          if (!approve && reason != null) 'rejection_reason': reason,
        });
        return true;
      case 'visitor_appointment':
        await api.post(
          '/visitors/appointments/$id/${approve ? 'approve' : 'reject'}',
          {'reason': approve ? 'Approved via My Approvals inbox' : reason},
        );
        return true;
      case 'library_request':
        await api.post('/library/requests/$id/approve', {
          'approved': approve,
          'comments': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'support_session':
        await api.post('/admin/institutes/support-sessions/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'note': reason,
        });
        return true;
      case 'driver_leave':
        await api.put('/transport/drivers/leaves/$id/decide', {
          'status': approve ? 'Approved' : 'Rejected',
          'remarks': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'permission_request':
        await api.post('/attendance/permissions/requests/$id/action', {
          'action': approve ? 'APPROVE' : 'REJECT',
          'remarks': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'attendance_correction':
        await api.post('/attendance/correction-requests/$id/action', {
          'action': approve ? 'APPROVE' : 'REJECT',
          'remarks': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'salary_advance':
        await api.post('/payment-management/staff-salary/advances/$id/status', {
          'status': approve ? 'Approved' : 'Rejected',
          if (!approve && reason != null) 'rejection_reason': reason,
        });
        return true;
      case 'fee_concession':
        await api.post('/payment-management/student-fees/concessions/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'reason': reason,
        });
        return true;
      case 'fee_refund':
        await api.post('/payment-management/student-fees/refunds/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'reason': reason,
        });
        return true;
      case 'hostel_concession':
        await api.post('/hostel/concessions/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'reason': reason,
        });
        return true;
      case 'transport_change_request':
        await api.post('/transport/change-requests/$id/review', {
          'status': approve ? 'Approved' : 'Rejected',
          'decision': approve ? 'approve' : 'reject',
          'remarks': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'message_queue_approval':
        await api.post(
          '/announcements/message-queue/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'reason': reason},
        );
        return true;
      case 'maintenance_cost':
        await api.post('/maintenance/requests/$id/cost-approval', {
          'decision': approve ? 'approve' : 'reject',
          'comments': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'recruitment_offer':
        await api.post('/recruitment/offers/$id/approval', {
          'decision': approve ? 'approve' : 'reject',
          'notes': approve ? 'Approved via My Approvals inbox' : reason,
        });
        return true;
      case 'onboarding_document':
        await api.post(
          '/onboarding/documents/$id/${approve ? 'verify' : 'reject'}',
          approve
              ? {'notes': 'Verified via My Approvals inbox'}
              : {'reason': reason},
        );
        return true;
      case 'marks_moderation':
        await api.post('/results-assessment/moderation/action', {
          'queue_ids': [id],
          'action': approve ? 'APPROVE' : 'REJECT',
          if (reason != null) 'remarks': reason,
        });
        return true;
      case 'revaluation_request':
        await api.post('/results-assessment/revaluation/$id/action', {
          'action': approve ? 'APPROVE' : 'REJECT',
          if (reason != null) 'remarks': reason,
        });
        return true;
      case 'publication_batch':
        await api.post(
          '/results-assessment/publications/batches/$id/${approve ? 'approve' : 'reject'}',
          approve
              ? {'comments': 'Approved via My Approvals inbox'}
              : {'reason': reason},
        );
        return true;
      case 'question_bank_approval':
        await api.post('/question-bank/$id/approve', {
          'approved': approve,
          if (reason != null) 'comments': reason,
        });
        return true;
      case 'lms_course':
        await api.post(
          '/lms/studio/courses/$id/lifecycle/${approve ? 'approve_course' : 'reject_course'}',
          {
            if (reason != null) 'reason': reason,
            'notes': approve ? 'Approved via My Approvals inbox' : reason,
          },
        );
        return true;
      case 'admission_application':
        await api.post('/admin/website/admissions/$id/decide', {
          'decision': approve ? 'approve' : 'reject',
          if (reason != null) 'reason': reason,
        });
        return true;
      case 'report_template_approval':
        await api.post('/results-assessment/studio/templates/$id/approval', {
          'action': approve ? 'APPROVE' : 'REJECT',
          'comments': approve ? 'Approved via My Approvals inbox' : (reason ?? 'Rejected'),
        });
        return true;
      case 'xp_reward_redemption':
        await api.post(
          '/v1/xp/rewards/redemptions/$id/${approve ? 'approve' : 'reject'}',
          {'comments': approve ? 'Approved via My Approvals inbox' : reason},
        );
        return true;
      case 'xp_appeal':
        await api.post('/v1/xp/appeals/$id/resolve', {
          'decision': approve ? 'APPROVED' : 'REJECTED',
          'resolution_notes':
              approve ? 'Approved via My Approvals inbox' : reason,
        });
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
      onBulkDecide: _bulkDecideItems,
    );
  }
}
