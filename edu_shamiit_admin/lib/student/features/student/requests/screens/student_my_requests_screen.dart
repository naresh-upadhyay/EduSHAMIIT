import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Unified "My Requests" Approval Status Tracker for Students (`/student/my-requests`).
class StudentMyRequestsScreen extends ConsumerStatefulWidget {
  const StudentMyRequestsScreen({super.key});

  @override
  ConsumerState<StudentMyRequestsScreen> createState() =>
      _StudentMyRequestsScreenState();
}

class _StudentMyRequestsScreenState
    extends ConsumerState<StudentMyRequestsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  String _selectedDomain = 'All';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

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
      final res = await ApiService().get('/student/my-requests', useCache: false);
      if (!mounted) return;
      final data = res['data'];
      final raw = data is Map ? (data['items'] as List?) : (res['items'] as List?);
      setState(() {
        _items = (raw ?? [])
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

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case 'APPROVED':
      case 'COMPLETED':
      case 'RESOLVED':
      case 'FULFILLED':
      case 'ISSUED':
        return const Color(0xFF10B981);
      case 'REJECTED':
      case 'CANCELLED':
      case 'DECLINED':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFFF59E0B);
    }
  }

  bool _isPendingStatus(String status) {
    const decided = {
      'APPROVED',
      'REJECTED',
      'CANCELLED',
      'DECLINED',
      'COMPLETED',
      'RESOLVED',
      'FULFILLED',
    };
    return !decided.contains(status.toUpperCase());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final domains = <String>{'All'};
    for (final it in _items) {
      final lbl = '${it['domain_label'] ?? it['domain'] ?? 'Request'}';
      if (lbl.isNotEmpty) domains.add(lbl);
    }

    final pendingCount =
        _items.where((it) => _isPendingStatus('${it['status'] ?? ''}')).length;
    final approvedCount = _items
        .where((it) => const {'APPROVED', 'COMPLETED', 'RESOLVED', 'FULFILLED'}
            .contains('${it['status'] ?? ''}'.toUpperCase()))
        .length;

    final q = _searchQuery.trim().toLowerCase();
    final filtered = _items.where((it) {
      final lbl = '${it['domain_label'] ?? it['domain'] ?? 'Request'}';
      if (_selectedDomain != 'All' && lbl != _selectedDomain) return false;
      if (q.isEmpty) return true;
      final title = '${it['title'] ?? ''}'.toLowerCase();
      final code = '${it['code'] ?? ''}'.toLowerCase();
      final rem = '${it['remarks'] ?? ''}'.toLowerCase();
      return title.contains(q) ||
          code.contains(q) ||
          rem.contains(q) ||
          lbl.toLowerCase().contains(q);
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
                        'My Requests & Approvals',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Track every pending and decided request across Leave, Attendance, Transport, Library, Revaluation, Hostel Outing & XP Rewards.',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    tooltip: 'Refresh Requests',
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _kpiChip('Total Requests', '${_items.length}',
                      const Color(0xFF3B82F6), isDark),
                  _kpiChip('Pending Decision', '$pendingCount',
                      const Color(0xFFF59E0B), isDark),
                  _kpiChip('Approved / Completed', '$approvedCount',
                      const Color(0xFF10B981), isDark),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  hintText: 'Search by title, request code, domain or remarks...',
                  filled: true,
                  fillColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final dom in domains)
                    ChoiceChip(
                      label: Text(dom),
                      selected: _selectedDomain == dom,
                      onSelected: (_) => setState(() => _selectedDomain = dom),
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
                  child: Text('Error loading requests: $_error'),
                )
              else if (filtered.isEmpty)
                Container(
                  padding: const EdgeInsets.all(40),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Center(
                    child: Text('No requests match the selected filters.'),
                  ),
                )
              else
                ...filtered.map((item) {
                  final status = '${item['status'] ?? 'PENDING'}'.toUpperCase();
                  final sc = _statusColor(status);
                  final domainLabel =
                      '${item['domain_label'] ?? item['domain'] ?? 'Request'}';
                  final code = '${item['code'] ?? ''}'.trim();
                  final route = '${item['route'] ?? ''}'.trim();

                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      title: Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              domainLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                          if (code.isNotEmpty)
                            Text(code,
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                          Text(
                            '${item['title'] ?? 'Request'}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                        ],
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if ('${item['remarks'] ?? ''}'.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text('${item['remarks']}'),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            'Submitted: ${DateFormatter.formatDateTime(item['created_at']?.toString())}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: sc,
                              ),
                            ),
                          ),
                          if (route.startsWith('/')) ...[
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Open',
                              icon: const Icon(Icons.open_in_new_rounded, size: 18),
                              onPressed: () => GoRouter.maybeOf(context)?.go(route),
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

  Widget _kpiChip(String label, String value, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text('$label: ',
              style: TextStyle(
                  fontSize: 12.5,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B))),
          Text(value,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A))),
        ],
      ),
    );
  }
}
