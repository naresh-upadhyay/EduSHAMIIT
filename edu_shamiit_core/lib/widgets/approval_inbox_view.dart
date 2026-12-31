import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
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
  final title =
      '${item['title'] ?? item['module_name'] ?? item['session_code'] ?? item['request_code'] ?? item['id'] ?? 'Approval Item'}';
  final sub =
      '${item['subtitle'] ?? item['reason'] ?? item['requester_email'] ?? item['institute_name'] ?? ''}'
          .trim();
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

/// Shared responsive List + Grid approval inbox view for mobile, tablet & desktop.
class ResponsiveApprovalInboxView extends StatelessWidget {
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
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasFilters = searchQuery.isNotEmpty || selectedDomain != 'All';

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final isMobile = width < 640;
          final isTablet = width >= 640 && width < 1080;
          final pagePad = isMobile ? 12.0 : (isTablet ? 16.0 : 20.0);
          final contentWidth = (width - pagePad * 2).clamp(240.0, double.infinity);

          final viewToggle = Container(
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
                  icon: Icons.view_agenda_rounded,
                  label: 'List',
                  selected: !isGridView,
                  isDark: isDark,
                  onTap: () => onViewModeChanged(false),
                ),
                const SizedBox(width: 2),
                _ViewModeChip(
                  key: const ValueKey('approvals_view_toggle_grid'),
                  icon: Icons.grid_view_rounded,
                  label: 'Grid',
                  selected: isGridView,
                  isDark: isDark,
                  onTap: () => onViewModeChanged(true),
                ),
              ],
            ),
          );

          final resetBtn = hasFilters
              ? OutlinedButton.icon(
                  onPressed: onResetFilters,
                  icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                  label: const Text('Reset Filters'),
                )
              : null;

          final searchField = TextField(
            controller: searchCtrl,
            onChanged: onSearchChanged,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: searchQuery.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () {
                        searchCtrl.clear();
                        onSearchChanged('');
                      },
                    )
                  : null,
              hintText: searchHint,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              isDense: true,
            ),
          );

          return RefreshIndicator(
            onRefresh: onRefresh,
            child: ListView(
              padding: EdgeInsets.all(pagePad),
              children: [
                PlatformPageHeader(
                  eyebrow: eyebrow,
                  title: title,
                  subtitle: subtitle,
                  icon: Icons.approval_rounded,
                  isLoading: loading,
                  onRefresh: onRefresh,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: domainCounts.entries.map((entry) {
                    final active = selectedDomain == entry.key;
                    return ChoiceChip(
                      selected: active,
                      label: Text('${entry.key} (${entry.value})'),
                      onSelected: (_) => onSelectDomain(entry.key),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                if (isMobile)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          viewToggle,
                          const Spacer(),
                          if (resetBtn != null) resetBtn,
                        ],
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(child: searchField),
                      const SizedBox(width: 10),
                      viewToggle,
                      if (resetBtn != null) ...[
                        const SizedBox(width: 10),
                        resetBtn,
                      ],
                    ],
                  ),
                const SizedBox(height: 16),
                if (loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (error != null)
                  PlatformSectionCard(
                    title: 'Unable to load pending approvals',
                    child: Text(
                      error!,
                      style: const TextStyle(color: Color(0xFFEF4444)),
                    ),
                  )
                else if (filteredItems.isEmpty)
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
                              emptySubtitle,
                              textAlign: TextAlign.center,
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
                else if (isGridView)
                  _buildGrid(
                    context: context,
                    isDark: isDark,
                    width: width,
                    contentWidth: contentWidth,
                  )
                else
                  ...filteredItems.map(
                    (item) => _buildListCard(
                      context: context,
                      item: item,
                      isDark: isDark,
                      isMobile: contentWidth < 860,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildGrid({
    required BuildContext context,
    required bool isDark,
    required double width,
    required double contentWidth,
  }) {
    final cols = width >= 1080 ? 3 : (width >= 640 ? 2 : 1);
    const gap = 14.0;
    final cardWidth = cols == 1
        ? contentWidth
        : ((contentWidth - (cols - 1) * gap) / cols).floorToDouble();

    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: filteredItems.map((item) {
        return SizedBox(
          width: cardWidth,
          child: _buildGridCard(context: context, item: item, isDark: isDark),
        );
      }).toList(),
    );
  }

  Widget _buildGridCard({
    required BuildContext context,
    required Map<String, dynamic> item,
    required bool isDark,
  }) {
    final rawDom = '${item['domain'] ?? ''}'.trim();
    final dom = domainLabelOf(item);
    final style = approvalStyleForDomain(rawDom);
    final titleText =
        '${item['title'] ?? item['module_name'] ?? item['session_code'] ?? item['request_code'] ?? item['id']}';
    final subtitleText =
        '${item['subtitle'] ?? item['reason'] ?? item['requester_email'] ?? item['institute_name'] ?? ''}'
            .trim();
    final requester = '${item['requester_name'] ?? ''}'.trim();
    final created = '${item['created_at'] ?? ''}'.split('T').first;
    final priority = '${item['priority'] ?? ''}'.trim().toLowerCase();
    final isHighPriority =
        priority == 'high' || priority == 'urgent' || priority == 'critical';

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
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
                  ),
                ),
                const SizedBox(width: 6),
                if (isHighPriority)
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
                else if (created.isNotEmpty)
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
            const SizedBox(height: 6),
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
                if (isHighPriority && created.isNotEmpty)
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

  Widget _buildListCard({
    required BuildContext context,
    required Map<String, dynamic> item,
    required bool isDark,
    required bool isMobile,
  }) {
    final rawDom = '${item['domain'] ?? ''}'.trim();
    final dom = domainLabelOf(item);
    final style = approvalStyleForDomain(rawDom);
    final titleText =
        '${item['title'] ?? item['module_name'] ?? item['session_code'] ?? item['request_code'] ?? item['id']}';
    final subtitleText =
        '${item['subtitle'] ?? item['reason'] ?? item['requester_email'] ?? item['institute_name'] ?? ''}'
            .trim();
    final requester = '${item['requester_name'] ?? ''}'.trim();
    final created = '${item['created_at'] ?? ''}'.split('T').first;
    final priority = '${item['priority'] ?? ''}'.trim().toLowerCase();
    final isHighPriority =
        priority == 'high' || priority == 'urgent' || priority == 'critical';

    final domainBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, size: 14, color: style.color),
          const SizedBox(width: 6),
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

    final metaLine = [
      if (subtitleText.isNotEmpty) subtitleText,
      if (requester.isNotEmpty) 'By $requester',
      if (created.isNotEmpty) 'Raised $created',
    ].join(' • ');

    final actionButtons = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: _buildActionButtons(item, compact: false),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(isMobile ? 12 : 14),
        child: isMobile
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: domainBadge),
                      if (isHighPriority) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444)
                                .withValues(alpha: 0.12),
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
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    titleText,
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                  if (metaLine.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        metaLine,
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
                  const SizedBox(height: 10),
                  actionButtons,
                ],
              )
            : Row(
                children: [
                  domainBadge,
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              titleText,
                              style: GoogleFonts.outfit(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                              ),
                            ),
                            if (isHighPriority)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEF4444)
                                      .withValues(alpha: 0.12),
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
                              ),
                          ],
                        ),
                        if (metaLine.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              metaLine,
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
                  const SizedBox(width: 12),
                  actionButtons,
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
        ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
        : null;
    final minSize = compact ? const Size(0, 34) : null;

    return [
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: padding,
          minimumSize: minSize,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () => onInspect(item),
        child: const Text('Inspect'),
      ),
      if (canDecide) ...[
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFEF4444),
            side: const BorderSide(color: Color(0xFFEF4444)),
            padding: padding,
            minimumSize: minSize,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: busy ? null : () => onReject(item),
          child: const Text('Reject'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF10B981),
            padding: padding,
            minimumSize: minSize,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: busy ? null : () => onApprove(item),
          child: const Text('Approve'),
        ),
      ],
    ];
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
