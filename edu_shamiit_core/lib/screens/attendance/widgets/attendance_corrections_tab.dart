import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../constants/app_fonts.dart';
import '../providers/attendance_provider.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class AttendanceCorrectionsTab extends ConsumerStatefulWidget {
  const AttendanceCorrectionsTab({super.key});

  @override
  ConsumerState<AttendanceCorrectionsTab> createState() =>
      _AttendanceCorrectionsTabState();
}

class _AttendanceCorrectionsTabState
    extends ConsumerState<AttendanceCorrectionsTab> {
  bool _loading = true;
  bool _processing = false;
  String? _error;
  String _statusFilter = 'ALL';
  String _search = '';
  int _page = 1;
  String _sortBy = 'created_at';
  String _sortDir = 'DESC';
  final TextEditingController _searchCtrl = TextEditingController();

  int? get _sortColIdx => switch (_sortBy) {
        'request_code' => 0,
        'student_name' => 1,
        'attendance_date' => 2,
        'change' => 3,
        'reason' => 4,
        'status' => 5,
        _ => null,
      };

  void _onSort(String sortKey, bool asc) {
    setState(() {
      if (_sortBy == sortKey) {
        _sortDir = _sortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _sortBy = sortKey;
        _sortDir = asc ? 'ASC' : 'DESC';
      }
      _page = 1;
    });
    _load();
  }

  Map<String, dynamic> _summary = {
    'total': 0,
    'pending': 0,
    'approved': 0,
    'rejected': 0,
  };
  List<Map<String, dynamic>> _requests = [];
  int _totalCount = 0;
  int _totalPages = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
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
      final api = ref.read(attendanceApiServiceProvider);
      final data = await api.getCorrectionRequests(
        status: _statusFilter,
        search: _search,
        page: _page,
        pageSize: 15,
        sortBy: _sortBy,
        sortOrder: _sortDir,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _summary = Map<String, dynamic>.from(data['summary'] ?? _summary);
        _requests = (data['requests'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _totalCount = (data['total_count'] as num? ?? 0).toInt();
        _totalPages = (data['total_pages'] as num? ?? 1).toInt();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _processRequest(
    Map<String, dynamic> req,
    String action,
  ) async {
    final remarksCtrl = TextEditingController();
    final isApprove = action == 'APPROVE';
    String? errorMsg;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(
            isApprove
                ? 'Approve Attendance Correction'
                : 'Reject Attendance Correction',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: math.min(420.0, MediaQuery.sizeOf(ctx).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${req['student_name']} • ${req['formatted_date'] ?? req['attendance_date']} • ${req['scope'] == 'PERIOD' ? 'P${req['period_number'] ?? 1} ${req['subject_name']}' : 'Full Day'}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 6),
                Text(
                  isApprove
                      ? 'Approving will immediately update the student\'s attendance record to ${req['requested_status']} and notify the student.'
                      : 'Rejecting will keep the existing attendance mark unchanged and notify the student.',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: remarksCtrl,
                  maxLines: 3,
                  onChanged: (_) {
                    if (errorMsg != null) setS(() => errorMsg = null);
                  },
                  decoration: InputDecoration(
                    labelText: isApprove ? 'Admin Remarks (Optional)' : 'Rejection Reason *',
                    errorText: errorMsg,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor:
                    isApprove ? const Color(0xFF10B981) : const Color(0xFFEF4444),
              ),
              onPressed: () {
                if (!isApprove && remarksCtrl.text.trim().isEmpty) {
                  setS(() => errorMsg = 'Please enter a rejection reason');
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: Text(isApprove ? 'Approve & Sync' : 'Reject Request'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    setState(() => _processing = true);
    try {
      final api = ref.read(attendanceApiServiceProvider);
      await api.processCorrectionRequest(
        requestId: req['id'].toString(),
        action: action,
        remarks: remarksCtrl.text.trim(),
      );
      await _load();
      // Refresh daily stats & roster so Admin Daily tab stays synchronized
      ref.read(attendanceProvider.notifier).refreshAllData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isApprove
                  ? 'Correction approved and synced with Student Attendance.'
                  : 'Correction request rejected.',
            ),
            backgroundColor:
                isApprove ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Action failed: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Color _statusCol(String s) {
    switch (s.toUpperCase()) {
      case 'APPROVED':
      case 'PRESENT':
        return const Color(0xFF10B981);
      case 'REJECTED':
      case 'ABSENT':
        return const Color(0xFFEF4444);
      case 'PENDING':
      case 'LATE':
      case 'HALF_DAY':
        return const Color(0xFFF59E0B);
      case 'ON_LEAVE':
        return const Color(0xFF6366F1);
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF111827) : Colors.white;
    final canvasBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final borderCol = isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0);
    final txtPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final txtSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Summary KPIs
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              _kpiTile('Total Requests', '${_summary['total'] ?? 0}', const Color(0xFF4F46E5), Icons.rule_rounded, cardBg, borderCol, txtPrimary, txtSecondary),
              _kpiTile('Pending Review', '${_summary['pending'] ?? 0}', const Color(0xFFF59E0B), Icons.pending_actions_rounded, cardBg, borderCol, txtPrimary, txtSecondary),
              _kpiTile('Approved & Synced', '${_summary['approved'] ?? 0}', const Color(0xFF10B981), Icons.check_circle_rounded, cardBg, borderCol, txtPrimary, txtSecondary),
              _kpiTile('Rejected', '${_summary['rejected'] ?? 0}', const Color(0xFFEF4444), Icons.cancel_rounded, cardBg, borderCol, txtPrimary, txtSecondary),
            ],
          ),
          const SizedBox(height: 18),

          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderCol),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 280,
                      child: TextField(
                        controller: _searchCtrl,
                        onSubmitted: (v) {
                          _search = v;
                          _page = 1;
                          _load();
                        },
                        decoration: InputDecoration(
                          hintText: 'Search student, request code, reason...',
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          isDense: true,
                          filled: true,
                          fillColor: canvasBg,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        initialValue: _statusFilter,
                        decoration: InputDecoration(
                          labelText: 'Status',
                          isDense: true,
                          filled: true,
                          fillColor: canvasBg,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'ALL', child: Text('All Status')),
                          DropdownMenuItem(value: 'PENDING', child: Text('Pending')),
                          DropdownMenuItem(value: 'APPROVED', child: Text('Approved')),
                          DropdownMenuItem(value: 'REJECTED', child: Text('Rejected')),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            _statusFilter = v;
                            _page = 1;
                            _load();
                          }
                        },
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _loading || _processing ? null : _load,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                if (_loading && _requests.isNotEmpty)
                  const LinearProgressIndicator(
                    minHeight: 2.5,
                    backgroundColor: Colors.transparent,
                  ),
                if (_loading && _requests.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(36),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Error: $_error', style: const TextStyle(color: Color(0xFFEF4444))),
                  )
                else if (_requests.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(36),
                    decoration: BoxDecoration(
                      color: canvasBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderCol),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.inbox_outlined, size: 38, color: txtSecondary),
                        const SizedBox(height: 8),
                        Text('No Attendance Correction Requests', style: TextStyle(fontWeight: FontWeight.w700, color: txtPrimary)),
                        const SizedBox(height: 4),
                        Text('Student regularization requests submitted from the Academic Portal will appear here.', style: TextStyle(fontSize: 12.5, color: txtSecondary)),
                      ],
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ResizableDataTable(
                      headingRowColor: WidgetStateProperty.all(canvasBg),
                      dataRowMinHeight: 56,
                      dataRowMaxHeight: 72,
                      sortColumnIndex: _sortColIdx,
                      sortAscending: _sortDir == 'ASC',
                      columns: [
                        DataColumn(label: const Text('CODE'), onSort: (_, asc) => _onSort('request_code', asc)),
                        DataColumn(label: const Text('STUDENT'), onSort: (_, asc) => _onSort('student_name', asc)),
                        DataColumn(label: const Text('DATE & SCOPE'), onSort: (_, asc) => _onSort('attendance_date', asc)),
                        DataColumn(label: const Text('CHANGE'), onSort: (_, asc) => _onSort('change', asc)),
                        DataColumn(label: const Text('REASON'), onSort: (_, asc) => _onSort('reason', asc)),
                        DataColumn(label: const Text('STATUS'), onSort: (_, asc) => _onSort('status', asc)),
                        const DataColumn(label: Text('ACTIONS')),
                      ],
                      rows: _requests.map((r) {
                        final st = r['status']?.toString() ?? 'PENDING';
                        final isPending = st.toUpperCase() == 'PENDING';
                        final col = _statusCol(st);
                        return DataRow(
                          cells: [
                            DataCell(Text(r['request_code']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                            DataCell(
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(r['student_name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                  Text('${r['class_name'] ?? ''} ${r['section_name'] ?? ''}'.trim(), style: TextStyle(fontSize: 11.5, color: txtSecondary)),
                                ],
                              ),
                            ),
                            DataCell(
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(r['formatted_date']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                                  Text(r['scope'] == 'PERIOD' ? 'Period ${r['period_number'] ?? 1} • ${r['subject_name']}' : 'Full Day', style: TextStyle(fontSize: 11.5, color: txtSecondary)),
                                ],
                              ),
                            ),
                            DataCell(Text('${r['current_status']} → ${r['requested_status']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                            DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: Text(r['reason']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))),
                            DataCell(
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(color: col.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                                child: Text(st, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: col)),
                              ),
                            ),
                            DataCell(
                              isPending
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        FilledButton(
                                          onPressed: _processing ? null : () => _processRequest(r, 'APPROVE'),
                                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                                          child: const Text('Approve', style: TextStyle(fontSize: 12)),
                                        ),
                                        const SizedBox(width: 6),
                                        OutlinedButton(
                                          onPressed: _processing ? null : () => _processRequest(r, 'REJECT'),
                                          style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFEF4444), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                                          child: const Text('Reject', style: TextStyle(fontSize: 12)),
                                        ),
                                      ],
                                    )
                                  : Text(r['reviewed_by_name']?.toString() ?? 'Reviewed', style: TextStyle(fontSize: 12, color: txtSecondary)),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),

                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Showing ${_requests.length} of $_totalCount requests (Page $_page of $_totalPages)', style: TextStyle(fontSize: 12, color: txtSecondary)),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left_rounded),
                          onPressed: _page > 1
                              ? () {
                                  _page -= 1;
                                  _load();
                                }
                              : null,
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right_rounded),
                          onPressed: _page < _totalPages
                              ? () {
                                  _page += 1;
                                  _load();
                                }
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiTile(String title, String val, Color col, IconData icon, Color bg, Color border, Color tp, Color ts) {
    return Container(
      width: 220,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: col.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 20, color: col),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ts)),
              Text(val, style: TextStyle(fontFamily: AppFonts.heading, fontSize: 22, fontWeight: FontWeight.w800, color: tp)),
            ],
          ),
        ],
      ),
    );
  }
}
