import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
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
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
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
      default:
        return 'Approval';
    }
  }

  String _inspectRouteFor(Map<String, dynamic> item) {
    final raw = '${item['action_url'] ?? item['_route'] ?? ''}'.trim();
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
    return combined;
  }

  void _openItemPreview(Map<String, dynamic> item) {
    final dom = _domainLabelOf(item);
    final title = '${item['title'] ?? item['id'] ?? 'Approval Item'}';
    final sub = '${item['subtitle'] ?? item['reason'] ?? ''}'.trim();
    final req = '${item['requester_name'] ?? ''}'.trim();
    final status = '${item['status'] ?? 'Pending'}';
    final inst = '${item['institute_id'] ?? ''}'.trim();
    final created = '${item['created_at'] ?? ''}'.split('T').first;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$dom Details'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 8),
              if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
              if (req.isNotEmpty) Text('Requester: $req', style: const TextStyle(fontSize: 12.5)),
              Text('Status: $status', style: const TextStyle(fontSize: 12.5)),
              if (created.isNotEmpty) Text('Raised: $created', style: const TextStyle(fontSize: 12.5)),
              if (inst.isNotEmpty) Text('Institute ID: $inst', style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFEF4444)),
            onPressed: _busy
                ? null
                : () {
                    Navigator.pop(ctx);
                    _decideItem(item, false);
                  },
            child: const Text('Reject'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            onPressed: _busy
                ? null
                : () {
                    Navigator.pop(ctx);
                    _decideItem(item, true);
                  },
            child: const Text('Approve'),
          ),
        ],
      ),
    );
  }

  void _inspectItem(Map<String, dynamic> item) {
    final route = _inspectRouteFor(item);
    if (route.isNotEmpty && route.startsWith('/platform/')) {
      context.go(route);
      return;
    }
    _openItemPreview(item);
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
    final instId = '${item['institute_id'] ?? ''}'.trim();
    final extraHeaders = instId.isNotEmpty ? {'X-Institute-Id': instId} : null;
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
        case 'support_session':
        case 'Support Sessions':
        case 'Support Access':
          await api.post('/platform/support-sessions/$id/decide', {
            'decision': approve ? 'approve' : 'reject',
            if (reason != null) 'note': reason,
          });
          break;
        case 'module_request':
        case 'Module Requests':
        case 'Module Request':
          await api.put('/platform/modules/requests/$id', {
            'status': approve ? 'Approved' : 'Rejected',
            if (reason != null) 'rejection_reason': reason,
          });
          break;
        case 'dpdp_deletion':
        case 'DPDP Deletions':
        case 'DPDP Erasure':
          await api.post('/platform/data-storage/deletion-requests/$id/process', {
            'action': approve ? 'approve' : 'reject',
            'legal_hold': false,
            if (reason != null) 'legal_hold_reason': reason,
          });
          break;
        case 'finance_voucher':
        case 'Finance Vouchers':
        case 'Voucher Approval':
          await api.post('/finance/vouchers/$id/decide', {
            if (instId.isNotEmpty) 'institute_id': instId,
            'decision': approve ? 'approve' : 'reject',
            if (reason != null) 'reason': reason,
          }, extraHeaders: extraHeaders);
          break;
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
          break;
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
          break;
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
          break;
        case 'notice_approval':
        case 'Notices':
        case 'Notice Approval':
          await api.post(
            '/notices/$id/${approve ? 'approve' : 'reject'}',
            approve ? {} : {'reason': reason},
            extraHeaders: extraHeaders,
          );
          break;
        case 'document_approval':
          await api.post(
            '/documents/$id/${approve ? 'approve' : 'reject'}',
            approve ? {'comments': 'Approved via My Approvals inbox'} : {'reason': reason},
            extraHeaders: extraHeaders,
          );
          break;
        case 'space_booking':
          await api.post(
            '/space-bookings/decision/$id',
            {
              'action': approve ? 'APPROVE' : 'REJECT',
              if (reason != null) 'comments': reason,
            },
            extraHeaders: extraHeaders,
          );
          break;
        case 'schedule_approval':
          await api.post(
            '/schedules/$id/decision',
            {
              'decision': approve ? 'approve' : 'reject',
              if (reason != null) 'reason': reason,
            },
            extraHeaders: extraHeaders,
          );
          break;
        case 'xp_transaction':
          await api.post(
            '/v1/xp/transactions/$id/${approve ? 'approve' : 'reject'}',
            {'comments': approve ? 'Approved via My Approvals inbox' : reason},
            extraHeaders: extraHeaders,
          );
          break;
        case 'xp_goal_milestone':
          if (!approve) {
            _inspectItem(item);
            return;
          }
          final goalId = '${meta['goal_id'] ?? ''}'.trim();
          if (goalId.isEmpty) {
            _inspectItem(item);
            return;
          }
          await api.post('/v1/xp/goals/$goalId/milestones/$id/approve', {}, extraHeaders: extraHeaders);
          break;
        default:
          _inspectItem(item);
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
      final title = '${it['title'] ?? it['module_id'] ?? it['session_code'] ?? it['request_code'] ?? ''}'.toLowerCase();
      final sub = '${it['subtitle'] ?? it['reason'] ?? it['requester_email'] ?? it['requester_name'] ?? ''}'.toLowerCase();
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
              eyebrow: 'GOVERNANCE & DECISIONS',
              title: 'My Pending Approvals',
              subtitle:
                  'Action every pending decision across Support Sessions, Modules, DPDP Erasure, Leave, Vouchers & Notices.',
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
                      hintText: 'Filter by title, code, requester or institute...',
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
                          'Zero pending approvals in this queue.',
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
                final title = '${item['title'] ?? item['module_name'] ?? item['session_code'] ?? item['request_code'] ?? item['id']}';
                final subtitle = '${item['subtitle'] ?? item['reason'] ?? item['requester_email'] ?? item['requester_name'] ?? ''}';
                final route = '${item['_route'] ?? '/platform/dashboard'}';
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
                            color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            dom,
                            style: const TextStyle(
                              color: Color(0xFF6366F1),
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
                              if (subtitle.isNotEmpty || created.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    [
                                      if (subtitle.isNotEmpty) subtitle,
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
                            if (ref.watch(platformAuthProvider).canUpdate('platform.approvals.screen.main') ||
                                ref.watch(platformAuthProvider).canUseFeature('platform.approvals.feature.decide')) ...[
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
