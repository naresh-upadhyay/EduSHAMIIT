import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Unified "My Approvals" Operational Inbox for Institute Admins & Approvers,
/// aggregating pending Leave Approvals, Notice Approvals, and Finance Vouchers.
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

  void _inspectItem(Map<String, dynamic> item) {
    final route = '${item['action_url'] ?? ''}'.trim();
    if (route.isNotEmpty && route != '/admin/dashboard' && route.startsWith('/')) {
      context.go(route);
      return;
    }
    showPlatformToast(context, 'Opening inline review is unavailable for this record.', isError: true);
  }

  Future<String?> _promptRejectReason(String label) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject $label'),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: ctrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Mandatory Rejection Reason *',
              hintText: 'Enter concise reason for audit trail & requester notification...',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            onPressed: () {
              if (ctrl.text.trim().isEmpty) {
                showPlatformToast(ctx, 'Rejection reason is mandatory.', isError: true);
                return;
              }
              Navigator.pop(ctx, ctrl.text.trim());
            },
            child: const Text('Reject'),
          ),
        ],
      ),
    );
  }

  Future<void> _decideItem(Map<String, dynamic> item, bool approve) async {
    final rawDomain = '${item['domain'] ?? ''}'.trim();
    final label = _domainLabelOf(item);
    final id = '${item['id'] ?? ''}'.trim();
    final meta = item['metadata'] is Map ? Map<String, dynamic>.from(item['metadata'] as Map) : const <String, dynamic>{};
    if (id.isEmpty) return;

    String? reason;
    if (!approve) {
      reason = await _promptRejectReason(label);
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
            approve ? {'comments': 'Approved via My Approvals inbox'} : {'rejection_reason': reason},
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
            approve ? {'comments': 'Approved via My Approvals inbox'} : {'reason': reason},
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
          await api.post('/v1/xp/transactions/$id/${approve ? 'approve' : 'reject'}', {
            'comments': approve ? 'Approved via My Approvals inbox' : reason,
          });
          break;
        case 'xp_goal_milestone':
          final goalId = '${meta['goal_id'] ?? ''}'.trim();
          if (!approve || goalId.isEmpty) {
            _inspectItem(item);
            return;
          }
          await api.post('/v1/xp/goals/$goalId/milestones/$id/approve', {});
          break;
        case 'inventory_po':
          await api.post(
            '/inventory/purchase-orders/$id/${approve ? 'approve' : 'reject'}',
            approve ? {'comments': 'Approved via My Approvals inbox'} : {'reason': reason},
          );
          break;
        case 'hostel_outing':
          await api.post(
            '/hostel/leave-outing/$id/${approve ? 'approve' : 'reject'}',
            approve ? {'approval_note': 'Approved via My Approvals inbox'} : {'reason': reason},
          );
          break;
        case 'hostel_refund':
          await api.patch(
            '/hostel/refunds/$id/${approve ? 'approve' : 'reject'}',
            approve ? {'notes': 'Approved via My Approvals inbox'} : {'rejection_reason': reason},
          );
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
      final sub = '${it['subtitle'] ?? ''} ${it['requester_name'] ?? ''}'.toLowerCase();
      return title.contains(q) || sub.contains(q) || dom.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            PlatformPageHeader(
              eyebrow: 'INSTITUTE WORKFLOW INBOX',
              title: 'My Pending Approvals',
              subtitle:
                  'Review and decide pending Leave Applications, Notice Approvals, Finance Vouchers & Policies from one unified queue.',
              icon: Icons.approval_rounded,
              isLoading: _loading,
              onRefresh: _load,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: counts.entries.map((entry) {
                final active = _selectedDomain == entry.key;
                return ChoiceChip(
                  selected: active,
                  label: Text('${entry.key} (${entry.value})'),
                  onSelected: (_) => setState(() => _selectedDomain = entry.key),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      hintText: 'Filter by title, requester or detail...',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                    ),
                  ),
                ),
                if (_searchQuery.isNotEmpty || _selectedDomain != 'All') ...[
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() {
                        _searchQuery = '';
                        _selectedDomain = 'All';
                      });
                    },
                    icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                    label: const Text('Reset Filters'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              PlatformSectionCard(
                title: 'Unable to load pending approvals',
                child: Text(_error!, style: const TextStyle(color: Color(0xFFEF4444))),
              )
            else if (filtered.isEmpty)
              PlatformSectionCard(
                title: 'All caught up',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(
                          Icons.verified_rounded,
                          size: 40,
                          color: const Color(0xFF10B981).withValues(alpha: 0.8),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Zero pending approvals in your queue.',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              ...filtered.map((item) {
                final dom = _domainLabelOf(item);
                final title = '${item['title'] ?? item['id']}';
                final subtitle = '${item['subtitle'] ?? ''}';
                final requester = '${item['requester_name'] ?? ''}'.trim();
                final route = '${item['action_url'] ?? '/admin/dashboard'}';
                final created = '${item['created_at'] ?? ''}'.split('T').first;
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            dom,
                            style: const TextStyle(
                              color: Color(0xFF059669),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                ),
                              ),
                              if (subtitle.isNotEmpty || requester.isNotEmpty || created.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    [
                                      if (subtitle.isNotEmpty) subtitle,
                                      if (requester.isNotEmpty) 'By $requester',
                                      if (created.isNotEmpty) 'Raised $created',
                                    ].join(' • '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            OutlinedButton(
                              onPressed: () => _inspectItem(item),
                              child: const Text('Inspect'),
                            ),
                            if (ref.watch(permissionProvider).canUpdate('approvals.screen.main') ||
                                ref.watch(permissionProvider).canUseFeature('approvals.feature.decide')) ...[
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFEF4444),
                                  side: const BorderSide(color: Color(0xFFEF4444)),
                                ),
                                onPressed: _busy ? null : () => _decideItem(item, false),
                                child: const Text('Reject'),
                              ),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF10B981),
                                ),
                                onPressed: _busy ? null : () => _decideItem(item, true),
                                child: const Text('Approve'),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
