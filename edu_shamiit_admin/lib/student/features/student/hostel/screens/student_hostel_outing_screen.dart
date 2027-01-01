import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Student Hostel Leave & Outing Self-Service Portal (`/student/hostel`).
class StudentHostelOutingScreen extends ConsumerStatefulWidget {
  final String? initialRequestId;
  const StudentHostelOutingScreen({super.key, this.initialRequestId});

  @override
  ConsumerState<StudentHostelOutingScreen> createState() =>
      _StudentHostelOutingScreenState();
}

class _StudentHostelOutingScreenState
    extends ConsumerState<StudentHostelOutingScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _hasAdmission = false;
  Map<String, dynamic> _admission = {};
  List<Map<String, dynamic>> _requests = [];
  String _statusFilter = 'All';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().get(
        '/student/hostel/leave-outing',
        useCache: false,
      );
      if (!mounted) return;
      final data = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : <String, dynamic>{};
      final rawReq = data['requests'];
      setState(() {
        _hasAdmission = data['has_hostel_admission'] == true;
        _admission = data['admission'] is Map
            ? Map<String, dynamic>.from(data['admission'] as Map)
            : {};
        _requests = rawReq is List
            ? rawReq
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : [];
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

  Future<void> _openApplyDialog() async {
    String requestType = 'OUTING';
    final destCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    DateTime startAt = DateTime.now().add(const Duration(hours: 1));
    DateTime returnAt = DateTime.now().add(const Duration(hours: 5));
    bool guardianReq = false;

    final submit = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Apply Hostel Outing / Leave'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: requestType,
                    decoration: const InputDecoration(
                      labelText: 'Request Type',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'OUTING', child: Text('Day Outing')),
                      DropdownMenuItem(value: 'LEAVE', child: Text('Overnight / Home Leave')),
                      DropdownMenuItem(value: 'WEEKEND', child: Text('Weekend Leave')),
                      DropdownMenuItem(value: 'MEDICAL', child: Text('Medical Outing')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => requestType = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: destCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Destination *',
                      hintText: 'e.g. City Center, Home',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Reason *',
                      hintText: 'Provide purpose of outing or leave...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Departure Date & Time'),
                    subtitle: Text(DateFormatter.formatDateTime(startAt.toIso8601String())),
                    trailing: const Icon(Icons.schedule_rounded),
                    onTap: () async {
                      final pickedDate = await showDatePicker(
                        context: ctx,
                        initialDate: startAt,
                        firstDate: DateTime.now().subtract(const Duration(days: 1)),
                        lastDate: DateTime.now().add(const Duration(days: 90)),
                      );
                      if (pickedDate == null || !ctx.mounted) return;
                      final pickedTime = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay.fromDateTime(startAt),
                      );
                      setDialogState(() {
                        startAt = DateTime(
                          pickedDate.year,
                          pickedDate.month,
                          pickedDate.day,
                          pickedTime?.hour ?? startAt.hour,
                          pickedTime?.minute ?? startAt.minute,
                        );
                        if (!returnAt.isAfter(startAt)) {
                          returnAt = startAt.add(const Duration(hours: 4));
                        }
                      });
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Expected Return Date & Time'),
                    subtitle: Text(DateFormatter.formatDateTime(returnAt.toIso8601String())),
                    trailing: const Icon(Icons.schedule_rounded),
                    onTap: () async {
                      final pickedDate = await showDatePicker(
                        context: ctx,
                        initialDate: returnAt,
                        firstDate: startAt,
                        lastDate: DateTime.now().add(const Duration(days: 120)),
                      );
                      if (pickedDate == null || !ctx.mounted) return;
                      final pickedTime = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay.fromDateTime(returnAt),
                      );
                      setDialogState(() {
                        returnAt = DateTime(
                          pickedDate.year,
                          pickedDate.month,
                          pickedDate.day,
                          pickedTime?.hour ?? returnAt.hour,
                          pickedTime?.minute ?? returnAt.minute,
                        );
                      });
                    },
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: guardianReq,
                    onChanged: (v) => setDialogState(() => guardianReq = v),
                    title: const Text('Guardian Confirmation'),
                    subtitle: const Text('Request warden guardian verification'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (destCtrl.text.trim().isEmpty ||
                    reasonCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Submit Request'),
            ),
          ],
        ),
      ),
    );

    final dest = destCtrl.text.trim();
    final reason = reasonCtrl.text.trim();
    destCtrl.dispose();
    reasonCtrl.dispose();

    if (submit != true || dest.isEmpty || reason.isEmpty) return;

    setState(() => _busy = true);
    try {
      await ApiService().post('/student/hostel/leave-outing', {
        'request_type': requestType,
        'destination': dest,
        'reason': reason,
        'start_at': startAt.toUtc().toIso8601String(),
        'expected_return_at': returnAt.toUtc().toIso8601String(),
        'guardian_confirmation_required': guardianReq,
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Hostel outing request submitted for warden approval.'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to submit request: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelRequest(String requestId) async {
    final reasonCtrl = TextEditingController(text: 'Cancelled by student');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Outing Request'),
        content: TextField(
          controller: reasonCtrl,
          decoration: const InputDecoration(
            labelText: 'Cancellation Reason',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Request'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Request'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (ok != true) return;

    setState(() => _busy = true);
    try {
      await ApiService().post('/student/hostel/leave-outing/$requestId/cancel', {
        'reason': reason.isEmpty ? 'Cancelled by student' : reason,
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Hostel outing request cancelled.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cancel failed: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case 'APPROVED':
      case 'CHECKED_IN':
      case 'COMPLETED':
        return const Color(0xFF10B981);
      case 'CHECKED_OUT':
      case 'OUT':
        return const Color(0xFF3B82F6);
      case 'REJECTED':
      case 'CANCELLED':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFFF59E0B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final filtered = _requests.where((r) {
      if (_statusFilter == 'All') return true;
      return '${r['status'] ?? ''}'.toUpperCase() == _statusFilter;
    }).toList();

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      body: RefreshIndicator(
        onRefresh: _load,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 12,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hostel Leave & Outings',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Apply for day outings or overnight leave, track warden approval, and view active gate passes.',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 10,
                    children: [
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _loading ? null : _load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                      ElevatedButton.icon(
                        onPressed: _busy ? null : _openApplyDialog,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Apply Outing / Leave'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (!_loading && !_hasAdmission)
                Container(
                  padding: const EdgeInsets.all(14),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info_outline_rounded,
                          color: Color(0xFFF59E0B)),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'No active hostel room allocation detected for your profile. You can still review past requests or check with your hostel warden.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_hasAdmission)
                Container(
                  padding: const EdgeInsets.all(14),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Wrap(
                    spacing: 24,
                    runSpacing: 8,
                    children: [
                      Text('Academic Year: ${_admission['academic_year'] ?? '—'}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('Allocation Status: ${_admission['status'] ?? 'ACTIVE'}'),
                      if ('${_admission['room_id'] ?? ''}'.isNotEmpty)
                        Text('Room Assigned: ${_admission['room_id']}'),
                    ],
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in ['All', 'PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'])
                    ChoiceChip(
                      label: Text(s),
                      selected: _statusFilter == s,
                      onSelected: (_) => setState(() => _statusFilter = s),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Error loading hostel requests: $_error'),
                )
              else if (filtered.isEmpty)
                Container(
                  padding: const EdgeInsets.all(40),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Center(
                    child: Text('No hostel outing or leave requests found.'),
                  ),
                )
              else
                ...filtered.map((item) {
                  final id = '${item['id'] ?? ''}';
                  final status = '${item['status'] ?? 'PENDING'}'.toUpperCase();
                  final sc = _statusColor(status);
                  final isPendingOrApproved =
                      status == 'PENDING' || status == 'APPROVED';
                  final passNumber = '${item['pass_number'] ?? ''}'.trim();
                  final isHighlighted = (widget.initialRequestId ?? '').isNotEmpty &&
                      widget.initialRequestId == id;

                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    color: isHighlighted
                        ? Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.08)
                        : null,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: isHighlighted
                            ? Theme.of(context).colorScheme.primary
                            : (isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0)),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              Text(
                                '${item['request_number'] ?? 'OUT'} • ${item['request_type'] ?? 'OUTING'} — ${item['destination'] ?? 'Campus Out'}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 15),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: sc.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  status,
                                  style: TextStyle(
                                    color: sc,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text('${item['reason'] ?? ''}',
                              style: TextStyle(
                                  color: isDark
                                      ? const Color(0xFFCBD5E1)
                                      : const Color(0xFF475569))),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 16,
                            runSpacing: 6,
                            children: [
                              Text(
                                  'From: ${DateFormatter.formatDateTime(item['start_at']?.toString())}'),
                              Text(
                                  'Return: ${DateFormatter.formatDateTime(item['expected_return_at']?.toString())}'),
                              if (passNumber.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981)
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'Gate Pass: $passNumber (${item['gatepass_status'] ?? 'ACTIVE'})',
                                    style: const TextStyle(
                                      color: Color(0xFF10B981),
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if ('${item['rejection_reason'] ?? item['approval_remarks'] ?? ''}'
                              .trim()
                              .isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Remarks: ${item['rejection_reason'] ?? item['approval_remarks']}',
                              style: const TextStyle(
                                  fontSize: 12, fontStyle: FontStyle.italic),
                            ),
                          ],
                          if (isPendingOrApproved) ...[
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerRight,
                              child: OutlinedButton.icon(
                                onPressed: _busy ? null : () => _cancelRequest(id),
                                icon: const Icon(Icons.cancel_outlined,
                                    size: 16, color: Color(0xFFEF4444)),
                                label: const Text('Cancel Request',
                                    style: TextStyle(color: Color(0xFFEF4444))),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}
