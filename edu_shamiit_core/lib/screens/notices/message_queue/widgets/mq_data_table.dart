import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../utils/download_helper.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../../library/widgets/dialogs/premium_date_range_dialog.dart';
import '../models/message_queue_models.dart';
import '../providers/message_queue_provider.dart';
import '../services/message_queue_api_service.dart';
import 'dialogs/compose_message_dialog.dart';
import 'dialogs/message_detail_dialog.dart';
import '../../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class MqDataTable extends ConsumerStatefulWidget {
  final VoidCallback? onOpenAnalytics;
  final VoidCallback? onOpenSchedules;
  final VoidCallback? onOpenFailedDeadLetter;

  const MqDataTable({
    super.key,
    this.onOpenAnalytics,
    this.onOpenSchedules,
    this.onOpenFailedDeadLetter,
  });

  @override
  ConsumerState<MqDataTable> createState() => _MqDataTableState();
}

class _MqDataTableState extends ConsumerState<MqDataTable> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final statusOptions = <LookupOption>[
      const LookupOption(
          code: 'PENDING_QUEUE', label: 'Pending / In Queue (Default)'),
      const LookupOption(code: 'ALL', label: 'All Statuses'),
      const LookupOption(code: 'DELIVERED_ALL', label: 'Delivered & Read'),
      const LookupOption(code: 'FAILED_OR_DLQ', label: 'Failed & Dead Letter'),
      ...(state.lookups['COMM_MESSAGE_STATUS'] ?? []),
    ];
    final audienceOptions = <LookupOption>[
      const LookupOption(code: 'ALL', label: 'Audience: All'),
      ...(state.lookups['COMM_AUDIENCE_TYPE'] ?? []),
    ];
    final frequencyOptions = <LookupOption>[
      const LookupOption(code: 'ALL', label: 'Frequency: All'),
      ...(state.lookups['COMM_FREQUENCY'] ?? []),
    ];
    final modeOptions = <LookupOption>[
      const LookupOption(code: 'ALL', label: 'Schedule: All'),
      ...(state.lookups['COMM_DELIVERY_MODE'] ?? []),
    ];
    final messageTypeOptions = <LookupOption>[
      const LookupOption(code: 'ALL', label: 'Type: All'),
      ...(state.lookups['COMM_MESSAGE_TYPE'] ?? []),
    ];
    final priorityOptions = <LookupOption>[
      const LookupOption(code: 'ALL', label: 'Priority: All'),
      ...(state.lookups['COMM_PRIORITY'] ?? []),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Row
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Message Queue',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  Text(
                    'View, configure, schedule and manage all outgoing messages (Email, SMS, WhatsApp, In-App, etc.).',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.onOpenFailedDeadLetter != null)
                    OutlinedButton.icon(
                      onPressed: widget.onOpenFailedDeadLetter,
                      icon: const Icon(Icons.report_gmailerrorred_rounded,
                          size: 15, color: Color(0xFFEF4444)),
                      label: Text('Dead Letter (${state.kpis.deadLetter})',
                          style: const TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  if (widget.onOpenSchedules != null)
                    OutlinedButton.icon(
                      onPressed: widget.onOpenSchedules,
                      icon: const Icon(Icons.event_repeat_rounded,
                          size: 15, color: Color(0xFF3B82F6)),
                      label: const Text('Schedules',
                          style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  if (widget.onOpenAnalytics != null)
                    OutlinedButton.icon(
                      onPressed: widget.onOpenAnalytics,
                      icon: const Icon(Icons.insights_rounded,
                          size: 15, color: Color(0xFF10B981)),
                      label: const Text('Cost & Analytics',
                          style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ElevatedButton.icon(
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (ctx) => const ComposeMessageDialog(),
                      );
                    },
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Compose Message',
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Search + Toolbar Buttons
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 720;
              final searchField = Container(
                height: 38,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFCBD5E1)),
                ),
                child: TextField(
                  controller: _searchController,
                  onChanged: notifier.setSearchQuery,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search by title, receiver, message, queue ID...',
                    hintStyle: const TextStyle(fontSize: 12),
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close_rounded, size: 15),
                            onPressed: () {
                              _searchController.clear();
                              notifier.setSearchQuery('');
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    isDense: true,
                  ),
                ),
              );

              final toolButtons = Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _openAdvancedFilters(context, ref),
                    icon: const Icon(Icons.filter_list_rounded, size: 16),
                    label:
                        const Text('Filters', style: TextStyle(fontSize: 12)),
                    style: _toolBtnStyle(isDark),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openColumnsDialog(context, ref),
                    icon: const Icon(Icons.view_column_outlined, size: 16),
                    label:
                        const Text('Columns', style: TextStyle(fontSize: 12)),
                    style: _toolBtnStyle(isDark),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _exportCsv(context, state),
                    icon: const Icon(Icons.download_outlined, size: 16),
                    label: const Text('Export', style: TextStyle(fontSize: 12)),
                    style: _toolBtnStyle(isDark),
                  ),
                ],
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    searchField,
                    const SizedBox(height: 8),
                    toolButtons
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: 12),
                  toolButtons,
                ],
              );
            },
          ),
          const SizedBox(height: 10),

          // Filter Chips / Dropdowns Row
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _filterDrop(
                  label: 'Status',
                  value: statusOptions.any((s) => s.code == state.statusFilter)
                      ? state.statusFilter
                      : 'PENDING_QUEUE',
                  options: statusOptions,
                  onChanged: (v) {
                    if (v != null) notifier.setStatusFilter(v);
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                _filterDrop(
                  label: 'Type',
                  value: messageTypeOptions
                          .any((m) => m.code == state.messageTypeFilter)
                      ? state.messageTypeFilter
                      : 'ALL',
                  options: messageTypeOptions,
                  onChanged: (v) => notifier.setFilter(messageType: v),
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                _filterDrop(
                  label: 'Schedule',
                  value:
                      modeOptions.any((m) => m.code == state.scheduleModeFilter)
                          ? state.scheduleModeFilter
                          : 'ALL',
                  options: modeOptions,
                  onChanged: (v) => notifier.setFilter(scheduleMode: v),
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                _filterDrop(
                  label: 'Audience',
                  value: audienceOptions
                          .any((a) => a.code == state.recipientTypeFilter)
                      ? state.recipientTypeFilter
                      : 'ALL',
                  options: audienceOptions,
                  onChanged: (v) => notifier.setFilter(recipientType: v),
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                _filterDrop(
                  label: 'Frequency',
                  value: frequencyOptions
                          .any((f) => f.code == state.frequencyFilter)
                      ? state.frequencyFilter
                      : 'ALL',
                  options: frequencyOptions,
                  onChanged: (v) => notifier.setFilter(frequency: v),
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                _filterDrop(
                  label: 'Priority',
                  value:
                      priorityOptions.any((p) => p.code == state.priorityFilter)
                          ? state.priorityFilter
                          : 'ALL',
                  options: priorityOptions,
                  onChanged: (v) => notifier.setFilter(priority: v),
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final res = await PremiumDateRangeDialog.show(
                      context,
                      firstDate: DateTime(2024),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      initialDateRange: (state.fromDate != null && state.toDate != null)
                          ? DateTimeRange(start: state.fromDate!, end: state.toDate!)
                          : null,
                      title: 'Filter Messages by Date Range',
                    );
                    if (res == null) return;
                    if (res.isCleared) {
                      notifier.setDateRange(null, null);
                      return;
                    }
                    final range = res.toDateTimeRange();
                    if (range != null) {
                      notifier.setDateRange(range.start, range.end);
                    }
                  },
                  icon: const Icon(Icons.date_range_outlined, size: 14),
                  label: Text(
                    state.fromDate != null
                        ? '${DateFormatter.formatShortDate(state.fromDate!)} - ${DateFormatter.formatShortDate(state.toDate ?? state.fromDate!)}'
                        : 'Date Range',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  style: _toolBtnStyle(isDark),
                ),
                if (state.statusFilter != 'PENDING_QUEUE' ||
                    state.searchQuery.isNotEmpty ||
                    state.fromDate != null ||
                    state.messageTypeFilter != 'ALL' ||
                    state.scheduleModeFilter != 'ALL' ||
                    state.recipientTypeFilter != 'ALL' ||
                    state.frequencyFilter != 'ALL' ||
                    state.priorityFilter != 'ALL' ||
                    state.campusIdFilter != null ||
                    state.classFilter != null ||
                    state.sectionFilter != null ||
                    state.departmentFilter != null) ...[
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () {
                      _searchController.clear();
                      notifier.resetFilters();
                    },
                    child:
                        const Text('Reset', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ],
            ),
          ),

          // Bulk Action Toolbar
          if (state.selectedIds.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: isDark ? 0.2 : 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.4)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${state.selectedIds.length} selected',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: Theme.of(context).colorScheme.primary),
                  ),
                  _bulkBtn(
                      'Bulk Send',
                      Icons.send_rounded,
                      const Color(0xFF10B981),
                      () => _confirmBulk(context, ref, 'send_now', 'Send Now')),
                  _bulkBtn(
                      'Bulk Schedule',
                      Icons.schedule_rounded,
                      const Color(0xFF3B82F6),
                      () => _bulkSchedule(context, ref)),
                  _bulkBtn(
                      'Bulk Retry',
                      Icons.refresh_rounded,
                      const Color(0xFFF59E0B),
                      () =>
                          _confirmBulk(context, ref, 'retry', 'Retry Failed')),
                  _bulkBtn(
                      'Bulk Cancel',
                      Icons.cancel_outlined,
                      const Color(0xFFEF4444),
                      () => _confirmBulk(
                          context, ref, 'cancel', 'Cancel Messages')),
                  _bulkBtn(
                      'Delete Drafts',
                      Icons.delete_outline_rounded,
                      const Color(0xFF64748B),
                      () => _confirmBulk(
                          context, ref, 'delete_draft', 'Delete Drafts')),
                  PopupMenuButton<String>(
                    tooltip: 'Bulk Change Priority',
                    onSelected: (p) => _bulkChangePriority(context, ref, p),
                    itemBuilder: (_) => (state.lookups['COMM_PRIORITY'] ?? [])
                        .map<PopupMenuEntry<String>>((p) =>
                            PopupMenuItem<String>(
                                value: p.code,
                                child: Text('Priority: ${p.label}')))
                        .toList(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color:
                                const Color(0xFF8B5CF6).withValues(alpha: 0.4)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.flag_outlined,
                              size: 14, color: Color(0xFF8B5CF6)),
                          SizedBox(width: 5),
                          Text('Priority',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF8B5CF6),
                                  fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => notifier.toggleSelectAll(false),
                    child:
                        const Text('Clear', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),

          // Server-Side Paginated Data Table
          if (state.isLoading && state.items.isNotEmpty)
            const LinearProgressIndicator(
              minHeight: 2.5,
              backgroundColor: Colors.transparent,
            ),
          if (state.isLoading && state.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                  child: CircularProgressIndicator(
                      color: Theme.of(context).colorScheme.primary)),
            )
          else if (state.error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text('Failed to load queue: ${state.error}',
                      style: const TextStyle(color: Color(0xFFEF4444))),
                  const SizedBox(height: 10),
                  ElevatedButton(
                      onPressed: notifier.fetchMessages,
                      child: const Text('Retry')),
                ],
              ),
            )
          else if (state.items.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
              decoration: BoxDecoration(
                color:
                    isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  const Icon(Icons.mark_email_read_outlined,
                      size: 40, color: Color(0xFF64748B)),
                  const SizedBox(height: 10),
                  Text(
                    state.statusFilter == 'PENDING_QUEUE'
                        ? 'No pending or in-queue messages right now'
                        : 'No messages match the current filters',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    state.statusFilter == 'PENDING_QUEUE'
                        ? 'Successfully delivered messages are hidden by default. Select "Delivered & Read" or "All Statuses" in Status filter to inspect history.'
                        : 'Try clearing or adjusting your filter criteria.',
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B)),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ResizableDataTable(
                showCheckboxColumn: false,
                headingRowHeight: 42,
                dataRowMinHeight: 54,
                dataRowMaxHeight: 68,
                horizontalMargin: 12,
                columnSpacing: 18,
                headingRowColor: WidgetStateProperty.all(
                  isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                ),
                columns: [
                  DataColumn(
                    label: Checkbox(
                      tristate: true,
                      value: state.items.isNotEmpty &&
                              state.items.every(
                                  (i) => state.selectedIds.contains(i.id))
                          ? true
                          : (state.items
                                  .any((i) => state.selectedIds.contains(i.id))
                              ? null
                              : false),
                      onChanged: (v) {
                        final allSelected = state.items.isNotEmpty &&
                            state.items
                                .every((i) => state.selectedIds.contains(i.id));
                        notifier.toggleSelectAll(
                            !allSelected && (v == true || v == null));
                      },
                    ),
                  ),
                  if (state.visibleColumns.contains('queue_code'))
                    DataColumn(
                        label: _sortHeader(
                            'Queue ID', 'queue_code', state, notifier)),
                  if (state.visibleColumns.contains('channel'))
                    DataColumn(
                        label:
                            _sortHeader('Channel', 'channel', state, notifier)),
                  if (state.visibleColumns.contains('message_title'))
                    DataColumn(
                        label: _sortHeader(
                            'Message Title', 'message_title', state, notifier)),
                  if (state.visibleColumns.contains('message_body'))
                    const DataColumn(
                        label: Text('Message Body (Preview)',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700))),
                  if (state.visibleColumns.contains('recipient'))
                    DataColumn(
                        label: _sortHeader(
                            'Recipient', 'recipient_name', state, notifier)),
                  if (state.visibleColumns.contains('scheduled_at'))
                    DataColumn(
                        label: _sortHeader('Scheduled Date & Time',
                            'scheduled_at', state, notifier)),
                  if (state.visibleColumns.contains('frequency'))
                    const DataColumn(
                        label: Text('Frequency',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700))),
                  if (state.visibleColumns.contains('priority'))
                    DataColumn(
                        label: _sortHeader(
                            'Priority', 'priority', state, notifier)),
                  if (state.visibleColumns.contains('status'))
                    DataColumn(
                        label:
                            _sortHeader('Status', 'status', state, notifier)),
                  if (state.visibleColumns.contains('attempts'))
                    DataColumn(
                        label: _sortHeader(
                            'Attempts', 'attempt_count', state, notifier)),
                  if (state.visibleColumns.contains('actions'))
                    const DataColumn(
                        label: Text('Actions',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700))),
                ],
                rows: state.items.map((item) {
                  final isSelected = state.selectedIds.contains(item.id);
                  return DataRow(
                    selected: isSelected,
                    cells: [
                      DataCell(
                        Checkbox(
                          value: isSelected,
                          onChanged: (_) => notifier.toggleSelection(item.id),
                        ),
                      ),
                      if (state.visibleColumns.contains('queue_code'))
                        DataCell(
                          InkWell(
                            onTap: () => showDialog(
                              context: context,
                              builder: (ctx) =>
                                  MessageDetailDialog(queueId: item.id),
                            ),
                            child: Text(
                              item.queueCode,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.primary),
                            ),
                          ),
                        ),
                      if (state.visibleColumns.contains('channel'))
                        DataCell(_channelPill(item.channel)),
                      if (state.visibleColumns.contains('message_title'))
                        DataCell(
                          InkWell(
                            onTap: () => showDialog(
                              context: context,
                              builder: (ctx) =>
                                  MessageDetailDialog(queueId: item.id),
                            ),
                            child: SizedBox(
                              width: 170,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(item.messageTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700)),
                                  Text(item.messageType,
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: isDark
                                              ? const Color(0xFF94A3B8)
                                              : const Color(0xFF64748B))),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (state.visibleColumns.contains('message_body'))
                        DataCell(
                          SizedBox(
                            width: 220,
                            child: Text(
                              item.messageBody,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: isDark
                                      ? const Color(0xFFCBD5E1)
                                      : const Color(0xFF475569)),
                            ),
                          ),
                        ),
                      if (state.visibleColumns.contains('recipient'))
                        DataCell(
                          SizedBox(
                            width: 165,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                    '${item.recipientName} (${item.recipientType})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                                Text(item.recipientContact,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 10.5,
                                        color: isDark
                                            ? const Color(0xFF94A3B8)
                                            : const Color(0xFF64748B))),
                              ],
                            ),
                          ),
                        ),
                      if (state.visibleColumns.contains('scheduled_at'))
                        DataCell(
                          Text(
                            item.scheduledAt != null
                                ? DateFormatter.formatDateTime(
                                    item.scheduledAt!,
                                    separator: '\n')
                                : '-',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      if (state.visibleColumns.contains('frequency'))
                        DataCell(Text(
                            '${item.frequency}\n(${item.scheduleMode})',
                            style: const TextStyle(fontSize: 11))),
                      if (state.visibleColumns.contains('priority'))
                        DataCell(_priorityPill(item.priority)),
                      if (state.visibleColumns.contains('status'))
                        DataCell(_statusPill(item.status)),
                      if (state.visibleColumns.contains('attempts'))
                        DataCell(
                          Text(
                            '${item.attemptCount}/${item.maxAttempts}${item.lastAttemptAt != null ? '\n${DateFormatter.formatTime(item.lastAttemptAt!)}' : ''}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      if (state.visibleColumns.contains('actions'))
                        DataCell(_buildRowActions(context, ref, item)),
                    ],
                  );
                }).toList(),
              ),
            ),

          const SizedBox(height: 12),

          // Pagination Footer
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Showing ${state.items.isEmpty ? 0 : ((state.page - 1) * state.pageSize) + 1}-${((state.page - 1) * state.pageSize) + state.items.length} of ${state.totalItems} messages',
                style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Rows per page: ', style: TextStyle(fontSize: 12)),
                  DropdownButton<int>(
                    value: [5, 10, 20, 50].contains(state.pageSize)
                        ? state.pageSize
                        : 10,
                    underline: const SizedBox.shrink(),
                    items: [5, 10, 20, 50]
                        .map<DropdownMenuItem<int>>((s) =>
                            DropdownMenuItem<int>(
                                value: s,
                                child: Text('$s',
                                    style: const TextStyle(fontSize: 12))))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) notifier.setPageSize(v);
                    },
                  ),
                  const SizedBox(width: 12),
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 18),
                    onPressed: state.page > 1
                        ? () => notifier.setPage(state.page - 1)
                        : null,
                  ),
                  Text('Page ${state.page} / ${state.totalPages}',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700)),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 18),
                    onPressed: state.page < state.totalPages
                        ? () => notifier.setPage(state.page + 1)
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRowActions(
      BuildContext context, WidgetRef ref, MessageQueueItem item) {
    final notifier = ref.read(messageQueueProvider.notifier);
    final isAwaitingApproval = item.status == 'AWAITING_APPROVAL';
    final canSend = [
      'DRAFT',
      'QUEUED',
      'SCHEDULED',
      'RETRY_PENDING',
      'FAILED',
      'DEAD_LETTER',
    ].contains(item.status);
    final canRetry =
        ['FAILED', 'DEAD_LETTER', 'RETRY_PENDING'].contains(item.status);
    final canCancel = [
      'DRAFT',
      'AWAITING_APPROVAL',
      'SCHEDULED',
      'QUEUED',
      'RETRY_PENDING',
      'FAILED'
    ].contains(item.status);
    final canEdit = [
      'DRAFT',
      'AWAITING_APPROVAL',
      'SCHEDULED',
      'QUEUED',
      'FAILED',
      'RETRY_PENDING'
    ].contains(item.status);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isAwaitingApproval) ...[
          IconButton(
            tooltip: 'Approve Broadcast',
            icon: const Icon(Icons.check_circle_outline_rounded,
                size: 16, color: Color(0xFF10B981)),
            onPressed: () async {
              try {
                await MessageQueueApiService.instance.approveMessage(item.id);
                notifier.refreshAll();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('${item.queueCode} approved & queued'),
                      backgroundColor: const Color(0xFF10B981)));
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('Approve failed: $e'),
                      backgroundColor: const Color(0xFFEF4444)));
                }
              }
            },
          ),
          IconButton(
            tooltip: 'Reject Broadcast',
            icon: const Icon(Icons.highlight_off_rounded,
                size: 16, color: Color(0xFFEF4444)),
            onPressed: () => _openRejectDialog(context, ref, item),
          ),
        ],
        IconButton(
          tooltip: isAwaitingApproval
              ? 'Approval required before sending'
              : (canSend
                  ? 'Send Now'
                  : 'Send Now not available in ${item.status}'),
          icon: Icon(Icons.send_rounded,
              size: 16,
              color: canSend
                  ? Theme.of(context).colorScheme.primary
                  : Colors.grey),
          onPressed: canSend
              ? () async {
                  try {
                    await MessageQueueApiService.instance.sendNow(item.id);
                    notifier.refreshAll();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(
                              '${item.queueCode} dispatched to immediate worker cycle')));
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('Send Now failed: $e'),
                          backgroundColor: const Color(0xFFEF4444)));
                    }
                  }
                }
              : null,
        ),
        IconButton(
          tooltip: 'View Details & Timeline',
          icon: const Icon(Icons.visibility_outlined,
              size: 16, color: Color(0xFF3B82F6)),
          onPressed: () {
            showDialog(
              context: context,
              builder: (ctx) => MessageDetailDialog(queueId: item.id),
            );
          },
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded, size: 16),
          onSelected: (act) async {
            try {
              if (act == 'approve') {
                await MessageQueueApiService.instance.approveMessage(item.id);
                notifier.refreshAll();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('${item.queueCode} approved & queued'),
                      backgroundColor: const Color(0xFF10B981)));
                }
              } else if (act == 'reject') {
                await _openRejectDialog(context, ref, item);
              } else if (act == 'edit') {
                await _openEditDialog(context, ref, item);
              } else if (act == 'reschedule') {
                await _openRescheduleDialog(context, ref, item);
              } else if (act == 'retry') {
                await MessageQueueApiService.instance.retryMessage(item.id);
                notifier.refreshAll();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('${item.queueCode} re-queued for retry')));
                }
              } else if (act == 'cancel') {
                await MessageQueueApiService.instance.cancelMessage(item.id);
                notifier.refreshAll();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('${item.queueCode} cancelled')));
                }
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Action failed: $e'),
                    backgroundColor: const Color(0xFFEF4444)));
              }
            }
          },
          itemBuilder: (_) => [
            if (isAwaitingApproval) ...[
              const PopupMenuItem(
                  value: 'approve', child: Text('Approve & Queue')),
              const PopupMenuItem(
                  value: 'reject', child: Text('Reject Broadcast')),
            ],
            PopupMenuItem(
                enabled: canEdit,
                value: 'edit',
                child: const Text('Edit Message')),
            PopupMenuItem(
                enabled: canEdit,
                value: 'reschedule',
                child: const Text('Reschedule')),
            PopupMenuItem(
                enabled: canRetry,
                value: 'retry',
                child: const Text('Retry Now')),
            PopupMenuItem(
                enabled: canCancel,
                value: 'cancel',
                child: const Text('Cancel Message')),
          ],
        ),
      ],
    );
  }

  Future<void> _openRejectDialog(
      BuildContext context, WidgetRef ref, MessageQueueItem item) async {
    final reasonCtrl = TextEditingController();
    final rejected = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject ${item.queueCode}'),
        content: TextField(
          controller: reasonCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Rejection Reason *',
            hintText: 'Provide mandatory reason for rejecting this broadcast...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                foregroundColor: Colors.white),
            onPressed: () {
              if (reasonCtrl.text.trim().isEmpty) return;
              Navigator.of(ctx).pop(true);
            },
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (rejected == true && reason.isNotEmpty) {
      await MessageQueueApiService.instance
          .rejectMessage(item.id, reason: reason);
      ref.read(messageQueueProvider.notifier).refreshAll();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${item.queueCode} rejected')),
        );
      }
    }
  }

  Future<void> _openEditDialog(
      BuildContext context, WidgetRef ref, MessageQueueItem item) async {
    final titleCtrl = TextEditingController(text: item.messageTitle);
    final bodyCtrl = TextEditingController(text: item.messageBody);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit ${item.queueCode}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(
                    labelText: 'Title', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextField(
                controller: bodyCtrl,
                maxLines: 4,
                decoration: const InputDecoration(
                    labelText: 'Message Body', border: OutlineInputBorder())),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (saved == true) {
      await MessageQueueApiService.instance.updateMessage(item.id, {
        'message_title': titleCtrl.text.trim(),
        'message_body': bodyCtrl.text.trim(),
      });
      ref.read(messageQueueProvider.notifier).refreshAll();
    }
  }

  Future<void> _openRescheduleDialog(
      BuildContext context, WidgetRef ref, MessageQueueItem item) async {
    final nowWall = DateFormatter.wallNowInConfig();
    final initWall = item.scheduledAt != null
        ? (DateFormatter.toConfigWallClock(item.scheduledAt!) ?? nowWall)
        : nowWall;
    final date = await showDatePicker(
      context: context,
      initialDate: initWall,
      firstDate: DateTime(nowWall.year, nowWall.month, nowWall.day),
      lastDate: DateTime(nowWall.year, nowWall.month, nowWall.day)
          .add(const Duration(days: 365)),
    );
    if (date == null || !context.mounted) return;
    final time =
        await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (time == null) return;
    final wall =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    final utcDt = DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute)
        .subtract(DateFormatter.timezoneOffset);
    await MessageQueueApiService.instance
        .scheduleMessage(item.id, utcDt.toIso8601String());
    ref.read(messageQueueProvider.notifier).refreshAll();
  }

  Future<void> _confirmBulk(
      BuildContext context, WidgetRef ref, String action, String label) async {
    final state = ref.read(messageQueueProvider);
    final selected =
        state.items.where((i) => state.selectedIds.contains(i.id)).toList();
    int eligible = 0;
    for (final item in selected) {
      if (action == 'send_now' &&
          [
            'DRAFT',
            'QUEUED',
            'SCHEDULED',
            'RETRY_PENDING',
            'FAILED',
            'DEAD_LETTER',
            'AWAITING_APPROVAL'
          ].contains(item.status)) {
        eligible++;
      }
      if (action == 'retry' &&
          ['FAILED', 'DEAD_LETTER', 'RETRY_PENDING'].contains(item.status)) {
        eligible++;
      }
      if (action == 'cancel' &&
          [
            'DRAFT',
            'AWAITING_APPROVAL',
            'SCHEDULED',
            'QUEUED',
            'RETRY_PENDING',
            'FAILED'
          ].contains(item.status)) {
        eligible++;
      }
      if (action == 'delete_draft' && item.status == 'DRAFT') eligible++;
    }
    final ineligible = selected.length - eligible;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Confirm Bulk $label'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Selected messages: ${selected.length}'),
            Text('Eligible for $label: $eligible',
                style: const TextStyle(
                    color: Color(0xFF10B981), fontWeight: FontWeight.w700)),
            if (ineligible > 0)
              Text('Ineligible (will report skipped): $ineligible',
                  style: const TextStyle(
                      color: Color(0xFFF59E0B), fontWeight: FontWeight.w600)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Execute $label')),
        ],
      ),
    );
    if (ok == true) {
      try {
        final res = await MessageQueueApiService.instance
            .bulkActions(state.selectedIds.toList(), action);
        ref.read(messageQueueProvider.notifier).toggleSelectAll(false);
        ref.read(messageQueueProvider.notifier).refreshAll();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    '$label completed: ${res['eligible_count'] ?? 0} processed, ${res['ineligible_count'] ?? 0} skipped')),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Bulk $label failed: $e'),
                backgroundColor: const Color(0xFFEF4444)),
          );
        }
      }
    }
  }

  Future<void> _bulkChangePriority(
      BuildContext context, WidgetRef ref, String priority) async {
    try {
      final ids = ref.read(messageQueueProvider).selectedIds.toList();
      final res = await MessageQueueApiService.instance
          .bulkActions(ids, 'change_priority', params: {'priority': priority});
      ref.read(messageQueueProvider.notifier).toggleSelectAll(false);
      ref.read(messageQueueProvider.notifier).refreshAll();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Priority set to $priority for ${res['eligible_count'] ?? 0} message(s)')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Priority update failed: $e'),
              backgroundColor: const Color(0xFFEF4444)),
        );
      }
    }
  }

  Future<void> _bulkSchedule(BuildContext context, WidgetRef ref) async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now().add(const Duration(hours: 1)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !context.mounted) return;
    final time =
        await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (time == null) return;
    final dt =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    try {
      final ids = ref.read(messageQueueProvider).selectedIds.toList();
      final res = await MessageQueueApiService.instance.bulkActions(
          ids, 'schedule',
          params: {'scheduled_at': dt.toUtc().toIso8601String()});
      ref.read(messageQueueProvider.notifier).toggleSelectAll(false);
      ref.read(messageQueueProvider.notifier).refreshAll();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Bulk schedule: ${res['eligible_count'] ?? 0} scheduled, ${res['ineligible_count'] ?? 0} skipped')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Bulk schedule failed: $e'),
              backgroundColor: const Color(0xFFEF4444)),
        );
      }
    }
  }

  Future<void> _exportCsv(BuildContext context, MessageQueueState state) async {
    try {
      final csv = await MessageQueueApiService.instance.exportCsv(
        channel: state.activeChannel,
        status: state.statusFilter,
        search: state.searchQuery,
      );
      await getDownloadHelper()
          .downloadBytes(utf8.encode(csv), 'message_queue_export.csv');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Exported message queue CSV')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  void _openAdvancedFilters(BuildContext context, WidgetRef ref) {
    final state = ref.read(messageQueueProvider);
    final notifier = ref.read(messageQueueProvider.notifier);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: const Text('Advanced Queue Filters'),
        content: SizedBox(
          width: math.min(420.0, MediaQuery.sizeOf(ctx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: state.campusIdFilter,
                decoration: const InputDecoration(
                    labelText: 'Campus', border: OutlineInputBorder()),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                      value: null, child: Text('All Campuses')),
                  ...state.campuses.map<DropdownMenuItem<String>>((c) =>
                      DropdownMenuItem<String>(
                          value: c['id']?.toString(),
                          child: Text(c['name']?.toString() ?? ''))),
                ],
                onChanged: (v) =>
                    notifier.setFilter(campusId: v, clearCampus: v == null),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: state.classFilter,
                decoration: const InputDecoration(
                    labelText: 'Class', border: OutlineInputBorder()),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                      value: null, child: Text('All Classes')),
                  ...state.classes.map<DropdownMenuItem<String>>((c) =>
                      DropdownMenuItem<String>(
                          value: c['name']?.toString(),
                          child: Text(c['name']?.toString() ?? ''))),
                ],
                onChanged: (v) =>
                    notifier.setFilter(className: v, clearClass: v == null),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: state.sectionFilter,
                decoration: const InputDecoration(
                    labelText: 'Section', border: OutlineInputBorder()),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                      value: null, child: Text('All Sections')),
                  ...state.sections.map<DropdownMenuItem<String>>(
                      (s) => DropdownMenuItem<String>(
                            value: s['name']?.toString(),
                            child: Text(
                                '${s['class_name'] ?? ''} ${s['name'] ?? ''}'
                                    .trim()),
                          )),
                ],
                onChanged: (v) =>
                    notifier.setFilter(sectionName: v, clearSection: v == null),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: state.departmentFilter,
                decoration: const InputDecoration(
                    labelText: 'Department', border: OutlineInputBorder()),
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem<String>(
                      value: null, child: Text('All Departments')),
                  ...(state.lookups['DEPARTMENT'] ?? [])
                      .map<DropdownMenuItem<String>>((d) =>
                          DropdownMenuItem<String>(
                              value: d.label, child: Text(d.label))),
                ],
                onChanged: (v) => notifier.setFilter(
                    department: v, clearDepartment: v == null),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () {
                _searchController.clear();
                notifier.resetFilters();
                Navigator.pop(ctx);
              },
              child: const Text('Reset All')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  void _openColumnsDialog(BuildContext context, WidgetRef ref) {
    const cols = {
      'queue_code': 'Queue ID',
      'channel': 'Channel',
      'message_title': 'Message Title',
      'message_body': 'Message Body',
      'recipient': 'Recipient',
      'scheduled_at': 'Scheduled Date & Time',
      'frequency': 'Frequency',
      'priority': 'Priority',
      'status': 'Status',
      'attempts': 'Attempts',
      'actions': 'Actions',
    };
    showDialog(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, r, _) {
          final visible = r.watch(messageQueueProvider).visibleColumns;
          return AlertDialog(
            title: const Text('Visible Columns'),
            content: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: cols.entries.map((e) {
                  return CheckboxListTile(
                    dense: true,
                    title: Text(e.value),
                    value: visible.contains(e.key),
                    onChanged: (_) => r
                        .read(messageQueueProvider.notifier)
                        .toggleColumnVisibility(e.key),
                  );
                }).toList(),
              ),
            ),
            actions: [
              ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Done')),
            ],
          );
        },
      ),
    );
  }

  Widget _sortHeader(String label, String col, MessageQueueState state,
      MessageQueueNotifier notifier) {
    final active = state.sortBy == col;
    return InkWell(
      onTap: () => notifier.setSorting(col),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color:
                      active ? Theme.of(context).colorScheme.primary : null)),
          const SizedBox(width: 3),
          Icon(
            active
                ? (state.sortOrder == 'ASC'
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded)
                : Icons.unfold_more_rounded,
            size: 13,
            color: active
                ? Theme.of(context).colorScheme.primary
                : const Color(0xFF94A3B8),
          ),
        ],
      ),
    );
  }

  Widget _filterDrop({
    required String label,
    required String value,
    required List<LookupOption> options,
    required ValueChanged<String?> onChanged,
    required bool isDark,
  }) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: value,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
              fontSize: 11.5,
              color: isDark ? Colors.white : const Color(0xFF0F172A)),
          items: options
              .map<DropdownMenuItem<String>>((o) => DropdownMenuItem<String>(
                  value: o.code,
                  child: Text(o.label, style: const TextStyle(fontSize: 11.5))))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  ButtonStyle _toolBtnStyle(bool isDark) => OutlinedButton.styleFrom(
        foregroundColor: isDark ? Colors.white : const Color(0xFF334155),
        side: BorderSide(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      );

  Widget _bulkBtn(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 14, color: color),
      label: Text(label,
          style: TextStyle(
              fontSize: 11.5, color: color, fontWeight: FontWeight.w700)),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: color.withValues(alpha: 0.4)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
      ),
    );
  }

  Widget _channelPill(String channel) {
    final map = <String, (Color, IconData)>{
      'EMAIL': (const Color(0xFF38BDF8), Icons.mail_outline_rounded),
      'SMS': (const Color(0xFFA855F7), Icons.sms_outlined),
      'WHATSAPP': (const Color(0xFF10B981), Icons.chat_outlined),
      'IN_APP': (const Color(0xFFF59E0B), Icons.notifications_none_rounded),
      'PUSH': (const Color(0xFFEC4899), Icons.mobile_friendly_rounded),
    };
    final spec = map[channel.toUpperCase()] ??
        (const Color(0xFF64748B), Icons.send_outlined);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: spec.$1.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: spec.$1.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(spec.$2, size: 13, color: spec.$1),
          const SizedBox(width: 5),
          Text(channel,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: spec.$1)),
        ],
      ),
    );
  }

  Widget _priorityPill(String p) {
    final c = switch (p.toUpperCase()) {
      'CRITICAL' => const Color(0xFFDC2626),
      'HIGH' => const Color(0xFFF59E0B),
      'LOW' => const Color(0xFF64748B),
      _ => const Color(0xFF3B82F6),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
          color: c.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(6)),
      child: Text(p,
          style:
              TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c)),
    );
  }

  Widget _statusPill(String st) {
    final c = switch (st.toUpperCase()) {
      'DELIVERED' || 'READ' => const Color(0xFF10B981),
      'SUBMITTED_TO_PROVIDER' || 'PROCESSING' => const Color(0xFFF59E0B),
      'SCHEDULED' => const Color(0xFF3B82F6),
      'QUEUED' => Theme.of(context).colorScheme.primary,
      'FAILED' || 'DEAD_LETTER' => const Color(0xFFEF4444),
      'RETRY_PENDING' => const Color(0xFFF97316),
      'SUPPRESSED' || 'CANCELLED' || 'EXPIRED' => const Color(0xFF64748B),
      _ => const Color(0xFF8B5CF6),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(st,
          style:
              TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c)),
    );
  }
}
