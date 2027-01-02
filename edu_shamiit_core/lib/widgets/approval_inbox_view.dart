import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../utils/date_formatter.dart';
import '../utils/file_download_helper.dart';
import 'common_grid.dart';
import 'dropdowns/dropdowns.dart';
import 'pagination/app_pagination_bar.dart';
import 'platform_widgets.dart';

class ApprovalDomainStyle {
  final Color color;
  final IconData icon;
  const ApprovalDomainStyle(this.color, this.icon);
}

ApprovalDomainStyle approvalStyleForDomain(String domain) {
  switch (domain.trim().toLowerCase()) {
    case 'work_review':
      return const ApprovalDomainStyle(Color(0xFF6366F1), Icons.task_alt_rounded);
    case 'finance_voucher':
      return const ApprovalDomainStyle(Color(0xFF10B981), Icons.receipt_long_rounded);
    case 'leave_application':
      return const ApprovalDomainStyle(Color(0xFFF59E0B), Icons.event_busy_rounded);
    case 'hr_policy':
      return const ApprovalDomainStyle(Color(0xFF3B82F6), Icons.policy_rounded);
    case 'dpdp_deletion':
      return const ApprovalDomainStyle(Color(0xFFF43F5E), Icons.privacy_tip_rounded);
    case 'support_session':
      return const ApprovalDomainStyle(Color(0xFF8B5CF6), Icons.support_agent_rounded);
    case 'module_request':
      return const ApprovalDomainStyle(Color(0xFF0EA5E9), Icons.extension_rounded);
    case 'notice_approval':
      return const ApprovalDomainStyle(Color(0xFF06B6D4), Icons.campaign_rounded);
    case 'document_approval':
      return const ApprovalDomainStyle(Color(0xFF7C3AED), Icons.description_rounded);
    case 'space_booking':
      return const ApprovalDomainStyle(Color(0xFF14B8A6), Icons.meeting_room_rounded);
    case 'schedule_approval':
      return const ApprovalDomainStyle(Color(0xFFEA580C), Icons.calendar_today_rounded);
    case 'xp_transaction':
    case 'xp_goal_milestone':
      return const ApprovalDomainStyle(Color(0xFFD97706), Icons.stars_rounded);
    case 'partner_application':
    case 'partner_kyc':
    case 'partner_loan':
      return const ApprovalDomainStyle(Color(0xFF4F46E5), Icons.handshake_rounded);
    case 'inventory_po':
      return const ApprovalDomainStyle(Color(0xFF9333EA), Icons.inventory_2_rounded);
    case 'hostel_outing':
    case 'hostel_refund':
      return const ApprovalDomainStyle(Color(0xFFEF4444), Icons.hotel_rounded);
    case 'visitor_appointment':
      return const ApprovalDomainStyle(Color(0xFF0284C7), Icons.badge_rounded);
    case 'library_request':
      return const ApprovalDomainStyle(Color(0xFF2563EB), Icons.local_library_rounded);
    default:
      return const ApprovalDomainStyle(Color(0xFF6366F1), Icons.approval_rounded);
  }
}

/// Leak-safe rejection dialog that disposes its controller when closed.
Future<String?> showApprovalRejectReasonDialog(
  BuildContext context, {
  required String domainLabel,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _ApprovalRejectDialog(domainLabel: domainLabel),
  );
}

class _ApprovalRejectDialog extends StatefulWidget {
  final String domainLabel;
  const _ApprovalRejectDialog({required this.domainLabel});

  @override
  State<_ApprovalRejectDialog> createState() => _ApprovalRejectDialogState();
}

class _ApprovalRejectDialogState extends State<_ApprovalRejectDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Reject ${widget.domainLabel}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: _ctrl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Mandatory Rejection Reason *',
              hintText:
                  'Enter concise reason for audit trail & requester notification...',
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
          onPressed: () {
            final text = _ctrl.text.trim();
            if (text.isEmpty) {
              showPlatformToast(
                context,
                'Rejection reason is mandatory.',
                isError: true,
              );
              return;
            }
            Navigator.pop(context, text);
          },
          child: const Text('Reject'),
        ),
      ],
    );
  }
}

void showApprovalPreviewDialog(
  BuildContext context, {
  required Map<String, dynamic> item,
  required String domainLabel,
  required bool canDecide,
  required bool busy,
  required VoidCallback onApprove,
  required VoidCallback onReject,
}) {
  final title = _approvalTitle(item);
  final sub = _approvalSubtitle(item);
  final req = '${item['requester_name'] ?? ''}'.trim();
  final status = '${item['status'] ?? 'Pending'}';
  final priority = '${item['priority'] ?? ''}'.trim();
  final inst = '${item['institute_id'] ?? ''}'.trim();
  final created = '${item['created_at'] ?? ''}'.split('T').first;
  final style = approvalStyleForDomain('${item['domain'] ?? ''}');

  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: style.color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(style.icon, size: 18, color: style.color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$domainLabel Details',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 15.5,
                ),
              ),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(sub, style: const TextStyle(fontSize: 13.5, height: 1.4)),
              ],
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              if (req.isNotEmpty) _metaLine('Requester', req),
              _metaLine('Status', status),
              if (priority.isNotEmpty) _metaLine('Priority', priority.toUpperCase()),
              if (created.isNotEmpty) _metaLine('Raised', created),
              if (inst.isNotEmpty) _metaLine('Organization ID', inst),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
        if (canDecide) ...[
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFEF4444),
              side: const BorderSide(color: Color(0xFFEF4444)),
            ),
            onPressed: busy
                ? null
                : () {
                    Navigator.pop(ctx);
                    onReject();
                  },
            child: const Text('Reject'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
            ),
            onPressed: busy
                ? null
                : () {
                    Navigator.pop(ctx);
                    onApprove();
                  },
            child: const Text('Approve'),
          ),
        ],
      ],
    ),
  );
}

String _approvalTitle(Map<String, dynamic> item) {
  final raw =
      '${item['title'] ?? item['module_name'] ?? item['session_code'] ?? item['request_code'] ?? item['id'] ?? 'Approval Item'}'
          .trim();
  return raw.isEmpty ? 'Approval Item' : raw;
}

String _approvalSubtitle(Map<String, dynamic> item) {
  return '${item['subtitle'] ?? item['reason'] ?? item['requester_email'] ?? item['institute_name'] ?? ''}'
      .trim();
}

String _approvalItemKey(Map<String, dynamic> item) {
  return '${item['domain'] ?? ''}:${item['id'] ?? _approvalTitle(item)}';
}

DateTime? _approvalCreatedAt(Map<String, dynamic> item) {
  final raw = '${item['created_at'] ?? ''}'.trim();
  if (raw.isEmpty) return null;
  return DateFormatter.toConfigWallClock(raw);
}

int _priorityWeight(String priority) {
  switch (priority.trim().toLowerCase()) {
    case 'critical':
      return 4;
    case 'urgent':
      return 3;
    case 'high':
      return 2;
    case 'normal':
    case 'medium':
      return 1;
    case 'low':
      return 0;
    default:
      return 1;
  }
}

bool _isHighPriorityValue(String priority) => _priorityWeight(priority) >= 2;

String _csvCell(Object? value) {
  var s = '${value ?? ''}'.replaceAll('\r', ' ').replaceAll('\n', ' ').trim();
  if (s.isNotEmpty &&
      (s.startsWith('=') ||
          s.startsWith('+') ||
          s.startsWith('-') ||
          s.startsWith('@'))) {
    s = "'$s";
  }
  return '"${s.replaceAll('"', '""')}"';
}

String _relativeAgeLabel(DateTime? dt, DateTime now) {
  if (dt == null) return '';
  final diff = now.difference(dt);
  if (diff.inHours < 1) return 'Just now';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return '1d ago';
  return '${diff.inDays}d ago';
}

Widget _metaLine(String label, String value) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ),
  );
}

/// Shared enterprise Approvals Hub combining clickable KPI cards, queue breakdown
/// pills, sortable/resizable `CommonGrid` table with selection & pagination,
/// and a paginated responsive Card Grid view for mobile, tablet & desktop.
class ResponsiveApprovalInboxView extends StatefulWidget {
  final String eyebrow;
  final String title;
  final String subtitle;
  final String emptySubtitle;
  final String searchHint;
  final bool loading;
  final bool busy;
  final String? error;
  final bool isGridView;
  final ValueChanged<bool> onViewModeChanged;
  final List<Map<String, dynamic>> allItems;
  final List<Map<String, dynamic>> filteredItems;
  final Map<String, int> domainCounts;
  final String selectedDomain;
  final ValueChanged<String> onSelectDomain;
  final String searchQuery;
  final TextEditingController searchCtrl;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onResetFilters;
  final Future<void> Function() onRefresh;
  final String Function(Map<String, dynamic>) domainLabelOf;
  final bool canDecide;
  final void Function(Map<String, dynamic>) onInspect;
  final void Function(Map<String, dynamic>) onApprove;
  final void Function(Map<String, dynamic>) onReject;
  final Future<void> Function(
    List<Map<String, dynamic>> items,
    bool approve,
    String? reason,
  )? onBulkDecide;

  const ResponsiveApprovalInboxView({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.emptySubtitle,
    required this.searchHint,
    required this.loading,
    required this.busy,
    required this.error,
    required this.isGridView,
    required this.onViewModeChanged,
    required this.allItems,
    required this.filteredItems,
    required this.domainCounts,
    required this.selectedDomain,
    required this.onSelectDomain,
    required this.searchQuery,
    required this.searchCtrl,
    required this.onSearchChanged,
    required this.onResetFilters,
    required this.onRefresh,
    required this.domainLabelOf,
    required this.canDecide,
    required this.onInspect,
    required this.onApprove,
    required this.onReject,
    this.onBulkDecide,
  });

  @override
  State<ResponsiveApprovalInboxView> createState() =>
      _ResponsiveApprovalInboxViewState();
}

class _ResponsiveApprovalInboxViewState
    extends State<ResponsiveApprovalInboxView> {
  // KPI quick-filter scope: 'All' | 'HIGH_PRIORITY' | 'RECENT_48H' | 'AGING_3D'
  String _kpiScope = 'All';

  // Grid-mode filtering, sorting, selection & pagination controls
  String _gridPriorityFilter = 'All';
  String _gridTimeframeFilter = 'All';
  String _gridStatusFilter = 'All';
  String _gridSortOption = 'Default Order';
  int _gridPage = 1;
  int _gridPageSize = 10;
  final Set<String> _gridSelectedKeys = {};
  int _tableSelectionResetVersion = 0;

  void _resetAllViewState() {
    setState(() {
      _kpiScope = 'All';
      _gridPriorityFilter = 'All';
      _gridTimeframeFilter = 'All';
      _gridStatusFilter = 'All';
      _gridSortOption = 'Default Order';
      _gridPage = 1;
      _gridSelectedKeys.clear();
      _tableSelectionResetVersion++;
    });
    widget.onResetFilters();
  }

  bool _matchesTimeframe(Map<String, dynamic> item, String scope, DateTime now) {
    final dt = _approvalCreatedAt(item);
    switch (scope) {
      case 'Today':
        if (dt == null) return false;
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      case 'Last 48 Hours':
        if (dt == null) return false;
        return now.difference(dt).inHours <= 48;
      case 'Last 7 Days':
        if (dt == null) return false;
        return now.difference(dt).inDays <= 7;
      case 'Older than 3 Days':
        if (dt == null) return false;
        return now.difference(dt).inDays >= 3;
      default:
        return true;
    }
  }

  bool _matchesPriorityBucket(Map<String, dynamic> item, String bucket) {
    final p = '${item['priority'] ?? ''}'.trim().toLowerCase();
    switch (bucket) {
      case 'Urgent & High':
        return _isHighPriorityValue(p);
      case 'Normal / Medium':
        return p.isEmpty || p == 'normal' || p == 'medium';
      case 'Low':
        return p == 'low';
      default:
        return true;
    }
  }

  List<Map<String, dynamic>> _applyKpiScope(
    List<Map<String, dynamic>> source,
    DateTime now,
  ) {
    if (_kpiScope == 'All') return source;
    return source.where((item) {
      switch (_kpiScope) {
        case 'HIGH_PRIORITY':
          return _isHighPriorityValue('${item['priority'] ?? ''}');
        case 'RECENT_48H':
          return _matchesTimeframe(item, 'Last 48 Hours', now);
        case 'AGING_3D':
          return _matchesTimeframe(item, 'Older than 3 Days', now);
        default:
          return true;
      }
    }).toList();
  }

  List<Map<String, dynamic>> _applyGridFiltersAndSort(
    List<Map<String, dynamic>> source,
    DateTime now,
  ) {
    final q = widget.searchQuery.trim().toLowerCase();
    var list = source.where((item) {
      if (_gridPriorityFilter != 'All' &&
          !_matchesPriorityBucket(item, _gridPriorityFilter)) {
        return false;
      }
      if (_gridTimeframeFilter != 'All' &&
          !_matchesTimeframe(item, _gridTimeframeFilter, now)) {
        return false;
      }
      if (_gridStatusFilter != 'All') {
        final st = '${item['status'] ?? 'Pending'}'.trim();
        if (st.toLowerCase() != _gridStatusFilter.toLowerCase()) return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          _approvalTitle(item),
          _approvalSubtitle(item),
          widget.domainLabelOf(item),
          '${item['requester_name'] ?? ''}',
          '${item['requester_email'] ?? ''}',
          '${item['institute_name'] ?? ''}',
          '${item['priority'] ?? ''}',
          '${item['status'] ?? ''}',
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    switch (_gridSortOption) {
      case 'Newest First':
        list.sort((a, b) {
          final da = _approvalCreatedAt(a) ?? DateTime.fromMillisecondsSinceEpoch(0);
          final db = _approvalCreatedAt(b) ?? DateTime.fromMillisecondsSinceEpoch(0);
          return db.compareTo(da);
        });
        break;
      case 'Oldest First':
        list.sort((a, b) {
          final da = _approvalCreatedAt(a) ?? DateTime.fromMillisecondsSinceEpoch(0);
          final db = _approvalCreatedAt(b) ?? DateTime.fromMillisecondsSinceEpoch(0);
          return da.compareTo(db);
        });
        break;
      case 'Highest Priority':
        list.sort((a, b) {
          final wa = _priorityWeight('${a['priority'] ?? ''}');
          final wb = _priorityWeight('${b['priority'] ?? ''}');
          return wb.compareTo(wa);
        });
        break;
      case 'Title A-Z':
        list.sort(
          (a, b) => _approvalTitle(a)
              .toLowerCase()
              .compareTo(_approvalTitle(b).toLowerCase()),
        );
        break;
      case 'Queue A-Z':
        list.sort(
          (a, b) => widget
              .domainLabelOf(a)
              .toLowerCase()
              .compareTo(widget.domainLabelOf(b).toLowerCase()),
        );
        break;
      default:
        break;
    }
    return list;
  }

  Future<void> _handleBulkAction(
    List<Map<String, dynamic>> selected,
    bool approve,
  ) async {
    if (selected.isEmpty || widget.busy) return;
    String? reason;
    if (!approve) {
      reason = await showApprovalRejectReasonDialog(
        context,
        domainLabel: '${selected.length} Selected Item(s)',
      );
      if (reason == null || reason.isEmpty) return;
    }
    if (widget.onBulkDecide != null) {
      await widget.onBulkDecide!(selected, approve, reason);
      if (mounted) {
        setState(() {
          _gridSelectedKeys.clear();
          _tableSelectionResetVersion++;
        });
      }
      return;
    }
    for (final item in selected) {
      if (approve) {
        widget.onApprove(item);
      } else {
        widget.onReject(item);
      }
    }
    if (mounted) {
      setState(() {
        _gridSelectedKeys.clear();
        _tableSelectionResetVersion++;
      });
    }
  }

  void _exportCsv(List<Map<String, dynamic>> rows) {
    final buf = StringBuffer();
    buf.writeln(
      ['Title / Reference', 'Queue / Domain', 'Priority', 'Status', 'Requester', 'Summary / Reason', 'Raised Date']
          .map(_csvCell)
          .join(','),
    );
    for (final item in rows) {
      final created = '${item['created_at'] ?? ''}'.split('T').first;
      final priority = '${item['priority'] ?? 'normal'}'.trim().toUpperCase();
      final status = '${item['status'] ?? 'Pending'}'.trim();
      final requester =
          '${item['requester_name'] ?? item['requester_email'] ?? ''}'.trim();
      buf.writeln(
        [
          _approvalTitle(item),
          widget.domainLabelOf(item),
          priority,
          status,
          requester,
          _approvalSubtitle(item),
          created,
        ].map(_csvCell).join(','),
      );
    }
    final stamp = DateTime.now().toIso8601String().split('T').first;
    downloadFile(buf.toString(), 'pending_approvals_$stamp.csv');
    showPlatformToast(
      context,
      'Exported ${rows.length} approval item(s) to CSV.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final now = DateTime.now();

    final highCount = widget.allItems
        .where((i) => _isHighPriorityValue('${i['priority'] ?? ''}'))
        .length;
    final recent48Count = widget.allItems
        .where((i) => _matchesTimeframe(i, 'Last 48 Hours', now))
        .length;
    final aging3dCount = widget.allItems
        .where((i) => _matchesTimeframe(i, 'Older than 3 Days', now))
        .length;
    final activeQueues =
        math.max(0, widget.domainCounts.length - (widget.domainCounts.containsKey('All') ? 1 : 0));

    final kpiScopedItems = _applyKpiScope(widget.filteredItems, now);
    final gridFilteredSorted = _applyGridFiltersAndSort(kpiScopedItems, now);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final isMobile = width < 640;
          final isTablet = width >= 640 && width < 1080;
          final pagePad = isMobile ? 12.0 : (isTablet ? 16.0 : 20.0);

          final viewToggle = _buildViewToggle(isDark);

          return RefreshIndicator(
            onRefresh: widget.onRefresh,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(pagePad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PlatformPageHeader(
                  eyebrow: widget.eyebrow,
                  title: widget.title,
                  subtitle: widget.subtitle,
                  icon: Icons.approval_rounded,
                  isLoading: widget.loading,
                  onRefresh: widget.onRefresh,
                  actions: [
                    PlatformPageHeader.secondaryButton(
                      context: context,
                      onPressed: kpiScopedItems.isEmpty
                          ? null
                          : () => _exportCsv(
                                widget.isGridView
                                    ? gridFilteredSorted
                                    : kpiScopedItems,
                              ),
                      icon: Icons.download_rounded,
                      label: 'Export CSV',
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Interactive KPI Dashboard Row (4 cards on Desktop, 2 on Tablet, 1 on Mobile)
                _buildKpiStrip(
                  isDark: isDark,
                  total: widget.allItems.length,
                  activeQueues: activeQueues,
                  highCount: highCount,
                  recent48Count: recent48Count,
                  aging3dCount: aging3dCount,
                ),
                const SizedBox(height: 14),

                // Queue Breakdown Filter Pills
                _buildQueuePillsRow(isDark, primary),
                const SizedBox(height: 14),

                if (widget.error != null)
                  PlatformSectionCard(
                    title: 'Unable to load pending approvals',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded,
                              color: Color(0xFFEF4444)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.error!,
                              style: const TextStyle(color: Color(0xFFEF4444)),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: widget.onRefresh,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (!widget.loading && widget.allItems.isEmpty)
                  PlatformSectionCard(
                    title: 'All caught up',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981)
                                    .withValues(alpha: 0.12),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.verified_rounded,
                                size: 36,
                                color: Color(0xFF10B981),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              widget.emptySubtitle,
                              textAlign: TextAlign.center,
                              style: GoogleFonts.outfit(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            viewToggle,
                          ],
                        ),
                      ),
                    ),
                  )
                else if (widget.isGridView)
                  _buildPaginatedCardGridSection(
                    context: context,
                    items: gridFilteredSorted,
                    now: now,
                    isDark: isDark,
                    width: width,
                    pagePad: pagePad,
                    viewToggle: viewToggle,
                  )
                else
                  _buildCustomCommonGridTable(
                    context: context,
                    items: kpiScopedItems,
                    now: now,
                    isDark: isDark,
                    viewToggle: viewToggle,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildViewToggle(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ViewModeChip(
            key: const ValueKey('approvals_view_toggle_list'),
            icon: Icons.table_rows_rounded,
            label: 'Table',
            selected: !widget.isGridView,
            isDark: isDark,
            onTap: () => widget.onViewModeChanged(false),
          ),
          const SizedBox(width: 2),
          _ViewModeChip(
            key: const ValueKey('approvals_view_toggle_grid'),
            icon: Icons.grid_view_rounded,
            label: 'Grid',
            selected: widget.isGridView,
            isDark: isDark,
            onTap: () => widget.onViewModeChanged(true),
          ),
        ],
      ),
    );
  }

  Widget _buildKpiStrip({
    required bool isDark,
    required int total,
    required int activeQueues,
    required int highCount,
    required int recent48Count,
    required int aging3dCount,
  }) {
    final safeDenom = total > 0 ? total : 1;
    final cards = [
      _ApprovalKpiCard(
        label: 'Total Pending',
        value: '$total',
        sublabel: '$activeQueues active queue${activeQueues == 1 ? '' : 's'}',
        sharePct: total > 0 ? 100 : 0,
        icon: Icons.pending_actions_rounded,
        color: const Color(0xFF6366F1),
        selected: _kpiScope == 'All',
        isDark: isDark,
        onTap: () => setState(() {
          _kpiScope = 'All';
          _gridPage = 1;
        }),
      ),
      _ApprovalKpiCard(
        label: 'Urgent Priority',
        value: '$highCount',
        sublabel: 'Priority escalations',
        sharePct: ((highCount * 100) / safeDenom).round(),
        icon: Icons.priority_high_rounded,
        color: const Color(0xFFEF4444),
        selected: _kpiScope == 'HIGH_PRIORITY',
        isDark: isDark,
        onTap: () => setState(() {
          _kpiScope = _kpiScope == 'HIGH_PRIORITY' ? 'All' : 'HIGH_PRIORITY';
          _gridPage = 1;
        }),
      ),
      _ApprovalKpiCard(
        label: 'Recent (48h)',
        value: '$recent48Count',
        sublabel: 'Fresh submissions',
        sharePct: ((recent48Count * 100) / safeDenom).round(),
        icon: Icons.bolt_rounded,
        color: const Color(0xFFF59E0B),
        selected: _kpiScope == 'RECENT_48H',
        isDark: isDark,
        onTap: () => setState(() {
          _kpiScope = _kpiScope == 'RECENT_48H' ? 'All' : 'RECENT_48H';
          _gridPage = 1;
        }),
      ),
      _ApprovalKpiCard(
        label: 'Aging (> 3 Days)',
        value: '$aging3dCount',
        sublabel: 'Needs SLA attention',
        sharePct: ((aging3dCount * 100) / safeDenom).round(),
        icon: Icons.hourglass_bottom_rounded,
        color: const Color(0xFF0EA5E9),
        selected: _kpiScope == 'AGING_3D',
        isDark: isDark,
        onTap: () => setState(() {
          _kpiScope = _kpiScope == 'AGING_3D' ? 'All' : 'AGING_3D';
          _gridPage = 1;
        }),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1120 ? 4 : (w >= 330 ? 2 : 1);
        final gap = w >= 620 ? 12.0 : 10.0;
        final cardW = cols == 1 ? w : (w - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: cards
              .map((card) => SizedBox(width: cardW, child: card))
              .toList(),
        );
      },
    );
  }

  Widget _buildQueuePillsRow(bool isDark, Color primary) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.layers_outlined, size: 15, color: primary),
              const SizedBox(width: 6),
              Text(
                'Queues:',
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                ),
              ),
            ],
          ),
          ...widget.domainCounts.entries.map((entry) {
            final active = widget.selectedDomain == entry.key;
            return InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () {
                setState(() => _gridPage = 1);
                widget.onSelectDomain(entry.key);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: active
                      ? primary.withValues(alpha: isDark ? 0.24 : 0.12)
                      : (isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFF8FAFC)),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active
                        ? primary
                        : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (active) ...[
                      Icon(Icons.check_rounded, size: 13, color: primary),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      '${entry.key} (${entry.value})',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active
                            ? (isDark ? Colors.white : primary)
                            : (isDark
                                ? const Color(0xFFCBD5E1)
                                : const Color(0xFF334155)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildCustomCommonGridTable({
    required BuildContext context,
    required List<Map<String, dynamic>> items,
    required DateTime now,
    required bool isDark,
    required Widget viewToggle,
  }) {
    final statusOptions = items
        .map((e) => '${e['status'] ?? 'Pending'}'.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    return CommonGrid<Map<String, dynamic>>(
      title: 'Approval Queue (${items.length})',
      items: items,
      loading: widget.loading,
      disableVerticalScroll: true,
      enableSelection: widget.canDecide,
      enableColumnResize: true,
      storageKey: 'approvals_inbox_common_grid_v2',
      minRowHeight: 58.0,
      defaultPageSize: 10,
      selectionResetVersion: _tableSelectionResetVersion,
      hasActiveFilters:
          widget.selectedDomain != 'All' || _kpiScope != 'All',
      onResetFilters: _resetAllViewState,
      onRefresh: widget.onRefresh,
      itemKey: _approvalItemKey,
      searchHint: widget.searchHint,
      searchMatcher: (item) => [
        _approvalTitle(item),
        _approvalSubtitle(item),
        widget.domainLabelOf(item),
        '${item['requester_name'] ?? ''}',
        '${item['requester_email'] ?? ''}',
        '${item['institute_name'] ?? ''}',
        '${item['priority'] ?? ''}',
        '${item['status'] ?? ''}',
      ].join(' '),
      filters: [
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Priority',
          options: const ['Urgent & High', 'Normal / Medium', 'Low'],
          filterFn: _matchesPriorityBucket,
        ),
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Submitted',
          options: const [
            'Today',
            'Last 48 Hours',
            'Last 7 Days',
            'Older than 3 Days',
          ],
          filterFn: (item, sel) => _matchesTimeframe(item, sel, now),
        ),
        if (statusOptions.length > 1)
          CommonGridFilter<Map<String, dynamic>>(
            label: 'Status',
            options: statusOptions,
            filterFn: (item, sel) =>
                '${item['status'] ?? 'Pending'}'.trim().toLowerCase() ==
                sel.toLowerCase(),
          ),
      ],
      extraCommandActions: [viewToggle],
      bulkActions: widget.canDecide
          ? (ctx, selected) => [
                FilledButton.icon(
                  onPressed: widget.busy
                      ? null
                      : () => _handleBulkAction(selected, true),
                  icon: const Icon(Icons.done_all_rounded, size: 15),
                  label: Text('Approve Selected (${selected.length})'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: widget.busy
                      ? null
                      : () => _handleBulkAction(selected, false),
                  icon: const Icon(Icons.close_rounded, size: 15),
                  label: Text('Reject Selected (${selected.length})'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFEF4444),
                    side: const BorderSide(color: Color(0xFFEF4444)),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
              ]
          : null,
      onRowTap: widget.onInspect,
      columns: [
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Request & Reference',
          width: 310,
          minWidth: 200,
          sortKey: 'title',
          compare: (a, b) => _approvalTitle(a)
              .toLowerCase()
              .compareTo(_approvalTitle(b).toLowerCase()),
          cellBuilder: (item) {
            final titleText = _approvalTitle(item);
            final subtitleText = _approvalSubtitle(item);
            final style = approvalStyleForDomain('${item['domain'] ?? ''}');
            return Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: style.color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(style.icon, size: 17, color: style.color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        titleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitleText.isNotEmpty
                            ? subtitleText
                            : 'Awaiting administrative decision',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Queue / Domain',
          width: 155,
          minWidth: 120,
          sortKey: 'domain',
          compare: (a, b) => widget
              .domainLabelOf(a)
              .toLowerCase()
              .compareTo(widget.domainLabelOf(b).toLowerCase()),
          cellBuilder: (item) => _buildDomainPill(item),
        ),
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Priority',
          width: 110,
          minWidth: 88,
          sortKey: 'priority',
          compare: (a, b) => _priorityWeight('${a['priority'] ?? ''}')
              .compareTo(_priorityWeight('${b['priority'] ?? ''}')),
          cellBuilder: (item) => _buildPriorityPill(item, isDark),
        ),
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Requester',
          width: 165,
          minWidth: 120,
          sortKey: 'requester',
          compare: (a, b) => '${a['requester_name'] ?? ''}'
              .toLowerCase()
              .compareTo('${b['requester_name'] ?? ''}'.toLowerCase()),
          cellBuilder: (item) {
            final requester = '${item['requester_name'] ?? ''}'.trim();
            final email =
                '${item['requester_email'] ?? item['institute_name'] ?? ''}'
                    .trim();
            final display = requester.isNotEmpty
                ? requester
                : (email.isNotEmpty ? email : 'System / Partner');
            final initial = display[0].toUpperCase();
            return Row(
              children: [
                CircleAvatar(
                  radius: 12,
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.14),
                  child: Text(
                    initial,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFFE2E8F0)
                              : const Color(0xFF1E293B),
                        ),
                      ),
                      if (requester.isNotEmpty && email.isNotEmpty)
                        Text(
                          email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Submitted',
          width: 125,
          minWidth: 100,
          sortKey: 'created_at',
          compare: (a, b) {
            final da =
                _approvalCreatedAt(a) ?? DateTime.fromMillisecondsSinceEpoch(0);
            final db =
                _approvalCreatedAt(b) ?? DateTime.fromMillisecondsSinceEpoch(0);
            return da.compareTo(db);
          },
          cellBuilder: (item) {
            final dt = _approvalCreatedAt(item);
            final dateStr = '${item['created_at'] ?? ''}'.split('T').first;
            final age = _relativeAgeLabel(dt, now);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  dateStr.isNotEmpty ? dateStr : '—',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? const Color(0xFFE2E8F0)
                        : const Color(0xFF1E293B),
                  ),
                ),
                if (age.isNotEmpty)
                  Text(
                    age,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
              ],
            );
          },
        ),
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Status',
          width: 112,
          minWidth: 92,
          sortKey: 'status',
          compare: (a, b) => '${a['status'] ?? 'Pending'}'
              .compareTo('${b['status'] ?? 'Pending'}'),
          cellBuilder: (item) =>
              PlatformStatusBadge('${item['status'] ?? 'Pending'}'),
        ),
        CommonGridColumn<Map<String, dynamic>>(
          label: 'Actions',
          width: 245,
          minWidth: 230,
          resizable: false,
          cellBuilder: (item) => Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _buildActionButtons(item, compact: true),
          ),
        ),
      ],
      mobileCardBuilder: (ctx, item) =>
          _buildGridCard(context: ctx, item: item, now: now, isDark: isDark, showCheckbox: false),
    );
  }

  Widget _buildPaginatedCardGridSection({
    required BuildContext context,
    required List<Map<String, dynamic>> items,
    required DateTime now,
    required bool isDark,
    required double width,
    required double pagePad,
    required Widget viewToggle,
  }) {
    final theme = Theme.of(context);
    final totalItems = items.length;
    final totalPages =
        totalItems == 0 ? 1 : ((totalItems + _gridPageSize - 1) ~/ _gridPageSize);
    final safePage = _gridPage.clamp(1, totalPages);
    final startIdx = totalItems == 0 ? 0 : (safePage - 1) * _gridPageSize;
    final endIdx = math.min(startIdx + _gridPageSize, totalItems);
    final pageItems =
        totalItems == 0 ? <Map<String, dynamic>>[] : items.sublist(startIdx, endIdx);

    final statusOpts = widget.allItems
        .map((e) => '${e['status'] ?? 'Pending'}'.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final selectedItems = items
        .where((it) => _gridSelectedKeys.contains(_approvalItemKey(it)))
        .toList();

    final commandBg =
        isDark ? const Color(0xFF18181F) : const Color(0xFFF8F9FA);
    final surfaceBg = isDark ? const Color(0xFF1E1E24) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF2E2E38) : Colors.grey.shade200;

    return Card(
      elevation: 0,
      color: surfaceBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Command Bar matching CommonGrid
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: commandBg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(10)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (ctx, c) {
                    final titleRow = Row(
                      children: [
                        Flexible(
                          child: Text(
                            'Approval Cards (${items.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.outfit(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1E293B),
                            ),
                          ),
                        ),
                        if (selectedItems.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          InkWell(
                            onTap: () =>
                                setState(() => _gridSelectedKeys.clear()),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: theme.colorScheme.primary
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${selectedItems.length} selected • Clear',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(Icons.close_rounded,
                                      size: 13,
                                      color: theme.colorScheme.primary),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    );

                    final rightActions = Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.canDecide && pageItems.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () {
                              setState(() {
                                final allPageSelected = pageItems.every(
                                  (e) => _gridSelectedKeys
                                      .contains(_approvalItemKey(e)),
                                );
                                if (allPageSelected) {
                                  for (final e in pageItems) {
                                    _gridSelectedKeys
                                        .remove(_approvalItemKey(e));
                                  }
                                } else {
                                  for (final e in pageItems) {
                                    _gridSelectedKeys.add(_approvalItemKey(e));
                                  }
                                }
                              });
                            },
                            icon: const Icon(Icons.select_all_rounded, size: 15),
                            label: Text(
                              pageItems.every((e) => _gridSelectedKeys
                                      .contains(_approvalItemKey(e)))
                                  ? 'Unselect Page'
                                  : 'Select Page',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 32),
                            ),
                          ),
                        viewToggle,
                      ],
                    );

                    if (c.maxWidth < 560) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          titleRow,
                          const SizedBox(height: 8),
                          Align(
                              alignment: Alignment.centerRight,
                              child: rightActions),
                        ],
                      );
                    }
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(child: titleRow),
                        const SizedBox(width: 12),
                        rightActions,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: width < 640 ? double.infinity : 250,
                      height: 34,
                      child: TextField(
                        controller: widget.searchCtrl,
                        onChanged: (v) {
                          setState(() => _gridPage = 1);
                          widget.onSearchChanged(v);
                        },
                        style: GoogleFonts.dmSans(fontSize: 12),
                        decoration: InputDecoration(
                          hintText: widget.searchHint,
                          hintStyle: GoogleFonts.dmSans(
                              fontSize: 12, color: Colors.grey),
                          prefixIcon: const Icon(Icons.search,
                              size: 16, color: Colors.grey),
                          suffixIcon: widget.searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close,
                                      size: 14, color: Colors.grey),
                                  padding: EdgeInsets.zero,
                                  onPressed: () {
                                    widget.searchCtrl.clear();
                                    setState(() => _gridPage = 1);
                                    widget.onSearchChanged('');
                                  },
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                              vertical: 0, horizontal: 8),
                          filled: true,
                          fillColor:
                              isDark ? const Color(0xFF262633) : Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(
                              color: isDark
                                  ? const Color(0xFF3A3A4A)
                                  : Colors.grey.shade300,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(
                              color: isDark
                                  ? const Color(0xFF3A3A4A)
                                  : Colors.grey.shade300,
                            ),
                          ),
                        ),
                      ),
                    ),
                    _buildCompactDropdown(
                      label: 'Priority',
                      value: _gridPriorityFilter,
                      options: const [
                        'All',
                        'Urgent & High',
                        'Normal / Medium',
                        'Low',
                      ],
                      isDark: isDark,
                      onChanged: (val) => setState(() {
                        _gridPriorityFilter = val;
                        _gridPage = 1;
                      }),
                    ),
                    _buildCompactDropdown(
                      label: 'Submitted',
                      value: _gridTimeframeFilter,
                      options: const [
                        'All',
                        'Today',
                        'Last 48 Hours',
                        'Last 7 Days',
                        'Older than 3 Days',
                      ],
                      isDark: isDark,
                      onChanged: (val) => setState(() {
                        _gridTimeframeFilter = val;
                        _gridPage = 1;
                      }),
                    ),
                    if (statusOpts.length > 1)
                      _buildCompactDropdown(
                        label: 'Status',
                        value: _gridStatusFilter,
                        options: ['All', ...statusOpts],
                        isDark: isDark,
                        onChanged: (val) => setState(() {
                          _gridStatusFilter = val;
                          _gridPage = 1;
                        }),
                      ),
                    _buildCompactDropdown(
                      label: 'Sort',
                      value: _gridSortOption,
                      options: const [
                        'Default Order',
                        'Newest First',
                        'Oldest First',
                        'Highest Priority',
                        'Title A-Z',
                        'Queue A-Z',
                      ],
                      showPrefixWhenAll: true,
                      isDark: isDark,
                      onChanged: (val) => setState(() {
                        _gridSortOption = val;
                        _gridPage = 1;
                      }),
                    ),
                    OutlinedButton.icon(
                      onPressed: _resetAllViewState,
                      icon: const Icon(Icons.filter_alt_off_rounded, size: 14),
                      label: const Text('Reset Filters',
                          style: TextStyle(fontSize: 11.5)),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    if (selectedItems.isNotEmpty && widget.canDecide) ...[
                      FilledButton.icon(
                        onPressed: widget.busy
                            ? null
                            : () => _handleBulkAction(selectedItems, true),
                        icon: const Icon(Icons.done_all_rounded, size: 14),
                        label: Text(
                            'Approve Selected (${selectedItems.length})'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.busy
                            ? null
                            : () => _handleBulkAction(selectedItems, false),
                        icon: const Icon(Icons.close_rounded, size: 14),
                        label:
                            Text('Reject Selected (${selectedItems.length})'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFEF4444),
                          side: const BorderSide(color: Color(0xFFEF4444)),
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (widget.loading)
            const LinearProgressIndicator(
                minHeight: 2, backgroundColor: Colors.transparent),
          Divider(height: 1, color: borderColor),
          if (pageItems.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.filter_list_off_rounded,
                        size: 36,
                        color: isDark
                            ? Colors.grey.shade600
                            : Colors.grey.shade400),
                    const SizedBox(height: 8),
                    Text(
                      'No approvals match the current filters.',
                      style: GoogleFonts.dmSans(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.all(14),
              child: LayoutBuilder(
                builder: (ctx, c) {
                  final gridW = c.maxWidth;
                  final cols = width >= 1080 ? 3 : (width >= 640 ? 2 : 1);
                  const gap = 14.0;
                  final cardW = cols == 1
                      ? gridW
                      : ((gridW - (cols - 1) * gap) / cols).floorToDouble();
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: pageItems.map((item) {
                      return SizedBox(
                        width: cardW,
                        child: _buildGridCard(
                          context: context,
                          item: item,
                          now: now,
                          isDark: isDark,
                          showCheckbox: widget.canDecide,
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ),
          Divider(height: 1, color: borderColor),
          Container(
            color: commandBg,
            child: AppPaginationBar(
              currentPage: safePage,
              totalItems: totalItems,
              pageSize: _gridPageSize,
              currentItemCount: pageItems.length,
              pageSizes: const [5, 10, 25, 50, 100],
              itemLabel: 'items',
              isLoading: widget.loading,
              showContainer: false,
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              onPageChanged: (p) => setState(() => _gridPage = p),
              onPageSizeChanged: (sz) => setState(() {
                _gridPageSize = sz;
                _gridPage = 1;
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactDropdown({
    required String label,
    required String value,
    required List<String> options,
    required bool isDark,
    required ValueChanged<String> onChanged,
    bool showPrefixWhenAll = false,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    final highlighted = value != 'All' && value != 'Default Order';
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF262633) : Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlighted
              ? primary
              : (isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: value,
          dropdownWidth: 210,
          compact: true,
          isDense: true,
          dropdownColor: isDark ? const Color(0xFF262633) : Colors.white,
          style: GoogleFonts.dmSans(
            fontSize: 12,
            color: highlighted
                ? primary
                : (isDark ? Colors.white : Colors.black87),
            fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
          ),
          items: options.map((opt) {
            final text = (opt == 'All' || showPrefixWhenAll)
                ? '$label: $opt'
                : opt;
            return DropdownMenuItem<String>(
              value: opt,
              child: Text(text),
            );
          }).toList(),
          onChanged: (val) {
            if (val != null) onChanged(val);
          },
        ),
      ),
    );
  }

  Widget _buildDomainPill(Map<String, dynamic> item) {
    final rawDom = '${item['domain'] ?? ''}'.trim();
    final dom = widget.domainLabelOf(item);
    final style = approvalStyleForDomain(rawDom);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, size: 13.5, color: style.color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              dom,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: style.color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriorityPill(Map<String, dynamic> item, bool isDark) {
    final raw = '${item['priority'] ?? 'normal'}'.trim().toUpperCase();
    final isHigh = _isHighPriorityValue(raw);
    final isLow = raw == 'LOW';
    final color = isHigh
        ? const Color(0xFFEF4444)
        : (isLow ? const Color(0xFF64748B) : const Color(0xFFF59E0B));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.11),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        raw.isEmpty ? 'NORMAL' : raw,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildGridCard({
    required BuildContext context,
    required Map<String, dynamic> item,
    required DateTime now,
    required bool isDark,
    required bool showCheckbox,
  }) {
    final style = approvalStyleForDomain('${item['domain'] ?? ''}');
    final titleText = _approvalTitle(item);
    final subtitleText = _approvalSubtitle(item);
    final requester = '${item['requester_name'] ?? ''}'.trim();
    final created = '${item['created_at'] ?? ''}'.split('T').first;
    final age = _relativeAgeLabel(_approvalCreatedAt(item), now);
    final priority = '${item['priority'] ?? ''}'.trim().toLowerCase();
    final isHigh = _isHighPriorityValue(priority);
    final itemKey = _approvalItemKey(item);
    final isSelected = _gridSelectedKeys.contains(itemKey);

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          width: isSelected ? 1.5 : 1,
          color: isSelected
              ? Theme.of(context).colorScheme.primary
              : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border(top: BorderSide(color: style.color, width: 3)),
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (showCheckbox) ...[
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Checkbox(
                      value: isSelected,
                      visualDensity: VisualDensity.compact,
                      onChanged: (val) => setState(() {
                        if (val == true) {
                          _gridSelectedKeys.add(itemKey);
                        } else {
                          _gridSelectedKeys.remove(itemKey);
                        }
                      }),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(child: _buildDomainPill(item)),
                const SizedBox(width: 6),
                if (isHigh)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      priority.toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFFEF4444),
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  )
                else if (age.isNotEmpty)
                  Text(
                    age,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 11),
            Text(
              titleText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitleText.isNotEmpty
                  ? subtitleText
                  : 'Awaiting administrative decision',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF64748B),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (requester.isNotEmpty) ...[
                  Icon(
                    Icons.person_outline_rounded,
                    size: 13.5,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      requester,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFF475569),
                      ),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (created.isNotEmpty)
                  Text(
                    created,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(
              height: 1,
              color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: _buildActionButtons(item, compact: true),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildActionButtons(
    Map<String, dynamic> item, {
    required bool compact,
  }) {
    final padding = compact
        ? const EdgeInsets.symmetric(horizontal: 10, vertical: 7)
        : null;
    final minSize = compact ? const Size(0, 32) : null;

    return [
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: padding,
          minimumSize: minSize,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () => widget.onInspect(item),
        child: const Text('Inspect'),
      ),
      if (widget.canDecide) ...[
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFEF4444),
            side: const BorderSide(color: Color(0xFFEF4444)),
            padding: padding,
            minimumSize: minSize,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: widget.busy ? null : () => widget.onReject(item),
          child: const Text('Reject'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF10B981),
            padding: padding,
            minimumSize: minSize,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: widget.busy ? null : () => widget.onApprove(item),
          child: const Text('Approve'),
        ),
      ],
    ];
  }
}

class _ApprovalKpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String sublabel;
  final int sharePct;
  final IconData icon;
  final Color color;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _ApprovalKpiCard({
    required this.label,
    required this.value,
    required this.sublabel,
    required this.sharePct,
    required this.icon,
    required this.color,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? color.withValues(alpha: isDark ? 0.14 : 0.06)
        : (isDark ? const Color(0xFF111827) : Colors.white);
    final borderColor = selected
        ? color
        : (isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0));

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor, width: selected ? 1.5 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: color, size: 18),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 12,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$sharePct%',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: (sharePct.clamp(0, 100)) / 100.0,
                minHeight: 4,
                backgroundColor:
                    isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              sublabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.dmSans(
                fontSize: 11,
                color: isDark
                    ? const Color(0xFF64748B)
                    : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewModeChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _ViewModeChip({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? (isDark ? const Color(0xFF0F172A) : Colors.white)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected
                  ? primary
                  : (isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B)),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? (isDark ? Colors.white : const Color(0xFF0F172A))
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
