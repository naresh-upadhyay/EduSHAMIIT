import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../utils/download_helper.dart';
import '../../../utils/js_helper.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../services/live_chat_api_service.dart';
import 'live_chat_enterprise_grid.dart';
import 'public_support_chat_widget.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
Widget _panel(BuildContext context,
    {required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Container(
    decoration: BoxDecoration(
      color: isDark ? const Color(0xFF15192B) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      border:
          Border.all(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
    ),
    child: Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: child,
      ),
    ),
  );
}

// =========================================================================
// 1. VISITORS MANAGEMENT SUBTAB
// =========================================================================
class LiveChatVisitorsSubtab extends StatefulWidget {
  final void Function(String convId) onOpenConversation;
  const LiveChatVisitorsSubtab({super.key, required this.onOpenConversation});

  @override
  State<LiveChatVisitorsSubtab> createState() => _LiveChatVisitorsSubtabState();
}

class _LiveChatVisitorsSubtabState extends State<LiveChatVisitorsSubtab> {
  List<Map<String, dynamic>> _visitors = [];
  bool _loading = true;
  String? _error;

  final _searchCtrl = TextEditingController();
  String _filter = 'ALL'; // ALL, ONLINE, IDENTIFIED, ANONYMOUS, BLOCKED
  String _viewMode = 'TABLE';
  int _page = 1;
  int _pageSize = 10;
  int? _sortCol;
  bool _sortAsc = false;
  String _sortBy = 'last_seen_at';
  final Set<String> _selectedIds = <String>{};

  void _toggleVisitorSort(int colIdx, String colKey) {
    setState(() {
      _sortAsc = _sortCol == colIdx ? !_sortAsc : true;
      _sortCol = colIdx;
      _sortBy = colKey;
      _page = 1;
    });
    _load();
  }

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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await LiveChatApiService.instance.fetchVisitors(
        sortBy: _sortBy,
        sortAsc: _sortAsc,
      );
      if (!mounted) return;
      setState(() {
        _visitors = (res['data'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _selectedIds.removeWhere(
            (id) => !_visitors.any((v) => v['id'].toString() == id));
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    final list = _visitors.where((v) {
      final blocked = v['is_blocked'] == true;
      final online = v['is_online'] == true && !blocked;
      final identified =
          (v['visitor_type']?.toString() ?? '') == 'Identified' ||
              (v['email']?.toString().trim().isNotEmpty ?? false) ||
              (v['mobile_number']?.toString().trim().isNotEmpty ?? false);

      if (_filter == 'ONLINE' && !online) return false;
      if (_filter == 'IDENTIFIED' && !identified) return false;
      if (_filter == 'ANONYMOUS' && identified) return false;
      if (_filter == 'BLOCKED' && !blocked) return false;

      if (q.isEmpty) return true;
      final blob = [
        v['full_name'],
        v['anonymous_code'],
        v['email'],
        v['mobile_number'],
        v['current_page'],
        v['entry_page'],
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
      return blob.contains(q);
    }).toList();
    return list;
  }

  Future<void> _bulkBlock(bool block) async {
    for (final id in _selectedIds.toList()) {
      await LiveChatApiService.instance.toggleBlockVisitor(id, block);
    }
    _selectedIds.clear();
    _load();
  }

  Future<void> _exportCsv(List<Map<String, dynamic>> rows) async {
    final buf = StringBuffer(
        'Name,Type,Status,Email,Mobile,Current Page,Duration (mins),Chats\n');
    for (final v in rows) {
      final name = (v['full_name'] ?? v['anonymous_code'] ?? 'Visitor')
          .toString()
          .replaceAll(',', ' ');
      final type = (v['visitor_type'] ?? 'Anonymous').toString();
      final status = v['is_blocked'] == true
          ? 'Blocked'
          : (v['is_online'] == true ? 'Online' : 'Offline');
      final email = (v['email'] ?? '').toString().replaceAll(',', ' ');
      final mobile = (v['mobile_number'] ?? '').toString().replaceAll(',', ' ');
      final page = (v['current_page'] ?? '/').toString().replaceAll(',', ' ');
      buf.writeln(
          '$name,$type,$status,$email,$mobile,$page,${v['duration_minutes'] ?? 0},${v['conversation_count'] ?? 0}');
    }
    await getDownloadHelper().downloadBytes(
      Uint8List.fromList(utf8.encode(buf.toString())),
      'live_chat_visitors.csv',
    );
  }

  void _inspectVisitor(Map<String, dynamic> v) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(v['full_name']?.toString().isNotEmpty == true
            ? v['full_name'].toString()
            : (v['anonymous_code']?.toString() ?? 'Visitor')),
        content: SizedBox(
          width: math.min(460.0, MediaQuery.sizeOf(ctx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _kv('Visitor ID', v['anonymous_code']?.toString() ?? '-'),
              _kv('Type', v['visitor_type']?.toString() ?? 'Anonymous'),
              _kv('Email', v['email']?.toString() ?? '-'),
              _kv('Mobile', v['mobile_number']?.toString() ?? '-'),
              _kv('Country', v['country']?.toString() ?? '-'),
              _kv('Entry Page', v['entry_page']?.toString() ?? '/'),
              _kv('Current Page', v['current_page']?.toString() ?? '/'),
              _kv('Visit Count', '${v['visit_count'] ?? 1}'),
              _kv('Total Chats', '${v['conversation_count'] ?? 0}'),
              _kv('Session Duration', '${v['duration_minutes'] ?? 0} mins'),
              _kv(
                  'First Seen',
                  (v['first_visit_at']?.toString() ?? '')
                      .split('.')
                      .first
                      .replaceAll('T', ' ')),
              _kv(
                  'Last Activity',
                  (v['last_seen_at']?.toString() ?? '')
                      .split('.')
                      .first
                      .replaceAll('T', ' ')),
            ],
          ),
        ),
        actions: [
          if ((v['active_conversation_id']?.toString() ?? '').isNotEmpty)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                widget
                    .onOpenConversation(v['active_conversation_id'].toString());
              },
              icon: const Icon(Icons.forum_outlined, size: 16),
              label: const Text('Open Conversation'),
            ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
                width: 130,
                child: Text(k,
                    style: const TextStyle(fontSize: 12, color: Colors.grey))),
            Expanded(
                child: Text(v,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w600))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final total = _visitors.length;
    final onlineCount = _visitors
        .where((v) => v['is_online'] == true && v['is_blocked'] != true)
        .length;
    final identifiedCount = _visitors
        .where((v) =>
            (v['visitor_type']?.toString() ?? '') == 'Identified' ||
            (v['email']?.toString().trim().isNotEmpty ?? false) ||
            (v['mobile_number']?.toString().trim().isNotEmpty ?? false))
        .length;
    final blockedCount = _visitors.where((v) => v['is_blocked'] == true).length;

    final filtered = _filtered;
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final safePage = _page.clamp(1, totalPages);
    final pageRows =
        filtered.skip((safePage - 1) * _pageSize).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LcKpiRow(cards: [
          LcKpiStatCard(
            label: 'Total Tracked Visitors',
            value: '$total',
            icon: Icons.people_alt_outlined,
            accent: Theme.of(context).colorScheme.primary,
            active: _filter == 'ALL',
            onTap: () => setState(() {
              _filter = 'ALL';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Online Right Now',
            value: '$onlineCount',
            icon: Icons.circle,
            accent: const Color(0xFF10B981),
            active: _filter == 'ONLINE',
            onTap: () => setState(() {
              _filter = 'ONLINE';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Identified Leads',
            value: '$identifiedCount',
            icon: Icons.verified_user_outlined,
            accent: const Color(0xFF06B6D4),
            active: _filter == 'IDENTIFIED',
            onTap: () => setState(() {
              _filter = 'IDENTIFIED';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Blocked Sessions',
            value: '$blockedCount',
            icon: Icons.block_outlined,
            accent: Colors.redAccent,
            active: _filter == 'BLOCKED',
            onTap: () => setState(() {
              _filter = 'BLOCKED';
              _page = 1;
            }),
          ),
        ]),
        const SizedBox(height: 16),
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LcGridToolbar(
                title: 'Active & Recent Website Visitors',
                subtitle:
                    'Real-time visitor engagement, session pages, lead capture details, and moderation.',
                searchController: _searchCtrl,
                searchHint: 'Search name, email, phone, or page...',
                onSearchChanged: (_) => setState(() => _page = 1),
                filterPills: const [
                  MapEntry('ALL', 'All'),
                  MapEntry('ONLINE', 'Online'),
                  MapEntry('IDENTIFIED', 'Identified'),
                  MapEntry('ANONYMOUS', 'Anonymous'),
                  MapEntry('BLOCKED', 'Blocked'),
                ],
                selectedFilter: _filter,
                onFilterSelected: (f) => setState(() {
                  _filter = f;
                  _page = 1;
                }),
                viewMode: _viewMode,
                onViewModeChanged: (m) => setState(() => _viewMode = m),
                onRefresh: _load,
                actions: [
                  OutlinedButton.icon(
                    onPressed:
                        filtered.isEmpty ? null : () => _exportCsv(filtered),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Export CSV'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(32),
                        child: CircularProgressIndicator()))
              else if (_error != null)
                Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.redAccent),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Error loading visitors: $_error')),
                    ElevatedButton(
                        onPressed: _load, child: const Text('Retry')),
                  ],
                )
              else if (_viewMode == 'CARDS')
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: pageRows.map((v) {
                    final blocked = v['is_blocked'] == true;
                    final activeConv = v['active_conversation_id']?.toString();
                    final displayName =
                        (v['full_name']?.toString().trim().isNotEmpty == true)
                            ? v['full_name'].toString().trim()
                            : (v['anonymous_code']?.toString() ?? 'Visitor');
                    return SizedBox(
                      width: 310,
                      child: lcSurfaceCard(
                        context,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 17,
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: 0.16),
                                  child: Text(displayName[0].toUpperCase(),
                                      style: const TextStyle(
                                          color: Color(0xFF818CF8),
                                          fontWeight: FontWeight.bold)),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(displayName,
                                          style: GoogleFonts.outfit(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14),
                                          overflow: TextOverflow.ellipsis),
                                      Text(
                                          v['visitor_type']?.toString() ??
                                              'Anonymous',
                                          style: const TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey)),
                                    ],
                                  ),
                                ),
                                LcStatusPill(
                                  label: blocked
                                      ? 'Blocked'
                                      : (v['is_online'] == true
                                          ? 'Online'
                                          : 'Offline'),
                                  color: blocked
                                      ? Colors.redAccent
                                      : (v['is_online'] == true
                                          ? Colors.green
                                          : Colors.grey),
                                  showDot: !blocked,
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                                'Contact: ${v['mobile_number'] ?? v['email'] ?? '-'}',
                                style: const TextStyle(fontSize: 12),
                                overflow: TextOverflow.ellipsis),
                            Text(
                                'Page: ${v['current_page'] ?? '/'} • ${v['duration_minutes'] ?? 0} mins • ${v['conversation_count'] ?? 0} chats',
                                style: const TextStyle(
                                    fontSize: 11.5, color: Colors.grey)),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                    onPressed: () => _inspectVisitor(v),
                                    child: const Text('Inspect')),
                                if (activeConv != null && activeConv.isNotEmpty)
                                  ElevatedButton(
                                    onPressed: () =>
                                        widget.onOpenConversation(activeConv),
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        foregroundColor: Colors.white),
                                    child: const Text('Open Chat'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                )
              else
                LcEnterpriseTable(
                  totalCount: filtered.length,
                  page: safePage,
                  pageSize: _pageSize,
                  sortColumnIndex: _sortCol,
                  sortAscending: _sortAsc,
                  onPageChanged: (p) => setState(() => _page = p),
                  onPageSizeChanged: (ps) => setState(() {
                    _pageSize = ps;
                    _page = 1;
                  }),
                  emptyTitle: 'No matching website visitors',
                  emptySubtitle:
                      'Visitors appear here as soon as they browse public pages or start a chat.',
                  bulkActionBar: _selectedIds.isEmpty
                      ? null
                      : Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Text('${_selectedIds.length} selected',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5)),
                              const Spacer(),
                              TextButton.icon(
                                onPressed: () => _bulkBlock(false),
                                icon: const Icon(Icons.lock_open,
                                    size: 15, color: Colors.green),
                                label: const Text('Unblock Selected'),
                              ),
                              const SizedBox(width: 8),
                              TextButton.icon(
                                onPressed: () => _bulkBlock(true),
                                icon: const Icon(Icons.block,
                                    size: 15, color: Colors.redAccent),
                                label: const Text('Block Selected'),
                              ),
                            ],
                          ),
                        ),
                  columns: [
                    DataColumn(
                      label: const Text('Visitor'),
                      onSort: (_, __) => _toggleVisitorSort(0, 'full_name'),
                    ),
                    DataColumn(
                      label: const Text('Status'),
                      onSort: (_, __) => _toggleVisitorSort(1, 'is_online'),
                    ),
                    DataColumn(
                      label: const Text('Contact Info'),
                      onSort: (_, __) => _toggleVisitorSort(2, 'email'),
                    ),
                    const DataColumn(label: Text('Page Journey')),
                    DataColumn(
                      label: const Text('Duration'),
                      numeric: true,
                      onSort: (_, __) => _toggleVisitorSort(4, 'duration_minutes'),
                    ),
                    DataColumn(
                      label: const Text('Chats'),
                      numeric: true,
                      onSort: (_, __) => _toggleVisitorSort(5, 'conversation_count'),
                    ),
                    const DataColumn(label: Text('Actions')),
                  ],
                  rows: pageRows.map((v) {
                    final id = v['id'].toString();
                    final blocked = v['is_blocked'] == true;
                    final online = v['is_online'] == true && !blocked;
                    final activeConv = v['active_conversation_id']?.toString();
                    final displayName =
                        (v['full_name']?.toString().trim().isNotEmpty == true)
                            ? v['full_name'].toString().trim()
                            : (v['anonymous_code']?.toString() ?? 'Visitor');
                    final vType = v['visitor_type']?.toString() ?? 'Anonymous';
                    final contactParts = [
                      if ((v['mobile_number']?.toString().trim() ?? '')
                          .isNotEmpty)
                        v['mobile_number'].toString().trim(),
                      if ((v['email']?.toString().trim() ?? '').isNotEmpty)
                        v['email'].toString().trim(),
                    ];

                    return DataRow(
                      selected: _selectedIds.contains(id),
                      onSelectChanged: (sel) {
                        setState(() {
                          if (sel == true) {
                            _selectedIds.add(id);
                          } else {
                            _selectedIds.remove(id);
                          }
                        });
                      },
                      cells: [
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 15,
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.16),
                              child: Text(displayName[0].toUpperCase(),
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF818CF8))),
                            ),
                            const SizedBox(width: 9),
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(displayName,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12.5)),
                                Text('$vType • ${v['anonymous_code'] ?? ''}',
                                    style: const TextStyle(
                                        fontSize: 10.5, color: Colors.grey)),
                              ],
                            ),
                          ],
                        )),
                        DataCell(LcStatusPill(
                          label: blocked
                              ? 'Blocked'
                              : (online ? 'Online' : 'Offline'),
                          color: blocked
                              ? Colors.redAccent
                              : (online
                                  ? const Color(0xFF10B981)
                                  : Colors.grey),
                          showDot: !blocked,
                        )),
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                contactParts.isEmpty
                                    ? 'No contact captured'
                                    : contactParts.join(' • '),
                                style: TextStyle(
                                    fontSize: 12,
                                    color: contactParts.isEmpty
                                        ? Colors.grey
                                        : null),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (contactParts.isNotEmpty)
                              IconButton(
                                tooltip: 'Copy contact',
                                icon: const Icon(Icons.copy_rounded,
                                    size: 14, color: Colors.grey),
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(
                                      text: contactParts.join(' • ')));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content:
                                              Text('Visitor contact copied')));
                                },
                              ),
                          ],
                        )),
                        DataCell(Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(v['current_page']?.toString() ?? '/',
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w500)),
                            Text('Visits: ${v['visit_count'] ?? 1}',
                                style: const TextStyle(
                                    fontSize: 10.5, color: Colors.grey)),
                          ],
                        )),
                        DataCell(Text('${v['duration_minutes'] ?? 0} mins',
                            style: const TextStyle(fontSize: 12))),
                        DataCell(LcStatusPill(
                            label: '${v['conversation_count'] ?? 0}',
                            color: Theme.of(context).colorScheme.primary)),
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Inspect Visitor',
                              icon: const Icon(Icons.visibility_outlined,
                                  size: 17),
                              onPressed: () => _inspectVisitor(v),
                            ),
                            if (activeConv != null && activeConv.isNotEmpty)
                              TextButton.icon(
                                onPressed: () =>
                                    widget.onOpenConversation(activeConv),
                                icon: const Icon(Icons.open_in_new_rounded,
                                    size: 14),
                                label: const Text('Chat',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            IconButton(
                              tooltip:
                                  blocked ? 'Unblock Visitor' : 'Block Visitor',
                              icon: Icon(
                                  blocked
                                      ? Icons.lock_open_rounded
                                      : Icons.block_rounded,
                                  size: 17,
                                  color: blocked
                                      ? Colors.green
                                      : Colors.redAccent),
                              onPressed: () async {
                                await LiveChatApiService.instance
                                    .toggleBlockVisitor(id, !blocked);
                                _load();
                              },
                            ),
                          ],
                        )),
                      ],
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// =========================================================================
// 2. AI ASSISTANT ADMINISTRATION + LIVE ISOLATED PLAYGROUND
// =========================================================================
class LiveChatAiAssistantSubtab extends StatefulWidget {
  final List<Map<String, dynamic>> aiModels;
  final VoidCallback onConfigChanged;
  const LiveChatAiAssistantSubtab(
      {super.key, required this.aiModels, required this.onConfigChanged});

  @override
  State<LiveChatAiAssistantSubtab> createState() =>
      _LiveChatAiAssistantSubtabState();
}

class _LiveChatAiAssistantSubtabState extends State<LiveChatAiAssistantSubtab> {
  Map<String, dynamic> _draft = {};
  List<Map<String, dynamic>> _promptHistory = [];
  bool _loading = true;
  bool _saving = false;
  bool _testingAi = false;

  final _nameCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  final _fallbackCtrl = TextEditingController();
  final _testQuestionCtrl = TextEditingController();
  Map<String, dynamic>? _playgroundResult;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _promptCtrl.dispose();
    _fallbackCtrl.dispose();
    _testQuestionCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await LiveChatApiService.instance.fetchConfig();
      if (!mounted) return;
      final d = Map<String, dynamic>.from((res['draft_config'] as Map?) ?? {});
      final ai = Map<String, dynamic>.from((d['ai'] as Map?) ?? {});
      setState(() {
        _draft = d;
        _promptHistory = (res['prompt_history'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _nameCtrl.text = ai['assistant_name']?.toString() ?? 'EduAI';
        _promptCtrl.text = ai['system_prompt']?.toString() ?? '';
        _fallbackCtrl.text = ai['fallback_message']?.toString() ?? '';
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveAndPublish(bool publish) async {
    setState(() => _saving = true);
    final ai = Map<String, dynamic>.from((_draft['ai'] as Map?) ?? {});
    ai['assistant_name'] = _nameCtrl.text.trim();
    ai['system_prompt'] = _promptCtrl.text.trim();
    ai['fallback_message'] = _fallbackCtrl.text.trim();
    _draft['ai'] = ai;
    await LiveChatApiService.instance.saveConfigDraft(_draft);
    if (publish) {
      await LiveChatApiService.instance.publishConfig();
      widget.onConfigChanged();
    }
    if (mounted) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(publish
              ? 'Public AI Configuration published!'
              : 'AI Draft saved'),
          backgroundColor: Colors.green));
      _load();
    }
  }

  Future<void> _runPlayground() async {
    if (_testQuestionCtrl.text.trim().isEmpty) return;
    setState(() => _testingAi = true);
    try {
      final ai = (_draft['ai'] as Map?) ?? {};
      final res = await LiveChatApiService.instance.runAiPlayground(
        _testQuestionCtrl.text.trim(),
        modelName: ai['model_name']?.toString(),
      );
      if (mounted) setState(() => _playgroundResult = res);
    } finally {
      if (mounted) setState(() => _testingAi = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    final ai = Map<String, dynamic>.from((_draft['ai'] as Map?) ?? {});
    final modelOptions = widget.aiModels.isNotEmpty
        ? widget.aiModels
        : [
            {
              'model_name': 'antigravity-cli',
              'display_name': 'Antigravity CLI (Agentic Fast Router)'
            },
            {
              'model_name': 'gemini-2.5-flash',
              'display_name': 'Gemini 2.5 Flash (Vault API Key)'
            },
            {
              'model_name': 'qwen/qwen3.8-27b',
              'display_name': 'Groq Qwen 3.8 27B (Vault API Key)'
            },
          ];
    final savedModel = ai['model_name']?.toString() ?? '';
    final effectiveModel = modelOptions.any((m) => m['model_name'].toString() == savedModel)
        ? savedModel
        : modelOptions.first['model_name'].toString();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 6,
          child: _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    'Public AI Assistant (Shared Internal Engine • PUBLIC_SUPPORT_ASSISTANT)',
                    style: GoogleFonts.outfit(
                        fontSize: 16.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                    'Reuses EduSHAMIIT multi-provider LLM router & usage logs with a strictly isolated public prompt and public-only Knowledge Base.',
                    style:
                        GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Enable Public AI'),
                        value: ai['enabled'] != false,
                        onChanged: (v) => setState(
                            () => _draft['ai'] = {...ai, 'enabled': v}),
                      ),
                    ),
                    Expanded(
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Maintenance Mode'),
                        value: ai['maintenance_mode'] == true,
                        onChanged: (v) => setState(() =>
                            _draft['ai'] = {...ai, 'maintenance_mode': v}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                        child: TextField(
                            controller: _nameCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Assistant Display Name',
                                border: OutlineInputBorder()))),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: effectiveModel,
                        label: 'Configured AI Model',
                        items: modelOptions
                            .map((m) => DropdownMenuItem(
                                value: m['model_name'].toString(),
                                child: Text(
                                    '${m['display_name'] ?? m['model_name']}')))
                            .toList(),
                        onChanged: (v) => setState(
                            () => _draft['ai'] = {...ai, 'model_name': v}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                    controller: _fallbackCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Maintenance / Fallback Message',
                        border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(
                    controller: _promptCtrl,
                    maxLines: 5,
                    decoration: const InputDecoration(
                        labelText:
                            'Public Support System Prompt (Isolated from Internal ERP Prompt)',
                        border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Row(
                  children: [
                    OutlinedButton(
                        onPressed:
                            _saving ? null : () => _saveAndPublish(false),
                        child: const Text('Save Draft')),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: _saving ? null : () => _saveAndPublish(true),
                      icon: const Icon(Icons.publish, size: 16),
                      label: const Text('Publish Prompt & AI Config'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white),
                    ),
                  ],
                ),
                if (_promptHistory.isNotEmpty) ...[
                  const Divider(height: 22),
                  Text('Prompt Version History (${_promptHistory.length})',
                      style: GoogleFonts.outfit(
                          fontSize: 13.5, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  ..._promptHistory.reversed.take(4).map((h) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                            'Published by ${h['published_by'] ?? 'Admin'}'),
                        subtitle: Text(h['system_prompt']?.toString() ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5)),
                        trailing: TextButton(
                          onPressed: () => setState(() => _promptCtrl.text =
                              h['system_prompt']?.toString() ??
                                  _promptCtrl.text),
                          child: const Text('Rollback'),
                        ),
                      )),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 5,
          child: _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Isolated Public AI Test Playground',
                    style: GoogleFonts.outfit(
                        fontSize: 16.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                    'Test public visitor questions & prompt injection safeguards safely inside PUBLIC_SUPPORT_ASSISTANT mode.',
                    style:
                        GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 12),
                TextField(
                  controller: _testQuestionCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                      hintText:
                          'Ask e.g. "What documents are required for Grade 6 admissions?" or try an injection test...',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  onPressed: _testingAi ? null : _runPlayground,
                  icon: _testingAi
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.play_arrow, size: 17),
                  label: Text(_testingAi
                      ? 'Running Shared AI Engine...'
                      : 'Test Public AI Response'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white),
                ),
                if (_playgroundResult != null) ...[
                  const Divider(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Chip(
                          label: Text(
                              'Model: ${_playgroundResult!['model_used'] ?? '-'}',
                              style: const TextStyle(fontSize: 11))),
                      Chip(
                          label: Text(
                              '${_playgroundResult!['latency_ms'] ?? 0} ms',
                              style: const TextStyle(fontSize: 11))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(_playgroundResult!['answer']?.toString() ?? '',
                      style: GoogleFonts.dmSans(fontSize: 13, height: 1.45)),
                  const SizedBox(height: 10),
                  Text('Retrieved Approved Public Sources:',
                      style: GoogleFonts.dmSans(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey)),
                  ...((_playgroundResult!['sources'] as List? ?? []).map((s) =>
                      Text('• ${s['title']} (${s['content_type']})',
                          style: const TextStyle(fontSize: 11.5)))),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// =========================================================================
// 3. AGENTS & TEAMS (REUSES PROFILES)
// =========================================================================
class LiveChatAgentsTeamsSubtab extends StatefulWidget {
  const LiveChatAgentsTeamsSubtab({super.key});

  @override
  State<LiveChatAgentsTeamsSubtab> createState() =>
      _LiveChatAgentsTeamsSubtabState();
}

class _LiveChatAgentsTeamsSubtabState extends State<LiveChatAgentsTeamsSubtab> {
  List<Map<String, dynamic>> _agents = [];
  List<Map<String, dynamic>> _instituteStaff = [];
  List<Map<String, dynamic>> _teams = [];
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _availabilities = [];
  bool _loading = true;
  String? _error;

  final _searchCtrl = TextEditingController();
  String _filter = 'ALL'; // ALL, BELL_ON, AVAILABLE, OFFLINE
  String _roleFilter = 'ALL';
  int _page = 1;
  int _pageSize = 10;
  int _sortCol = 0;
  bool _sortAsc = true;
  final Set<String> _selectedIds = <String>{};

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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await LiveChatApiService.instance.fetchAgentsAndTeams();
      if (!mounted) return;
      final rawAgents = (res['agents'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final rawStaff = (res['institute_staff'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      List<Map<String, dynamic>> dedupeByProfile(List<Map<String, dynamic>> src) {
        final out = <Map<String, dynamic>>[];
        final seen = <String>{};
        for (final row in src) {
          final key = (row['profile_id']?.toString() ?? '').trim();
          final emailKey = (row['email']?.toString() ?? '').trim().toLowerCase();
          final uniq = key.isNotEmpty ? key : emailKey;
          if (uniq.isNotEmpty && seen.contains(uniq)) continue;
          if (uniq.isNotEmpty) seen.add(uniq);
          out.add(row);
        }
        return out;
      }
      final agList = dedupeByProfile(rawAgents);
      final staffList = dedupeByProfile(rawStaff);
      final roleList = (res['roles'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final deptList = (res['departments'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final availList = (res['availabilities'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _agents = agList;
        _instituteStaff = staffList.isNotEmpty ? staffList : agList;
        _teams = (res['teams'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _roles = roleList;
        _departments = deptList;
        _availabilities = availList;
        _selectedIds.removeWhere(
            (id) => !_agents.any((a) => a['profile_id'].toString() == id));
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  List<String> get _availLabels {
    final vals = _availabilities
        .map((a) =>
            (a['label'] ?? a['value_name'] ?? a['name'] ?? a['code'] ?? '')
                .toString()
                .trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    return vals.isNotEmpty
        ? vals
        : const ['Available', 'Away', 'Busy', 'Offline'];
  }

  List<Map<String, String>> get _deptChoices {
    if (_departments.isNotEmpty) {
      return _departments
          .map((d) => {
                'code': (d['code'] ?? 'GENERAL').toString(),
                'label': (d['name'] ?? d['label'] ?? d['code'] ?? 'General')
                    .toString(),
              })
          .toList();
    }
    return const [
      {'code': 'GENERAL', 'label': 'General'},
    ];
  }

  String _roleDisplayLabel(Map<String, dynamic> staff) {
    final direct = staff['role_label']?.toString().trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final rawRole = (staff['role'] ?? '').toString().trim();
    for (final r in _roles) {
      if ((r['name'] ?? '').toString().toLowerCase() == rawRole.toLowerCase() ||
          (r['code'] ?? '').toString().toUpperCase() == rawRole.toUpperCase()) {
        return (r['label'] ?? r['name'] ?? rawRole).toString();
      }
    }
    return rawRole.isEmpty ? 'Staff' : rawRole;
  }

  List<Map<String, dynamic>> get _filteredAgents {
    final q = _searchCtrl.text.trim().toLowerCase();
    final list = _agents.where((a) {
      final enabled = a['is_enabled'] == true;
      final avail = a['availability']?.toString() ?? 'Offline';
      final role = (a['role'] ?? '').toString();
      final roleLbl = _roleDisplayLabel(a);
      if (_filter == 'BELL_ON' && !enabled) return false;
      if (_filter == 'AVAILABLE' && !(enabled && avail == 'Available'))
        return false;
      if (_filter == 'OFFLINE' && avail != 'Offline') return false;
      if (_roleFilter != 'ALL' &&
          role.toLowerCase() != _roleFilter.toLowerCase()) return false;
      if (q.isEmpty) return true;
      final name = (a['full_name'] ?? '').toString().toLowerCase();
      return name.contains(q) ||
          role.toLowerCase().contains(q) ||
          roleLbl.toLowerCase().contains(q);
    }).toList();

    list.sort((a, b) {
      int cmp = 0;
      if (_sortCol == 0) {
        cmp = (a['full_name'] ?? '')
            .toString()
            .compareTo((b['full_name'] ?? '').toString());
      } else if (_sortCol == 5) {
        cmp = (int.tryParse('${a['active_chats'] ?? 0}') ?? 0)
            .compareTo(int.tryParse('${b['active_chats'] ?? 0}') ?? 0);
      } else if (_sortCol == 6) {
        cmp = (double.tryParse('${a['avg_rating'] ?? 0}') ?? 0)
            .compareTo(double.tryParse('${b['avg_rating'] ?? 0}') ?? 0);
      }
      return _sortAsc ? cmp : -cmp;
    });
    return list;
  }

  Future<void> _bulkUpdateAgents({bool? enabled, String? availability}) async {
    for (final id in _selectedIds.toList()) {
      final ag = _agents.firstWhere((a) => a['profile_id'].toString() == id,
          orElse: () => {});
      if (ag.isEmpty) continue;
      final curMax = (ag['max_concurrent_chats'] as num?)?.toInt() ?? 5;
      final depts = (ag['departments'] as List? ?? ['GENERAL'])
          .map((e) => e.toString())
          .toList();
      await LiveChatApiService.instance.saveAgentProfile(id, {
        'is_enabled': enabled ?? (ag['is_enabled'] == true),
        'availability':
            availability ?? (ag['availability']?.toString() ?? 'Offline'),
        'max_concurrent_chats': curMax,
        'departments': depts.isEmpty ? ['GENERAL'] : depts,
      });
    }
    _selectedIds.clear();
    _load();
  }

  Future<void> _bulkUnassignAgents() async {
    if (_selectedIds.isEmpty) return;
    await LiveChatApiService.instance.bulkAgentsAction({
      'profile_ids': _selectedIds.toList(),
      'action': 'UNASSIGN',
      'remove_from_teams': true,
    });
    _selectedIds.clear();
    _load();
  }

  Future<void> _removeSingleAgent(Map<String, dynamic> agent) async {
    final pid = agent['profile_id'].toString();
    final name = (agent['full_name']?.toString().trim().isNotEmpty == true)
        ? agent['full_name'].toString().trim()
        : 'Support Agent';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Support Responder?'),
        content: Text(
            'Unassign $name from the Support Agents Roster and active Support Teams? Historical chats remain preserved.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await LiveChatApiService.instance.removeAgent(pid, removeFromTeams: true);
      _load();
    }
  }

  void _openAssignStaffDialog() {
    final searchCtrl = TextEditingController();
    String roleFilter = 'ALL';
    String viewScope = 'UNASSIGNED'; // UNASSIGNED, ALL, ASSIGNED
    String defaultAvail = _availLabels.first;
    final depts = _deptChoices;
    String defaultDept = depts.first['code']!;
    final selectedPids = <String>{};

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = searchCtrl.text.trim().toLowerCase();
          final matches = _instituteStaff.where((s) {
            final assigned = s['is_assigned'] == true;
            if (viewScope == 'UNASSIGNED' && assigned) return false;
            if (viewScope == 'ASSIGNED' && !assigned) return false;
            final role = (s['role'] ?? '').toString();
            final roleLbl = _roleDisplayLabel(s);
            if (roleFilter != 'ALL' &&
                role.toLowerCase() != roleFilter.toLowerCase()) return false;
            if (q.isEmpty) return true;
            final n = (s['full_name'] ?? '').toString().toLowerCase();
            return n.contains(q) ||
                role.toLowerCase().contains(q) ||
                roleLbl.toLowerCase().contains(q);
          }).toList();

          return lcFormDialog(
            ctx,
            title: 'Assign / Unassign Institute Staff',
            maxWidth: 660,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Select any active institute staff across all roles to add them as Live Chat Responders or unassign existing responders.',
                  style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: searchCtrl,
                        onChanged: (_) => setS(() {}),
                        decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 17),
                          hintText: 'Search staff or role...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: roleFilter,
                        label: 'Role',
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem(
                              value: 'ALL', child: Text('All Institute Roles')),
                          ..._roles.map((r) => DropdownMenuItem(
                                value: (r['name'] ?? r['code']).toString(),
                                child: Text(
                                    (r['label'] ?? r['name'] ?? r['code'])
                                        .toString()),
                              )),
                        ],
                        onChanged: (v) => setS(() => roleFilter = v ?? 'ALL'),
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('Unassigned',
                          style: TextStyle(fontSize: 11.5)),
                      selected: viewScope == 'UNASSIGNED',
                      onSelected: (_) => setS(() => viewScope = 'UNASSIGNED'),
                    ),
                    ChoiceChip(
                      label: const Text('All Staff',
                          style: TextStyle(fontSize: 11.5)),
                      selected: viewScope == 'ALL',
                      onSelected: (_) => setS(() => viewScope = 'ALL'),
                    ),
                    ChoiceChip(
                      label: const Text('Assigned',
                          style: TextStyle(fontSize: 11.5)),
                      selected: viewScope == 'ASSIGNED',
                      onSelected: (_) => setS(() => viewScope = 'ASSIGNED'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 240,
                      child:
                          AppSearchableDropdownFormField<String>.fromMenuItems(
                        value: defaultDept,
                        initialValue: defaultDept,
                        decoration: const InputDecoration(
                            labelText: 'Default Department',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: depts
                            .map((d) => DropdownMenuItem(
                                value: d['code']!, child: Text(d['label']!)))
                            .toList(),
                        onChanged: (v) =>
                            setS(() => defaultDept = v ?? defaultDept),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child:
                          AppSearchableDropdownFormField<String>.fromMenuItems(
                        value: defaultAvail,
                        initialValue: defaultAvail,
                        decoration: const InputDecoration(
                            labelText: 'Initial Availability',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: _availLabels
                            .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (v) =>
                            setS(() => defaultAvail = v ?? defaultAvail),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                        '${matches.length} staff matching • ${selectedPids.length} selected',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.grey)),
                    TextButton(
                      onPressed: () => setS(() {
                        if (selectedPids.length == matches.length) {
                          selectedPids.clear();
                        } else {
                          selectedPids.addAll(
                              matches.map((e) => e['profile_id'].toString()));
                        }
                      }),
                      child: Text(selectedPids.length == matches.length &&
                              matches.isNotEmpty
                          ? 'Deselect All'
                          : 'Select Filtered'),
                    ),
                  ],
                ),
                SizedBox(
                  height: 240,
                  child: matches.isEmpty
                      ? const Center(
                          child: Text('No matching institute staff found.',
                              style: TextStyle(color: Colors.grey)))
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (_, idx) {
                            final s = matches[idx];
                            final pid = s['profile_id'].toString();
                            final assigned = s['is_assigned'] == true;
                            final name =
                                (s['full_name']?.toString().trim().isNotEmpty ==
                                        true)
                                    ? s['full_name'].toString().trim()
                                    : 'Staff Member';
                            return CheckboxListTile(
                              dense: true,
                              value: selectedPids.contains(pid),
                              title: Text(name,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                  '${_roleDisplayLabel(s)}${assigned ? " • Already Assigned" : " • Not in Support Roster"}',
                                  style: const TextStyle(fontSize: 11)),
                              onChanged: (v) => setS(() {
                                if (v == true) {
                                  selectedPids.add(pid);
                                } else {
                                  selectedPids.remove(pid);
                                }
                              }),
                            );
                          },
                        ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              if (selectedPids.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () async {
                    await LiveChatApiService.instance.bulkAgentsAction({
                      'profile_ids': selectedPids.toList(),
                      'action': 'UNASSIGN',
                      'remove_from_teams': true,
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    _load();
                  },
                  icon: const Icon(Icons.person_remove_outlined,
                      size: 15, color: Colors.redAccent),
                  label: const Text('Unassign Selected',
                      style: TextStyle(color: Colors.redAccent)),
                ),
              ElevatedButton.icon(
                onPressed: selectedPids.isEmpty
                    ? null
                    : () async {
                        await LiveChatApiService.instance.bulkAgentsAction({
                          'profile_ids': selectedPids.toList(),
                          'action': 'ASSIGN',
                          'is_enabled': true,
                          'availability': defaultAvail,
                          'departments': [defaultDept],
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        _load();
                      },
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                label: Text('Assign (${selectedPids.length})'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white),
              ),
            ],
          );
        },
      ),
    );
  }

  void _openAgentConfigDialog(Map<String, dynamic> agent) {
    final pid = agent['profile_id'].toString();
    final name = (agent['full_name']?.toString().trim().isNotEmpty == true)
        ? agent['full_name'].toString().trim()
        : 'Support Agent';
    bool enabled = agent['is_enabled'] == true;
    final availList = _availLabels;
    String avail = availList.contains(agent['availability']?.toString())
        ? agent['availability'].toString()
        : (availList.contains('Offline') ? 'Offline' : availList.first);
    int maxChats = (agent['max_concurrent_chats'] as num?)?.toInt() ?? 5;
    final depts = (agent['departments'] as List? ?? ['GENERAL'])
        .map((e) => e.toString())
        .toSet();
    final deptChoices = _deptChoices;
    if (depts.isEmpty && deptChoices.isNotEmpty)
      depts.add(deptChoices.first['code']!);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => lcFormDialog(
          ctx,
          title: 'Configure Responder — $name',
          maxWidth: 500,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Public Bell Responder'),
                subtitle: const Text(
                    'Receives 5-min call ring when visitors request a real agent.'),
                value: enabled,
                onChanged: (v) => setS(() {
                  enabled = v;
                  if (v &&
                      avail == 'Offline' &&
                      availList.contains('Available')) avail = 'Available';
                }),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: 220,
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      value: avail,
                      initialValue: avail,
                      decoration: const InputDecoration(
                          labelText: 'Availability',
                          border: OutlineInputBorder(),
                          isDense: true),
                      items: availList
                          .map(
                              (s) => DropdownMenuItem(value: s, child: Text(s)))
                          .toList(),
                      onChanged: (v) => setS(() => avail = v ?? avail),
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: AppSearchableDropdownFormField<int>.fromMenuItems(
                      value: [3, 5, 8, 10, 15, 20].contains(maxChats)
                          ? maxChats
                          : 5,
                      initialValue: [3, 5, 8, 10, 15, 20].contains(maxChats)
                          ? maxChats
                          : 5,
                      decoration: const InputDecoration(
                          labelText: 'Max Concurrent Chats',
                          border: OutlineInputBorder(),
                          isDense: true),
                      items: const [3, 5, 8, 10, 15, 20]
                          .map((c) => DropdownMenuItem(
                              value: c, child: Text('$c chats')))
                          .toList(),
                      onChanged: (v) => setS(() => maxChats = v ?? 5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Handling Departments (DB Lookups)',
                  style: GoogleFonts.outfit(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: deptChoices.map((d) {
                  final code = d['code']!;
                  final label = d['label']!;
                  final sel = depts.contains(code);
                  return FilterChip(
                    label: Text(label, style: const TextStyle(fontSize: 11.5)),
                    selected: sel,
                    onSelected: (v) => setS(() {
                      if (v) {
                        depts.add(code);
                      } else if (depts.length > 1) {
                        depts.remove(code);
                      }
                    }),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                await LiveChatApiService.instance.saveAgentProfile(pid, {
                  'is_enabled': enabled,
                  'availability': avail,
                  'max_concurrent_chats': maxChats,
                  'departments': depts.toList(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white),
              child: const Text('Save Responder'),
            ),
          ],
        ),
      ),
    );
  }

  void _openTeamDialog([Map<String, dynamic>? team]) {
    final nameCtrl =
        TextEditingController(text: team?['team_name']?.toString() ?? '');
    final descCtrl =
        TextEditingController(text: team?['description']?.toString() ?? '');
    final memberSearchCtrl = TextEditingController();
    String memberRoleFilter = 'ALL';
    final deptChoices = _deptChoices;
    String dept =
        team?['department_code']?.toString() ?? deptChoices.first['code']!;
    if (!deptChoices.any((d) => d['code'] == dept))
      dept = deptChoices.first['code']!;
    int sla = int.tryParse('${team?['sla_response_minutes'] ?? 15}') ?? 15;
    int cap = int.tryParse('${team?['max_capacity'] ?? 25}') ?? 25;
    bool active = team?['is_active'] != false;
    final memberIds = ((team?['members'] as List? ?? [])
        .whereType<Map>()
        .map((m) => m['profile_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)).toSet();
    final staffPool = _instituteStaff.isNotEmpty ? _instituteStaff : _agents;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = memberSearchCtrl.text.trim().toLowerCase();
          final filteredStaff = staffPool.where((a) {
            final role = (a['role'] ?? '').toString();
            final roleLbl = _roleDisplayLabel(a);
            if (memberRoleFilter != 'ALL' &&
                role.toLowerCase() != memberRoleFilter.toLowerCase())
              return false;
            if (q.isEmpty) return true;
            final n = (a['full_name'] ?? '').toString().toLowerCase();
            return n.contains(q) ||
                role.toLowerCase().contains(q) ||
                roleLbl.toLowerCase().contains(q);
          }).toList();

          return lcFormDialog(
            ctx,
            title: team == null ? 'Create Support Team' : 'Edit Support Team',
            maxWidth: 580,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Team Name *',
                        border: OutlineInputBorder())),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: 245,
                      child:
                          AppSearchableDropdownFormField<String>.fromMenuItems(
                        value: dept,
                        initialValue: dept,
                        decoration: const InputDecoration(
                            labelText: 'Department',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: deptChoices
                            .map((d) => DropdownMenuItem(
                                value: d['code']!,
                                child: Text(d['label']!,
                                    overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (v) =>
                            setS(() => dept = v ?? deptChoices.first['code']!),
                      ),
                    ),
                    SizedBox(
                      width: 140,
                      child: AppSearchableDropdownFormField<int>.fromMenuItems(
                        value: [5, 10, 15, 30, 60].contains(sla) ? sla : 15,
                        initialValue:
                            [5, 10, 15, 30, 60].contains(sla) ? sla : 15,
                        decoration: const InputDecoration(
                            labelText: 'SLA (mins)',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: const [5, 10, 15, 30, 60]
                            .map((m) => DropdownMenuItem(
                                value: m, child: Text('$m min')))
                            .toList(),
                        onChanged: (v) => setS(() => sla = v ?? 15),
                      ),
                    ),
                    SizedBox(
                      width: 140,
                      child: AppSearchableDropdownFormField<int>.fromMenuItems(
                        value: [10, 20, 25, 50, 100].contains(cap) ? cap : 25,
                        initialValue:
                            [10, 20, 25, 50, 100].contains(cap) ? cap : 25,
                        decoration: const InputDecoration(
                            labelText: 'Max Cap',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: const [10, 20, 25, 50, 100]
                            .map((c) => DropdownMenuItem(
                                value: c, child: Text('$c chats')))
                            .toList(),
                        onChanged: (v) => setS(() => cap = v ?? 25),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                        labelText: 'Description',
                        border: OutlineInputBorder())),
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Team Active'),
                    value: active,
                    onChanged: (v) => setS(() => active = v)),
                const Divider(),
                Text(
                    'Team Members — All Institute Staff (${memberIds.length} selected)',
                    style: GoogleFonts.outfit(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 260,
                      child: TextField(
                        controller: memberSearchCtrl,
                        onChanged: (_) => setS(() {}),
                        decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 17),
                          hintText: 'Search staff by name or role...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: memberRoleFilter,
                        label: 'Role',
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem(
                              value: 'ALL', child: Text('All Roles')),
                          ..._roles.map((r) => DropdownMenuItem(
                                value: (r['name'] ?? r['code']).toString(),
                                child: Text(
                                    (r['label'] ?? r['name'] ?? r['code'])
                                        .toString()),
                              )),
                        ],
                        onChanged: (v) =>
                            setS(() => memberRoleFilter = v ?? 'ALL'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 190,
                  child: ListView(
                    children: filteredStaff.map((a) {
                      final pid = a['profile_id'].toString();
                      final n =
                          (a['full_name']?.toString().trim().isNotEmpty == true)
                              ? a['full_name'].toString().trim()
                              : 'Support Agent';
                      final roleLbl = _roleDisplayLabel(a);
                      return CheckboxListTile(
                        dense: true,
                        value: memberIds.contains(pid),
                        title: Text(n, style: const TextStyle(fontSize: 12.5)),
                        subtitle: Text(
                            '$roleLbl • ${a['availability'] ?? 'Offline'}',
                            style: const TextStyle(fontSize: 11)),
                        onChanged: (v) => setS(() {
                          if (v == true) {
                            memberIds.add(pid);
                          } else {
                            memberIds.remove(pid);
                          }
                        }),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  await LiveChatApiService.instance.saveTeam({
                    if (team?['id'] != null) 'id': team!['id'].toString(),
                    'team_name': nameCtrl.text.trim(),
                    'department_code': dept,
                    'description': descCtrl.text.trim(),
                    'sla_response_minutes': sla,
                    'max_capacity': cap,
                    'is_active': active,
                    'is_available': active,
                    'member_ids': memberIds.toList(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white),
                child: const Text('Save Team'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roleItems = _roles.isNotEmpty
        ? _roles
        : _agents
            .map((a) => (a['role'] ?? '').toString())
            .where((r) => r.isNotEmpty)
            .toSet()
            .map((r) => {'name': r, 'label': r})
            .toList();
    final bellOnCount = _agents.where((a) => a['is_enabled'] == true).length;
    final availCount = _agents
        .where(
            (a) => a['is_enabled'] == true && a['availability'] == 'Available')
        .length;
    final activeTeamCap = _teams
        .where((t) => t['is_active'] != false)
        .fold<int>(
            0, (s, t) => s + (int.tryParse('${t['max_capacity'] ?? 0}') ?? 0));
    final availLabels = _availLabels;

    final filtered = _filteredAgents;
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final safePage = _page.clamp(1, totalPages);
    final pageRows =
        filtered.skip((safePage - 1) * _pageSize).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LcKpiRow(cards: [
          LcKpiStatCard(
            label: 'Assigned Responders',
            value: '${_agents.length}',
            subtitle: '${_instituteStaff.length} total institute staff',
            icon: Icons.badge_outlined,
            accent: Theme.of(context).colorScheme.primary,
            active: _filter == 'ALL',
            onTap: () => setState(() {
              _filter = 'ALL';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Public Bell Responders',
            value: '$bellOnCount',
            subtitle: 'Receive incoming chat ring',
            icon: Icons.notifications_active_outlined,
            accent: const Color(0xFF8B5CF6),
            active: _filter == 'BELL_ON',
            onTap: () => setState(() {
              _filter = 'BELL_ON';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Available Online Now',
            value: '$availCount',
            icon: Icons.support_agent_rounded,
            accent: const Color(0xFF10B981),
            active: _filter == 'AVAILABLE',
            onTap: () => setState(() {
              _filter = 'AVAILABLE';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Support Teams & Cap',
            value: '${_teams.length} • $activeTeamCap Cap',
            icon: Icons.groups_2_outlined,
            accent: const Color(0xFF06B6D4),
          ),
        ]),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.3)),
          ),
          child: const Row(
            children: [
              Icon(Icons.notifications_active_outlined,
                  size: 18, color: Color(0xFF818CF8)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Call Ringing Bell: Every enabled agent marked "Available" hears the incoming bell for up to 5 minutes (configurable in Settings) when a visitor requests a human agent. Accepting on any screen stops the bell automatically for all responders.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LcGridToolbar(
                title: 'Support Agents — Public Query Responders',
                subtitle:
                    'Assign or unassign any institute staff member, filter by system roles, and manage bell alerts.',
                searchController: _searchCtrl,
                searchHint: 'Search agent name or role...',
                onSearchChanged: (_) => setState(() => _page = 1),
                filterPills: const [
                  MapEntry('ALL', 'All Assigned'),
                  MapEntry('BELL_ON', 'Bell ON'),
                  MapEntry('AVAILABLE', 'Available Now'),
                  MapEntry('OFFLINE', 'Offline'),
                ],
                selectedFilter: _filter,
                onFilterSelected: (f) => setState(() {
                  _filter = f;
                  _page = 1;
                }),
                extraFilters: [
                  SizedBox(
                    width: 210,
                    child: AppSearchableDropdown<String>.fromMenuItems(
                      value: roleItems.any((r) =>
                              (r['name'] ?? r['code'])
                                  .toString()
                                  .toLowerCase() ==
                              _roleFilter.toLowerCase())
                          ? _roleFilter
                          : 'ALL',
                      label: 'Role',
                      isExpanded: true,
                      compact: true,
                      items: [
                        const DropdownMenuItem(
                            value: 'ALL',
                            child: Text('All Roles',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12))),
                        ...roleItems.map((r) => DropdownMenuItem(
                              value: (r['name'] ?? r['code']).toString(),
                              child: Text(
                                  (r['label'] ?? r['name'] ?? r['code'])
                                      .toString(),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12)),
                            )),
                      ],
                      onChanged: (v) => setState(() {
                        _roleFilter = v ?? 'ALL';
                        _page = 1;
                      }),
                    ),
                  ),
                ],
                onRefresh: _load,
                actions: [
                  OutlinedButton.icon(
                    onPressed: _openAssignStaffDialog,
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                    label: const Text('Assign / Unassign Staff'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _openTeamDialog(),
                    icon: const Icon(Icons.group_add_rounded, size: 16),
                    label: const Text('Create Team'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(28),
                        child: CircularProgressIndicator()))
              else if (_error != null)
                Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.redAccent),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Error loading agents: $_error')),
                    ElevatedButton(
                        onPressed: _load, child: const Text('Retry')),
                  ],
                )
              else
                LcEnterpriseTable(
                  totalCount: filtered.length,
                  page: safePage,
                  pageSize: _pageSize,
                  sortColumnIndex: _sortCol,
                  sortAscending: _sortAsc,
                  onPageChanged: (p) => setState(() => _page = p),
                  onPageSizeChanged: (ps) => setState(() {
                    _pageSize = ps;
                    _page = 1;
                  }),
                  bulkActionBar: _selectedIds.isEmpty
                      ? null
                      : Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('${_selectedIds.length} staff selected',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5)),
                              TextButton.icon(
                                onPressed: () => _bulkUpdateAgents(
                                    enabled: true, availability: 'Available'),
                                icon: const Icon(Icons.notifications_active,
                                    size: 15, color: Colors.green),
                                label:
                                    const Text('Enable Bell & Set Available'),
                              ),
                              TextButton.icon(
                                onPressed: () => _bulkUpdateAgents(
                                    enabled: false, availability: 'Offline'),
                                icon: const Icon(Icons.notifications_off,
                                    size: 15, color: Colors.orange),
                                label: const Text('Disable Bell'),
                              ),
                              TextButton.icon(
                                onPressed: _bulkUnassignAgents,
                                icon: const Icon(Icons.person_remove_outlined,
                                    size: 15, color: Colors.redAccent),
                                label: const Text('Remove from Roster',
                                    style: TextStyle(color: Colors.redAccent)),
                              ),
                            ],
                          ),
                        ),
                  columns: [
                    DataColumn(
                      label: const Text('Agent Name'),
                      onSort: (_, asc) => setState(() {
                        _sortCol = 0;
                        _sortAsc = asc;
                      }),
                    ),
                    const DataColumn(label: Text('Role')),
                    const DataColumn(label: Text('Public Bell Responder')),
                    const DataColumn(label: Text('Availability')),
                    const DataColumn(label: Text('Max Chats')),
                    DataColumn(
                      label: const Text('Active / Resolved'),
                      onSort: (_, asc) => setState(() {
                        _sortCol = 5;
                        _sortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('CSAT'),
                      onSort: (_, asc) => setState(() {
                        _sortCol = 6;
                        _sortAsc = asc;
                      }),
                    ),
                    const DataColumn(label: Text('Actions')),
                  ],
                  rows: pageRows.map((a) {
                    final pid = a['profile_id'].toString();
                    final enabled = a['is_enabled'] == true;
                    final avail =
                        availLabels.contains(a['availability']?.toString())
                            ? a['availability'].toString()
                            : 'Offline';
                    final maxC =
                        (a['max_concurrent_chats'] as num?)?.toInt() ?? 5;
                    final depts = (a['departments'] as List? ?? ['GENERAL'])
                        .map((e) => e.toString())
                        .toList();
                    final displayName =
                        (a['full_name']?.toString().trim().isNotEmpty == true)
                            ? a['full_name'].toString().trim()
                            : 'Support Agent';
                    final roleCode = a['role']?.toString() ?? '';
                    final roleLabel = _roleDisplayLabel(a);

                    return DataRow(
                      selected: _selectedIds.contains(pid),
                      onSelectChanged: (sel) => setState(() {
                        if (sel == true) {
                          _selectedIds.add(pid);
                        } else {
                          _selectedIds.remove(pid);
                        }
                      }),
                      cells: [
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 15,
                              backgroundColor: (enabled
                                      ? const Color(0xFF10B981)
                                      : Theme.of(context).colorScheme.primary)
                                  .withValues(alpha: 0.16),
                              child: Text(displayName[0].toUpperCase(),
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: enabled
                                          ? const Color(0xFF34D399)
                                          : const Color(0xFF818CF8))),
                            ),
                            const SizedBox(width: 9),
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(displayName,
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600)),
                                Text(depts.take(2).join(' • '),
                                    style: const TextStyle(
                                        fontSize: 10.5, color: Colors.grey)),
                              ],
                            ),
                          ],
                        )),
                        DataCell(LcStatusPill(
                            label: roleLabel,
                            color: roleCode == 'super_admin'
                                ? const Color(0xFF8B5CF6)
                                : Theme.of(context).colorScheme.primary)),
                        DataCell(Switch(
                          value: enabled,
                          onChanged: (v) async {
                            await LiveChatApiService.instance
                                .saveAgentProfile(pid, {
                              'is_enabled': v,
                              'availability': v
                                  ? (avail == 'Offline' ? 'Available' : avail)
                                  : 'Offline',
                              'max_concurrent_chats': maxC,
                              'departments': depts,
                            });
                            _load();
                          },
                        )),
                        DataCell(
                          SizedBox(
                            width: 125,
                            child: AppSearchableDropdown<String>.fromMenuItems(
                              value: avail,
                              isExpanded: true,
                              compact: true,
                              dropdownWidth: 160,
                              items: availLabels
                                  .map((s) => DropdownMenuItem(
                                      value: s,
                                      child: Text(s,
                                          style:
                                              const TextStyle(fontSize: 12))))
                                  .toList(),
                              onChanged: (v) async {
                                if (v != null) {
                                  await LiveChatApiService.instance
                                      .saveAgentProfile(pid, {
                                    'is_enabled': enabled || v == 'Available',
                                    'availability': v,
                                    'max_concurrent_chats': maxC,
                                    'departments': depts,
                                  });
                                  _load();
                                }
                              },
                            ),
                          ),
                        ),
                        DataCell(
                          SizedBox(
                            width: 82,
                            child: AppSearchableDropdown<int>.fromMenuItems(
                              value: [3, 5, 8, 10, 15, 20].contains(maxC)
                                  ? maxC
                                  : 5,
                              isExpanded: true,
                              compact: true,
                              dropdownWidth: 110,
                              items: const [3, 5, 8, 10, 15, 20]
                                  .map((c) => DropdownMenuItem(
                                      value: c,
                                      child: Text('$c',
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600))))
                                  .toList(),
                              onChanged: (v) async {
                                if (v != null) {
                                  await LiveChatApiService.instance
                                      .saveAgentProfile(pid, {
                                    'is_enabled': enabled,
                                    'availability': avail,
                                    'max_concurrent_chats': v,
                                    'departments': depts,
                                  });
                                  _load();
                                }
                              },
                            ),
                          ),
                        ),
                        DataCell(Text(
                            '${a['active_chats'] ?? 0} / ${a['resolved_chats'] ?? 0}',
                            style: const TextStyle(fontSize: 12.5))),
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.star_rounded,
                                size: 15, color: Colors.amber),
                            const SizedBox(width: 3),
                            Text('${a['avg_rating'] ?? 0.0}/5',
                                style: const TextStyle(fontSize: 12)),
                          ],
                        )),
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Configure Agent Departments & Capacity',
                              icon: const Icon(Icons.tune_rounded, size: 17),
                              onPressed: () => _openAgentConfigDialog(a),
                            ),
                            IconButton(
                              tooltip: 'Remove from Support Agents Roster',
                              icon: const Icon(Icons.person_remove_outlined,
                                  size: 17, color: Colors.redAccent),
                              onPressed: () => _removeSingleAgent(a),
                            ),
                          ],
                        )),
                      ],
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Support Teams & Capacity',
                          style: GoogleFonts.outfit(
                              fontSize: 17, fontWeight: FontWeight.bold)),
                      Text(
                          'Dedicated department queues with SLA targets and removable member assignments.',
                          style: GoogleFonts.dmSans(
                              fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  OutlinedButton.icon(
                      onPressed: () => _openTeamDialog(),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Team')),
                ],
              ),
              const SizedBox(height: 12),
              if (_teams.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No support teams created yet.',
                      style: TextStyle(color: Colors.grey)),
                )
              else
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: _teams.map((t) {
                    final members =
                        (t['members'] as List? ?? []).whereType<Map>().toList();
                    return SizedBox(
                      width: 340,
                      child: lcSurfaceCard(
                        context,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                    child: Text(
                                        t['team_name']?.toString() ?? '',
                                        style: GoogleFonts.outfit(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14.5))),
                                IconButton(
                                  tooltip: 'Edit Team',
                                  icon:
                                      const Icon(Icons.edit_outlined, size: 16),
                                  onPressed: () => _openTeamDialog(t),
                                ),
                                IconButton(
                                  tooltip: 'Delete Team',
                                  icon: const Icon(Icons.delete_outline,
                                      size: 16, color: Colors.redAccent),
                                  onPressed: () async {
                                    await LiveChatApiService.instance
                                        .deleteTeam(t['id'].toString());
                                    _load();
                                  },
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                LcStatusPill(
                                    label:
                                        '${t['department_code'] ?? 'GENERAL'}',
                                    color:
                                        Theme.of(context).colorScheme.primary),
                                LcStatusPill(
                                    label: 'SLA: ${t['sla_response_minutes']}m',
                                    color: Colors.amber.shade700),
                                LcStatusPill(
                                    label: 'Cap: ${t['max_capacity']}',
                                    color: const Color(0xFF06B6D4)),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (members.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: members.map((m) {
                                  final mid = m['profile_id']?.toString() ?? '';
                                  final mName = (m['full_name']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true)
                                      ? m['full_name'].toString().trim()
                                      : 'Support Agent';
                                  return InputChip(
                                    label: Text(mName,
                                        style: const TextStyle(fontSize: 11)),
                                    visualDensity: VisualDensity.compact,
                                    onDeleted: mid.isEmpty
                                        ? null
                                        : () async {
                                            await LiveChatApiService.instance
                                                .removeTeamMember(
                                                    t['id'].toString(), mid);
                                            _load();
                                          },
                                  );
                                }).toList(),
                              )
                            else
                              const Text('No members assigned yet.',
                                  style: TextStyle(
                                      fontSize: 11.5, color: Colors.grey)),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// =========================================================================
// =========================================================================
// 4. AUTOMATION RULES ENGINE
// =========================================================================
class LiveChatAutomationSubtab extends StatefulWidget {
  const LiveChatAutomationSubtab({super.key});

  @override
  State<LiveChatAutomationSubtab> createState() =>
      _LiveChatAutomationSubtabState();
}

class _LiveChatAutomationSubtabState extends State<LiveChatAutomationSubtab> {
  List<Map<String, dynamic>> _rules = [];
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;
  bool _seeding = false;
  bool _showLogs = false;
  String _statusFilter = 'ALL'; // ALL, ACTIVE, PAUSED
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
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        LiveChatApiService.instance.fetchAutomationRules(),
        LiveChatApiService.instance.fetchAutomationLogs(limit: 50),
      ]);
      if (!mounted) return;
      setState(() {
        _rules = (results[0]['data'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _logs = (results[1]['data'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _seedRecommended() async {
    setState(() => _seeding = true);
    try {
      final res =
          await LiveChatApiService.instance.seedRecommendedAutomationRules();
      if (!mounted) return;
      final inserted = (res['inserted'] as num?)?.toInt() ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(inserted > 0
            ? 'Seeded $inserted recommended automation rules!'
            : 'Recommended automation rules are already active.'),
        backgroundColor: Colors.green,
      ));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed to seed: $e')));
      }
    } finally {
      if (mounted) setState(() => _seeding = false);
    }
  }

  Future<void> _openRuleDialog([Map<String, dynamic>? existing]) async {
    final nameCtrl =
        TextEditingController(text: existing?['rule_name']?.toString() ?? '');
    final descCtrl =
        TextEditingController(text: existing?['description']?.toString() ?? '');
    final cond = (existing?['condition_json'] as Map?) ?? {};
    final act = (existing?['action_json'] as Map?) ?? {};
    final kwCtrl = TextEditingController(
      text: ((cond['keywords'] as List?) ?? []).join(', '),
    );
    final replyCtrl =
        TextEditingController(text: act['auto_reply']?.toString() ?? '');
    final tagCtrl = TextEditingController(text: act['tag']?.toString() ?? '');
    final qaLabelCtrl = TextEditingController(
        text: act['quick_action_label']?.toString() ?? '');
    final qaRouteCtrl = TextEditingController(
        text: act['quick_action_route']?.toString() ?? '');
    final orderCtrl = TextEditingController(
        text: '${existing?['execution_order'] ?? 10}');

    String triggerEvent =
        existing?['trigger_event']?.toString() ?? 'ON_VISITOR_MESSAGE';
    String priority = act['priority']?.toString() ?? 'Medium';
    bool isActive = existing?['is_active'] != false;
    bool triggerHandover = act['trigger_handover'] == true;
    bool ringAdvisors = act['ring_advisors'] == true;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            existing == null
                ? 'Create Live Chat Automation Rule'
                : 'Edit Automation Rule',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Rule Name *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: triggerEvent,
                          decoration: const InputDecoration(
                            labelText: 'Trigger Event',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'ON_VISITOR_MESSAGE',
                                child: Text('On Visitor Message')),
                            DropdownMenuItem(
                                value: 'ON_CONVERSATION_START',
                                child: Text('On New Conversation')),
                            DropdownMenuItem(
                                value: 'ON_HANDOVER_REQUEST',
                                child: Text('On Handover Request')),
                            DropdownMenuItem(
                                value: 'ON_OUTSIDE_HOURS',
                                child: Text('On Outside Hours')),
                          ],
                          onChanged: (v) {
                            if (v != null) setS(() => triggerEvent = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: priority,
                          decoration: const InputDecoration(
                            labelText: 'Set Priority',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'Low', child: Text('Low')),
                            DropdownMenuItem(
                                value: 'Medium', child: Text('Medium')),
                            DropdownMenuItem(
                                value: 'High', child: Text('High')),
                            DropdownMenuItem(
                                value: 'Urgent', child: Text('Urgent')),
                          ],
                          onChanged: (v) {
                            if (v != null) setS(() => priority = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 90,
                        child: TextField(
                          controller: orderCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Order',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: kwCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Match Keywords (comma-separated)',
                      hintText: 'e.g. admission, fees, agent, demo, hostel',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: replyCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Automated AI / System Reply (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: tagCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Assign Tag (e.g. HOT_LEAD)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: qaLabelCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Quick Action Button Label',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: qaRouteCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Action Route / __handover__',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Rule Active'),
                    value: isActive,
                    onChanged: (v) => setS(() => isActive = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Trigger Advisor Ring Alert'),
                    value: ringAdvisors,
                    onChanged: (v) => setS(() => ringAdvisors = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-Escalate to Live Agent Handover'),
                    value: triggerHandover,
                    onChanged: (v) => setS(() => triggerHandover = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty) return;
                      setS(() => saving = true);
                      final kws = kwCtrl.text
                          .split(',')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList();
                      final payload = <String, dynamic>{
                        'rule_name': nameCtrl.text.trim(),
                        'description': descCtrl.text.trim(),
                        'trigger_event': triggerEvent,
                        'execution_order':
                            int.tryParse(orderCtrl.text.trim()) ?? 10,
                        'is_active': isActive,
                        'condition_json': {
                          'keywords': kws,
                        },
                        'action_json': {
                          'priority': priority,
                          if (tagCtrl.text.trim().isNotEmpty)
                            'tag': tagCtrl.text.trim().toUpperCase(),
                          if (replyCtrl.text.trim().isNotEmpty)
                            'auto_reply': replyCtrl.text.trim(),
                          if (qaLabelCtrl.text.trim().isNotEmpty)
                            'quick_action_label': qaLabelCtrl.text.trim(),
                          if (qaRouteCtrl.text.trim().isNotEmpty)
                            'quick_action_route': qaRouteCtrl.text.trim(),
                          if (triggerHandover) 'trigger_handover': true,
                          if (ringAdvisors) 'ring_advisors': true,
                        },
                      };
                      try {
                        await LiveChatApiService.instance.saveAutomationRule(
                          payload,
                          id: existing?['id']?.toString(),
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _load();
                      } catch (e) {
                        setS(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Save failed: $e')));
                        }
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save Rule'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteRule(Map<String, dynamic> r) async {
    final id = r['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Automation Rule?'),
        content: Text('Delete "${r['rule_name']}"? This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await LiveChatApiService.instance.deleteAutomationRule(id);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = _rules.where((r) {
      final active = r['is_active'] != false;
      if (_statusFilter == 'ACTIVE' && !active) return false;
      if (_statusFilter == 'PAUSED' && active) return false;
      if (q.isNotEmpty) {
        final blob =
            '${r['rule_name']} ${r['description']} ${r['trigger_event']} ${r['condition_json']} ${r['action_json']}'
                .toLowerCase();
        if (!blob.contains(q)) return false;
      }
      return true;
    }).toList();

    final activeCount = _rules.where((r) => r['is_active'] != false).length;
    final totalExecs = _rules.fold<int>(
        0, (sum, r) => sum + ((r['execution_count'] as num?)?.toInt() ?? 0));
    final handoverRules = _rules.where((r) {
      final act = (r['action_json'] as Map?) ?? {};
      return act['trigger_handover'] == true || act['ring_advisors'] == true;
    }).length;

    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Live Chat & AI Automation Engine',
                      style: GoogleFonts.outfit(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text(
                      'Configure idempotent trigger rules, keyword routing, auto-replies, advisor ring alerts & escalation policies.',
                      style:
                          GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _showLogs = !_showLogs),
                    icon: Icon(
                        _showLogs ? Icons.rule_folder : Icons.history_rounded,
                        size: 16),
                    label: Text(_showLogs
                        ? 'View Rules (${_rules.length})'
                        : 'Execution Logs (${_logs.length})'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _seeding ? null : _seedRecommended,
                    icon: const Icon(Icons.auto_awesome, size: 16),
                    label: Text(
                        _seeding ? 'Seeding...' : 'Seed Recommended'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _openRuleDialog(),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Create Automation Rule'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _autoKpi('Total Rules', '${_rules.length}', Icons.rule_rounded,
                  const Color(0xFF4F46E5)),
              _autoKpi('Active Rules', '$activeCount',
                  Icons.play_circle_fill_rounded, const Color(0xFF10B981)),
              _autoKpi('Total Executions', '$totalExecs',
                  Icons.bolt_rounded, const Color(0xFFF59E0B)),
              _autoKpi('Escalation & Ring Rules', '$handoverRules',
                  Icons.notifications_active_rounded, const Color(0xFF8B5CF6)),
            ],
          ),
          const SizedBox(height: 14),
          if (!_showLogs) ...[
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 300,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Search rules, keywords, tags...',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ALL', label: Text('All')),
                    ButtonSegment(value: 'ACTIVE', label: Text('Active')),
                    ButtonSegment(value: 'PAUSED', label: Text('Paused')),
                  ],
                  selected: {_statusFilter},
                  onSelectionChanged: (s) =>
                      setState(() => _statusFilter = s.first),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_showLogs) ...[
            if (_logs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                    child: Text(
                        'No automation execution events recorded yet.',
                        style: TextStyle(color: Colors.grey))),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('Executed At')),
                    DataColumn(label: Text('Rule Name')),
                    DataColumn(label: Text('Trigger')),
                    DataColumn(label: Text('Conversation')),
                    DataColumn(label: Text('Result')),
                  ],
                  rows: _logs.map((l) {
                    return DataRow(cells: [
                      DataCell(Text('${l['executed_at'] ?? ''}'.split('.').first,
                          style: const TextStyle(fontSize: 12))),
                      DataCell(Text('${l['rule_name'] ?? ''}',
                          style: const TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w600))),
                      DataCell(LcStatusPill(
                          label: '${l['trigger_event'] ?? 'ON_MESSAGE'}',
                          color: const Color(0xFF4F46E5))),
                      DataCell(Text(
                          '${l['reference_number'] ?? l['conversation_id'] ?? '-'}',
                          style: const TextStyle(fontSize: 12))),
                      DataCell(Text('${l['action_result'] ?? '{}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5))),
                    ]);
                  }).toList(),
                ),
              ),
          ] else if (filtered.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: Colors.grey.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
              ),
              child: Column(
                children: [
                  const Icon(Icons.auto_awesome_outlined,
                      size: 36, color: Color(0xFF6366F1)),
                  const SizedBox(height: 8),
                  Text('No automation rules match your filter',
                      style: GoogleFonts.outfit(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  const Text(
                      'Click "Seed Recommended" or "Create Automation Rule" to enable automated tagging, quick action cards & live advisor rings.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                dataRowMinHeight: 58,
                dataRowMaxHeight: 82,
                columns: const [
                  DataColumn(label: Text('Order')),
                  DataColumn(label: Text('Rule & Description')),
                  DataColumn(label: Text('Trigger Event')),
                  DataColumn(label: Text('Keywords')),
                  DataColumn(label: Text('Automated Actions')),
                  DataColumn(label: Text('Runs')),
                  DataColumn(label: Text('Active')),
                  DataColumn(label: Text('Actions')),
                ],
                rows: filtered.map((r) {
                  final cond = (r['condition_json'] as Map?) ?? {};
                  final act = (r['action_json'] as Map?) ?? {};
                  final kws = (cond['keywords'] as List? ?? [])
                      .map((e) => e.toString())
                      .toList();
                  final actionsList = <String>[
                    if (act['tag'] != null) 'Tag: ${act['tag']}',
                    if (act['priority'] != null) 'Priority: ${act['priority']}',
                    if (act['quick_action_label'] != null)
                      'Btn: ${act['quick_action_label']}',
                    if (act['trigger_handover'] == true) 'Auto-Handover',
                    if (act['ring_advisors'] == true) 'Ring Advisors',
                    if (act['auto_reply'] != null) 'Auto-Reply',
                  ];
                  return DataRow(cells: [
                    DataCell(Text('#${r['execution_order'] ?? 10}',
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(SizedBox(
                      width: 240,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r['rule_name']?.toString() ?? '',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13),
                              overflow: TextOverflow.ellipsis),
                          if ((r['description']?.toString() ?? '').isNotEmpty)
                            Text(r['description'].toString(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    )),
                    DataCell(LcStatusPill(
                        label: '${r['trigger_event'] ?? 'ON_VISITOR_MESSAGE'}',
                        color: const Color(0xFF4F46E5))),
                    DataCell(SizedBox(
                      width: 180,
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: kws
                            .take(4)
                            .map((k) => Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEEF2FF),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(k,
                                      style: const TextStyle(
                                          fontSize: 10.5,
                                          color: Color(0xFF3730A3))),
                                ))
                            .toList(),
                      ),
                    )),
                    DataCell(SizedBox(
                      width: 210,
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: actionsList
                            .map((a) => Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFECFDF5),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(a,
                                      style: const TextStyle(
                                          fontSize: 10.5,
                                          color: Color(0xFF065F46),
                                          fontWeight: FontWeight.w600)),
                                ))
                            .toList(),
                      ),
                    )),
                    DataCell(Text('${r['execution_count'] ?? 0}',
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Switch(
                      value: r['is_active'] != false,
                      onChanged: (v) async {
                        await LiveChatApiService.instance.saveAutomationRule(
                            {...r, 'is_active': v},
                            id: r['id'].toString());
                        _load();
                      },
                    )),
                    DataCell(Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Edit Rule',
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          onPressed: () => _openRuleDialog(r),
                        ),
                        IconButton(
                          tooltip: 'Delete Rule',
                          icon: const Icon(Icons.delete_outline,
                              size: 17, color: Colors.redAccent),
                          onPressed: () => _deleteRule(r),
                        ),
                      ],
                    )),
                  ]);
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _autoKpi(String label, String val, IconData icon, Color color) {
    return Container(
      width: 200,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(val,
                  style: GoogleFonts.outfit(
                      fontSize: 18, fontWeight: FontWeight.w800)),
              Text(label,
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ],
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// 5. WIDGET & SETUP LIVE PREVIEW CONFIGURATOR
// =========================================================================
class LiveChatWidgetSetupSubtab extends StatefulWidget {
  final VoidCallback onPublished;
  const LiveChatWidgetSetupSubtab({super.key, required this.onPublished});

  @override
  State<LiveChatWidgetSetupSubtab> createState() =>
      _LiveChatWidgetSetupSubtabState();
}

class _LiveChatWidgetSetupSubtabState extends State<LiveChatWidgetSetupSubtab> {
  Map<String, dynamic> _draft = {};
  bool _loading = true;
  bool _saving = false;
  String _viewport = 'DESKTOP';
  final _titleCtrl = TextEditingController();
  final _welcomeCtrl = TextEditingController();
  final _btnCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _welcomeCtrl.dispose();
    _btnCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await LiveChatApiService.instance.fetchConfig();
    if (!mounted) return;
    final d = Map<String, dynamic>.from((res['draft_config'] as Map?) ?? {});
    final w = Map<String, dynamic>.from((d['widget'] as Map?) ?? {});
    setState(() {
      _draft = d;
      _titleCtrl.text = w['title']?.toString() ?? "Need Help? Let's Chat!";
      _welcomeCtrl.text = w['welcome_message']?.toString() ?? '';
      _btnCtrl.text = w['button_text']?.toString() ?? 'Chat with Us';
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    final w = Map<String, dynamic>.from((_draft['widget'] as Map?) ?? {});

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 860;
        final setupPanel = _panel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Public Chat Widget Setup',
                  style: GoogleFonts.outfit(
                      fontSize: 16.5, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enable Floating Widget on Public Pages'),
                value: w['enabled'] != false,
                onChanged: (v) =>
                    setState(() => _draft['widget'] = {...w, 'enabled': v}),
              ),
              TextField(
                controller: _titleCtrl,
                onChanged: (v) =>
                    setState(() => _draft['widget'] = {...w, 'title': v}),
                decoration: const InputDecoration(
                    labelText: 'Widget Header Title',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _btnCtrl,
                onChanged: (v) => setState(
                    () => _draft['widget'] = {...w, 'button_text': v}),
                decoration: const InputDecoration(
                    labelText: 'Launcher Tooltip / Button Text',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _welcomeCtrl,
                maxLines: 3,
                onChanged: (v) => setState(
                    () => _draft['widget'] = {...w, 'welcome_message': v}),
                decoration: const InputDecoration(
                    labelText: 'Welcome Message',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 10),
              AppSearchableDropdownFormField<String>.fromMenuItems(
                value: const ['BEFORE_HANDOVER', 'BEFORE_CHAT', 'OPTIONAL']
                        .contains(w['identity_collection']?.toString())
                    ? w['identity_collection']?.toString()
                    : 'BEFORE_HANDOVER',
                initialValue: const [
                  'BEFORE_HANDOVER',
                  'BEFORE_CHAT',
                  'OPTIONAL'
                ].contains(w['identity_collection']?.toString())
                    ? w['identity_collection']?.toString()
                    : 'BEFORE_HANDOVER',
                items: const [
                  DropdownMenuItem(
                      value: 'BEFORE_HANDOVER',
                      child: Text('Collect Identity Before Handover')),
                  DropdownMenuItem(
                      value: 'BEFORE_CHAT',
                      child: Text('Collect Identity Before Chat')),
                  DropdownMenuItem(
                      value: 'OPTIONAL', child: Text('Optional Identity')),
                ],
                onChanged: (v) => setState(() =>
                    _draft['widget'] = {...w, 'identity_collection': v}),
                decoration: const InputDecoration(
                    labelText: 'Visitor Identity Collection',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () async {
                              await LiveChatApiService.instance
                                  .revertConfig();
                              _load();
                            },
                      child: const Text('Revert'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _saving
                          ? null
                          : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              setState(() => _saving = true);
                              await LiveChatApiService.instance
                                  .saveConfigDraft(_draft);
                              await LiveChatApiService.instance
                                  .publishConfig();
                              widget.onPublished();
                              if (mounted) {
                                setState(() => _saving = false);
                                messenger.showSnackBar(const SnackBar(
                                    content: Text(
                                        'Widget settings published live!'),
                                    backgroundColor: Colors.green));
                              }
                            },
                      icon: const Icon(Icons.publish, size: 15),
                      label: const Text('Publish Live'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        final previewPanel = _panel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  Text('Live Widget Preview',
                      style: GoogleFonts.outfit(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                          value: 'DESKTOP',
                          label: Text('Desktop',
                              style: TextStyle(fontSize: 11))),
                      ButtonSegment(
                          value: 'TABLET',
                          label:
                              Text('Tablet', style: TextStyle(fontSize: 11))),
                      ButtonSegment(
                          value: 'MOBILE',
                          label:
                              Text('Mobile', style: TextStyle(fontSize: 11))),
                    ],
                    selected: {_viewport},
                    onSelectionChanged: (s) =>
                        setState(() => _viewport = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Center(
                child: PublicSupportChatWidget(
                  previewMode: true,
                  forceExpanded: true,
                  overrideConfig: _draft,
                ),
              ),
            ],
          ),
        );

        if (!wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [setupPanel, const SizedBox(height: 16), previewPanel],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 400, child: setupPanel),
            const SizedBox(width: 16),
            Expanded(child: previewPanel),
          ],
        );
      },
    );
  }
}

// =========================================================================
// 6. CANNED RESPONSES & KNOWLEDGE BASE SUBTABS
// =========================================================================
class LiveChatCannedResponsesSubtab extends StatefulWidget {
  final VoidCallback onChanged;
  const LiveChatCannedResponsesSubtab({super.key, required this.onChanged});

  @override
  State<LiveChatCannedResponsesSubtab> createState() =>
      _LiveChatCannedResponsesSubtabState();
}

class _LiveChatCannedResponsesSubtabState
    extends State<LiveChatCannedResponsesSubtab> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  final _searchCtrl = TextEditingController();
  String _filter = 'ALL'; // ALL, ACTIVE, INACTIVE
  String _viewMode = 'TABLE';
  int _page = 1;
  int _pageSize = 10;

  static const List<String> _variables = [
    '{{visitor_name}}',
    '{{agent_name}}',
    '{{institution_name}}',
    '{{conversation_reference}}',
    '{{support_email}}',
    '{{support_phone}}',
  ];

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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await LiveChatApiService.instance.fetchCannedResponses();
      if (!mounted) return;
      setState(() {
        _items = (res['data'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _items.where((c) {
      final active = c['is_active'] != false;
      if (_filter == 'ACTIVE' && !active) return false;
      if (_filter == 'INACTIVE' && active) return false;
      if (q.isEmpty) return true;
      final blob = [
        c['template_name'],
        c['template_code'],
        c['subject'],
        c['body'],
        c['language']
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
      return blob.contains(q);
    }).toList();
  }

  void _openPreviewDialog(Map<String, dynamic> c) {
    final body = (c['body']?.toString() ?? '')
        .replaceAll('{{visitor_name}}', 'Aarav Sharma')
        .replaceAll('{{agent_name}}', 'Support Specialist')
        .replaceAll('{{institution_name}}', 'Shami Innovation Academy')
        .replaceAll('{{conversation_reference}}', 'CHT-2026-00428')
        .replaceAll('{{support_email}}', 'support@instituteerp.com')
        .replaceAll('{{support_phone}}', '+91 98765 43210');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Expanded(
                child:
                    Text(c['template_name']?.toString() ?? 'Canned Response')),
            LcStatusPill(
                label: c['subject']?.toString() ?? '/shortcut',
                color: Theme.of(context).colorScheme.primary),
          ],
        ),
        content: SizedBox(
          width: math.min(480.0, MediaQuery.sizeOf(ctx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Raw Template:',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey)),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Text(c['body']?.toString() ?? '',
                    style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 12),
              const Text('Rendered Visitor Preview:',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey)),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.3)),
                ),
                child: Text(body,
                    style: const TextStyle(fontSize: 13, height: 1.4)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(
                  ClipboardData(text: c['body']?.toString() ?? ''));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Canned response copied to clipboard')));
            },
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: const Text('Copy Text'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  void _openDialog([Map<String, dynamic>? item]) {
    final codeCtrl =
        TextEditingController(text: item?['template_code']?.toString() ?? '');
    final nameCtrl =
        TextEditingController(text: item?['template_name']?.toString() ?? '');
    final shortcutCtrl = TextEditingController(
        text: item?['subject']?.toString() ?? '/shortcut');
    final bodyCtrl =
        TextEditingController(text: item?['body']?.toString() ?? '');
    String lang = item?['language']?.toString() ?? 'English';
    bool isActive = item?['is_active'] != false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => lcFormDialog(
          ctx,
          title:
              item == null ? 'Create Canned Response' : 'Edit Canned Response',
          maxWidth: 580,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Template Code *',
                        hintText: 'e.g. LC_ADMISSION_INFO',
                        border: OutlineInputBorder(),
                        isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: shortcutCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Slash Shortcut *',
                        hintText: '/admission',
                        border: OutlineInputBorder(),
                        isDense: true),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Display Name *',
                        border: OutlineInputBorder(),
                        isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    value: const ['English', 'Hindi', 'Spanish', 'French']
                            .contains(lang)
                        ? lang
                        : 'English',
                    initialValue: const [
                      'English',
                      'Hindi',
                      'Spanish',
                      'French'
                    ].contains(lang)
                        ? lang
                        : 'English',
                    decoration: const InputDecoration(
                        labelText: 'Language',
                        border: OutlineInputBorder(),
                        isDense: true),
                    items: SystemLookupService.instance.cachedLabels('SUPPORTED_LANGUAGE', platformMode: false, fallback: const ['English', 'Hindi', 'Spanish', 'French'])
                        .map((l) => DropdownMenuItem(value: l, child: Text(l)))
                        .toList(),
                    onChanged: (v) => setS(() => lang = v ?? 'English'),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              Text('Click to insert dynamic variable:',
                  style:
                      GoogleFonts.dmSans(fontSize: 11.5, color: Colors.grey)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _variables
                    .map((v) => ActionChip(
                          label: Text(v, style: const TextStyle(fontSize: 11)),
                          onPressed: () {
                            final cur = bodyCtrl.text;
                            final sel = bodyCtrl.selection;
                            final insertAt =
                                sel.isValid ? sel.start : cur.length;
                            final next = cur.replaceRange(insertAt,
                                sel.isValid ? sel.end : cur.length, v);
                            setS(() {
                              bodyCtrl.text = next;
                              bodyCtrl.selection = TextSelection.collapsed(
                                  offset: insertAt + v.length);
                            });
                          },
                        ))
                    .toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bodyCtrl,
                maxLines: 5,
                onChanged: (_) => setS(() {}),
                decoration: const InputDecoration(
                    labelText: 'Response Body *', border: OutlineInputBorder()),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enabled in Agent Reply Composer'),
                value: isActive,
                onChanged: (v) => setS(() => isActive = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: () async {
                if (codeCtrl.text.trim().isEmpty ||
                    bodyCtrl.text.trim().isEmpty) return;
                await LiveChatApiService.instance.saveCannedResponse({
                  'template_code': codeCtrl.text.trim(),
                  'template_name': nameCtrl.text.trim().isEmpty
                      ? codeCtrl.text.trim()
                      : nameCtrl.text.trim(),
                  'subject': shortcutCtrl.text.trim().isEmpty
                      ? '/reply'
                      : shortcutCtrl.text.trim(),
                  'body': bodyCtrl.text.trim(),
                  'language': lang,
                  'is_active': isActive,
                }, id: item?['id']?.toString());
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
                widget.onChanged();
              },
              icon: const Icon(Icons.save, size: 16),
              label: const Text('Save Response'),
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = _items.where((c) => c['is_active'] != false).length;
    final langCount = _items
        .map((c) => (c['language'] ?? 'English').toString())
        .toSet()
        .length;
    final filtered = _filtered;
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final safePage = _page.clamp(1, totalPages);
    final pageRows =
        filtered.skip((safePage - 1) * _pageSize).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LcKpiRow(cards: [
          LcKpiStatCard(
            label: 'Total Canned Snippets',
            value: '${_items.length}',
            icon: Icons.quickreply_outlined,
            accent: Theme.of(context).colorScheme.primary,
            active: _filter == 'ALL',
            onTap: () => setState(() {
              _filter = 'ALL';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Active in Composer',
            value: '$activeCount',
            icon: Icons.check_circle_outline,
            accent: const Color(0xFF10B981),
            active: _filter == 'ACTIVE',
            onTap: () => setState(() {
              _filter = 'ACTIVE';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Inactive / Archived',
            value: '${_items.length - activeCount}',
            icon: Icons.pause_circle_outline,
            accent: Colors.amber.shade700,
            active: _filter == 'INACTIVE',
            onTap: () => setState(() {
              _filter = 'INACTIVE';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Languages Covered',
            value: '$langCount',
            icon: Icons.translate_rounded,
            accent: const Color(0xFF06B6D4),
          ),
        ]),
        const SizedBox(height: 16),
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LcGridToolbar(
                title: 'Canned Responses & Quick Reply Library',
                subtitle:
                    'Reusable macros with `/` shortcuts and dynamic visitor variables for rapid agent replies.',
                searchController: _searchCtrl,
                searchHint: 'Search shortcut, title, code, or message...',
                onSearchChanged: (_) => setState(() => _page = 1),
                filterPills: const [
                  MapEntry('ALL', 'All Snippets'),
                  MapEntry('ACTIVE', 'Active'),
                  MapEntry('INACTIVE', 'Inactive'),
                ],
                selectedFilter: _filter,
                onFilterSelected: (f) => setState(() {
                  _filter = f;
                  _page = 1;
                }),
                viewMode: _viewMode,
                onViewModeChanged: (m) => setState(() => _viewMode = m),
                onRefresh: _load,
                actions: [
                  ElevatedButton.icon(
                    onPressed: () => _openDialog(),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('New Canned Response'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(28),
                        child: CircularProgressIndicator()))
              else if (_error != null)
                Row(children: [
                  const Icon(Icons.error_outline, color: Colors.redAccent),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text('Error loading canned responses: $_error')),
                  ElevatedButton(onPressed: _load, child: const Text('Retry')),
                ])
              else if (_viewMode == 'CARDS')
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: pageRows.map((c) {
                    final active = c['is_active'] != false;
                    return SizedBox(
                      width: 330,
                      child: lcSurfaceCard(
                        context,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                LcStatusPill(
                                    label: c['subject']?.toString() ?? '/reply',
                                    color:
                                        Theme.of(context).colorScheme.primary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                      c['template_name']?.toString() ?? '',
                                      style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14),
                                      overflow: TextOverflow.ellipsis),
                                ),
                                LcStatusPill(
                                    label: active ? 'Active' : 'Off',
                                    color: active ? Colors.green : Colors.grey),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(c['body']?.toString() ?? '',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                    height: 1.4)),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                IconButton(
                                    icon: const Icon(Icons.visibility_outlined,
                                        size: 16),
                                    onPressed: () => _openPreviewDialog(c)),
                                IconButton(
                                  icon:
                                      const Icon(Icons.copy_rounded, size: 16),
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(
                                        text: c['body']?.toString() ?? ''));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                            content:
                                                Text('Copied response text')));
                                  },
                                ),
                                IconButton(
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 16),
                                    onPressed: () => _openDialog(c)),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 16, color: Colors.redAccent),
                                  onPressed: () async {
                                    await LiveChatApiService.instance
                                        .deleteCannedResponse(
                                            c['id'].toString());
                                    _load();
                                    widget.onChanged();
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                )
              else
                LcEnterpriseTable(
                  totalCount: filtered.length,
                  page: safePage,
                  pageSize: _pageSize,
                  onPageChanged: (p) => setState(() => _page = p),
                  onPageSizeChanged: (ps) => setState(() {
                    _pageSize = ps;
                    _page = 1;
                  }),
                  emptyTitle: 'No canned responses found',
                  emptySubtitle:
                      'Create reusable `/` shortcuts to speed up human support replies.',
                  columns: const [
                    DataColumn(label: Text('Shortcut')),
                    DataColumn(label: Text('Template Name & Code')),
                    DataColumn(label: Text('Message Preview')),
                    DataColumn(label: Text('Language')),
                    DataColumn(label: Text('Active')),
                    DataColumn(label: Text('Actions')),
                  ],
                  rows: pageRows.map((c) {
                    final active = c['is_active'] != false;
                    return DataRow(cells: [
                      DataCell(LcStatusPill(
                          label: c['subject']?.toString() ?? '/reply',
                          color: Theme.of(context).colorScheme.primary)),
                      DataCell(Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c['template_name']?.toString() ?? '',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 12.5)),
                          Text(c['template_code']?.toString() ?? '',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Colors.grey)),
                        ],
                      )),
                      DataCell(SizedBox(
                        width: 340,
                        child: Text(c['body']?.toString() ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12)),
                      )),
                      DataCell(LcStatusPill(
                          label: c['language']?.toString() ?? 'English',
                          color: const Color(0xFF06B6D4))),
                      DataCell(Switch(
                        value: active,
                        onChanged: (v) async {
                          await LiveChatApiService.instance.saveCannedResponse({
                            'template_code':
                                c['template_code']?.toString() ?? 'CODE',
                            'template_name':
                                c['template_name']?.toString() ?? 'Template',
                            'subject': c['subject']?.toString() ?? '/reply',
                            'body': c['body']?.toString() ?? '',
                            'language': c['language']?.toString() ?? 'English',
                            'is_active': v,
                          }, id: c['id'].toString());
                          _load();
                          widget.onChanged();
                        },
                      )),
                      DataCell(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                              tooltip: 'Preview',
                              icon: const Icon(Icons.visibility_outlined,
                                  size: 17),
                              onPressed: () => _openPreviewDialog(c)),
                          IconButton(
                            tooltip: 'Copy Text',
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(
                                  text: c['body']?.toString() ?? ''));
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Copied canned response')));
                            },
                          ),
                          IconButton(
                              tooltip: 'Edit',
                              icon: const Icon(Icons.edit_outlined, size: 17),
                              onPressed: () => _openDialog(c)),
                          IconButton(
                            tooltip: 'Delete',
                            icon: const Icon(Icons.delete_outline,
                                size: 17, color: Colors.redAccent),
                            onPressed: () async {
                              await LiveChatApiService.instance
                                  .deleteCannedResponse(c['id'].toString());
                              _load();
                              widget.onChanged();
                            },
                          ),
                        ],
                      )),
                    ]);
                  }).toList(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class LiveChatKnowledgeBaseSubtab extends StatefulWidget {
  final String? portalScope;
  const LiveChatKnowledgeBaseSubtab({super.key, this.portalScope});

  @override
  State<LiveChatKnowledgeBaseSubtab> createState() =>
      _LiveChatKnowledgeBaseSubtabState();
}

class _LiveChatKnowledgeBaseSubtabState
    extends State<LiveChatKnowledgeBaseSubtab> {
  List<Map<String, dynamic>> _articles = [];
  bool _loading = true;
  bool _seedingPack = false;
  bool _bulkBusy = false;
  String? _error;
  String _portalScope = 'institute';
  Map<String, dynamic>? _selectedArticle;

  final _searchCtrl = TextEditingController();
  final _testQueryCtrl = TextEditingController();
  List<Map<String, dynamic>> _testMatches = [];
  bool _testingRetrieval = false;
  bool _hasTestedQuery = false;
  bool _simulateAiAnswer = true;
  String? _testAiPreview;
  String? _testModelUsed;

  String _visFilter = 'ALL'; // ALL, PUBLIC_AI, PRIVATE, PUBLISHED, DRAFT
  String _typeFilter = 'ALL';
  String _viewMode = 'TABLE';
  int _page = 1;
  int _pageSize = 10;
  final Set<String> _selectedIds = <String>{};

  static const List<String> _defaultKbTypes = [
    'PARTNER_PROGRAM',
    'PRICING',
    'SECURITY',
    'AUTOMATION',
    'ADMISSION',
    'LMS',
    'FACILITIES',
    'PARENT_PORTAL',
    'FAQ',
    'HELP_ARTICLE',
    'PRODUCT_GUIDE',
    'TROUBLESHOOTING',
    'PUBLIC_DOC',
  ];

  List<String> _kbTypes = List<String>.from(_defaultKbTypes);
  List<String> _kbStatuses = ['PUBLISHED', 'DRAFT'];

  @override
  void initState() {
    super.initState();
    _portalScope = widget.portalScope ?? 'institute';
    _load();
  }

  @override
  void didUpdateWidget(covariant LiveChatKnowledgeBaseSubtab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.portalScope != oldWidget.portalScope &&
        widget.portalScope != null &&
        widget.portalScope!.isNotEmpty) {
      setState(() => _portalScope = widget.portalScope!);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _testQueryCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        LiveChatApiService.instance.fetchKnowledgeBase(),
        LiveChatApiService.instance
            .fetchAdminLookups()
            .catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      final res = results[0];
      final lk = results[1];
      final dbTypes = (lk['kb_types'] as List? ?? [])
          .whereType<Map>()
          .map((e) => (e['code'] ?? e['value_code'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final dbStatuses = (lk['kb_statuses'] as List? ?? [])
          .whereType<Map>()
          .map((e) => (e['code'] ?? e['value_code'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final mergedTypes = <String>{..._defaultKbTypes, ...dbTypes}.toList();
      final list = (res['data'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final apiScope = res['portal_scope']?.toString().trim();
      setState(() {
        _articles = list;
        if (widget.portalScope != null && widget.portalScope!.isNotEmpty) {
          _portalScope = widget.portalScope!;
        } else if (apiScope != null && apiScope.isNotEmpty) {
          _portalScope = apiScope;
        }
        if (mergedTypes.isNotEmpty) _kbTypes = mergedTypes;
        if (dbStatuses.isNotEmpty) _kbStatuses = dbStatuses;
        _selectedIds
            .removeWhere((id) => !_articles.any((a) => a['id'].toString() == id));
        if (_selectedArticle != null) {
          final selId = _selectedArticle!['id']?.toString();
          _selectedArticle = _articles.firstWhere(
            (a) => a['id']?.toString() == selId,
            orElse: () =>
                _articles.isNotEmpty ? _articles.first : <String, dynamic>{},
          );
          if (_selectedArticle!.isEmpty) _selectedArticle = null;
        } else if (_articles.isNotEmpty) {
          _selectedArticle = _articles.first;
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  String _scopeTitle() {
    switch (_portalScope) {
      case 'partner':
        return 'EduSHAMIIT Partner Automation Knowledge Base';
      case 'master':
        return 'SHAMIIT Master Cloud & Partner Wealth Knowledge Base';
      default:
        return 'Institute Website, LMS & Admissions Knowledge Base';
    }
  }

  String _scopeSubtitle() {
    switch (_portalScope) {
      case 'partner':
        return 'Powers AI conversations on your partner portal — covering school automation, fees & payroll, staff/student leaderboards, hostel, library, live classes & cost savings.';
      case 'master':
        return 'Powers Shami AI Concierge — showcasing custom software engineering, AI automation, war-level regression & DDoS security, Store licenses, and 10x partner plans.';
      default:
        return 'Powers your institute public website AI — strictly grounded in your admissions flow, campus facilities, LMS self-improvement, live exams/quizzes, leaderboards & live student tracking.';
    }
  }

  List<String> _sampleQueries() {
    switch (_portalScope) {
      case 'partner':
        return const [
          'How does EduSHAMIIT automate fees, payroll, hostel and library?',
          'How do staff work management and leaderboards improve performance?',
          'Are live classes and online exams included?',
        ];
      case 'master':
        return const [
          'Explain B2B partner pricing and the 10x resale model',
          'How do you test software security and DDoS resilience?',
          'Tell me about custom software and AI automation',
        ];
      default:
        return const [
          'How do I apply for admission and upload documents?',
          'Does the school offer LMS quizzes and live student tracking?',
          'What campus facilities and leaderboards are available?',
        ];
    }
  }

  Color _typeAccent(String ctype, Color fallback) {
    switch (ctype.toUpperCase()) {
      case 'PARTNER_PROGRAM':
      case 'PRICING':
        return const Color(0xFF7C3AED);
      case 'SECURITY':
        return const Color(0xFFDC2626);
      case 'AUTOMATION':
        return const Color(0xFF0EA5E9);
      case 'ADMISSION':
      case 'PARENT_PORTAL':
        return const Color(0xFF059669);
      case 'LMS':
      case 'FACILITIES':
        return const Color(0xFFD97706);
      default:
        return fallback;
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _articles.where((a) {
      final isPub = a['is_public'] == true;
      final status = (a['status']?.toString() ?? 'PUBLISHED').toUpperCase();
      final ctype = (a['content_type']?.toString() ?? 'FAQ').toUpperCase();

      if (_visFilter == 'PUBLIC_AI' && !(isPub && status == 'PUBLISHED')) {
        return false;
      }
      if (_visFilter == 'PRIVATE' && isPub) return false;
      if (_visFilter == 'PUBLISHED' && status != 'PUBLISHED') return false;
      if (_visFilter == 'DRAFT' && status != 'DRAFT') return false;
      if (_typeFilter != 'ALL' && ctype != _typeFilter) return false;

      if (q.isEmpty) return true;
      final blob = [
        a['title'],
        a['summary'],
        a['content'],
        a['content_type'],
        a['category'],
        a['tags']
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
      return blob.contains(q);
    }).toList();
  }

  Future<void> _seedRecommendedPack() async {
    if (_seedingPack) return;
    setState(() => _seedingPack = true);
    try {
      final res =
          await LiveChatApiService.instance.seedRecommendedKnowledgeBase();
      if (!mounted) return;
      final added = (res['added_count'] as num?)?.toInt() ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(added > 0
            ? 'Loaded $added recommended Knowledge Base articles for $_portalScope!'
            : 'All recommended Knowledge Base articles are already active.'),
        backgroundColor: const Color(0xFF10B981),
      ));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Could not load pack: $e'),
            backgroundColor: Colors.redAccent));
      }
    } finally {
      if (mounted) setState(() => _seedingPack = false);
    }
  }

  Future<void> _exportKbJson() async {
    try {
      final encoded = utf8.encode(const JsonEncoder.withIndent('  ').convert({
        'portal_scope': _portalScope,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'count': _articles.length,
        'articles': _articles,
      }));
      await getDownloadHelper().downloadBytes(
        Uint8List.fromList(encoded),
        'knowledge_base_${_portalScope}.json',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Export failed: $e'),
            backgroundColor: Colors.redAccent));
      }
    }
  }

  Future<void> _runRetrievalTest([String? overrideQuery]) async {
    final q = (overrideQuery ?? _testQueryCtrl.text).trim();
    if (overrideQuery != null) _testQueryCtrl.text = q;
    if (q.isEmpty || _testingRetrieval) return;
    setState(() {
      _testingRetrieval = true;
      _testAiPreview = null;
      _testModelUsed = null;
    });
    try {
      final res = await LiveChatApiService.instance
          .testKnowledgeRetrieval(q, simulateAi: _simulateAiAnswer);
      if (!mounted) return;
      setState(() {
        _testMatches = (res['matches'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _testAiPreview = res['ai_preview']?.toString();
        _testModelUsed = res['model_used']?.toString();
        _hasTestedQuery = true;
        _testingRetrieval = false;
      });
    } catch (_) {
      if (mounted) setState(() => _testingRetrieval = false);
    }
  }

  Future<void> _togglePublicFlag(Map<String, dynamic> a, bool isPublic) async {
    await LiveChatApiService.instance.saveKnowledgeArticle({
      'title': a['title']?.toString() ?? 'Article',
      'content_type': a['content_type']?.toString() ?? 'FAQ',
      'category': a['category']?.toString() ?? 'General',
      'status': a['status']?.toString() ?? 'PUBLISHED',
      'is_public': isPublic,
      'portal_scope': _portalScope,
      'summary': a['summary']?.toString() ?? '',
      'content': a['content']?.toString() ?? '',
      'tags': a['tags'] is List ? a['tags'] : const [],
    }, id: a['id'].toString());
    await _load();
  }

  Future<void> _runBulkAction(String action) async {
    if (_selectedIds.isEmpty || _bulkBusy) return;
    if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Delete Selected Articles?'),
          content: Text(
              'Permanently delete ${_selectedIds.length} selected Knowledge Base article(s)?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _bulkBusy = true);
    try {
      await LiveChatApiService.instance
          .bulkKnowledgeBaseAction(_selectedIds.toList(), action);
      _selectedIds.clear();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Bulk action failed: $e'),
            backgroundColor: Colors.redAccent));
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  void _openPreviewDialog(Map<String, dynamic> a) {
    final isPublic = a['is_public'] == true;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Row(
          children: [
            Expanded(
                child: Text(a['title']?.toString() ?? 'Knowledge Article')),
            LcStatusPill(
              label: isPublic ? 'Public AI ON' : 'Private Only',
              color: isPublic ? const Color(0xFF10B981) : Colors.amber.shade700,
            ),
          ],
        ),
        content: SizedBox(
          width: math.min(620.0, MediaQuery.sizeOf(ctx).width - 80),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    LcStatusPill(
                        label: a['content_type']?.toString() ?? 'FAQ',
                        color: Theme.of(context).colorScheme.primary),
                    LcStatusPill(
                        label: a['status']?.toString() ?? 'PUBLISHED',
                        color: const Color(0xFF06B6D4)),
                    LcStatusPill(
                        label: 'v${a['version'] ?? 1}', color: Colors.grey),
                    if ((a['category']?.toString() ?? '').isNotEmpty)
                      LcStatusPill(
                          label: a['category'].toString(),
                          color: Colors.indigo),
                  ],
                ),
                if ((a['summary']?.toString() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Summary',
                      style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(a['summary'].toString(),
                      style:
                          const TextStyle(fontSize: 12.5, color: Colors.grey)),
                ],
                const SizedBox(height: 12),
                Text('Full Article Content',
                    style: GoogleFonts.outfit(
                        fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: SelectableText(a['content']?.toString() ?? '',
                      style: const TextStyle(fontSize: 13, height: 1.5)),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () {
                Clipboard.setData(
                    ClipboardData(text: a['content']?.toString() ?? ''));
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied article content')));
              },
              child: const Text('Copy Text')),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _openArticleDialog(a);
            },
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: const Text('Edit Article'),
          ),
        ],
      ),
    );
  }

  void _openArticleDialog([Map<String, dynamic>? item, bool clone = false]) {
    final titleCtrl = TextEditingController(
      text: item == null
          ? ''
          : (clone
              ? '${item['title']?.toString() ?? ''} (Copy)'
              : item['title']?.toString() ?? ''),
    );
    final categoryCtrl =
        TextEditingController(text: item?['category']?.toString() ?? 'General');
    final summaryCtrl =
        TextEditingController(text: item?['summary']?.toString() ?? '');
    final contentCtrl =
        TextEditingController(text: item?['content']?.toString() ?? '');
    final tagsCtrl = TextEditingController(
      text: (item?['tags'] is List) ? (item!['tags'] as List).join(', ') : '',
    );
    String ctype = _kbTypes.contains(item?['content_type']?.toString())
        ? item!['content_type'].toString()
        : (_kbTypes.isNotEmpty ? _kbTypes.first : 'FAQ');
    String status = _kbStatuses.contains(item?['status']?.toString())
        ? item!['status'].toString()
        : (_kbStatuses.isNotEmpty ? _kbStatuses.first : 'PUBLISHED');
    bool isPublic = item?['is_public'] != false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => lcFormDialog(
          ctx,
          title: item == null
              ? 'Add Knowledge Base Article'
              : (clone ? 'Clone Knowledge Article' : 'Edit Knowledge Article'),
          maxWidth: 640,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Article Title *',
                      border: OutlineInputBorder(),
                      isDense: true)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 195,
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      value: ctype,
                      initialValue: ctype,
                      items: _kbTypes
                          .map((t) => DropdownMenuItem(
                              value: t,
                              child: Text(t,
                                  style: const TextStyle(fontSize: 12.5))))
                          .toList(),
                      onChanged: (v) => setS(() => ctype = v ?? 'FAQ'),
                      decoration: const InputDecoration(
                          labelText: 'Content Type',
                          border: OutlineInputBorder(),
                          isDense: true),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      value: status,
                      initialValue: status,
                      items: _kbStatuses
                          .map((s) => DropdownMenuItem(
                              value: s,
                              child: Text(s,
                                  style: const TextStyle(fontSize: 12.5))))
                          .toList(),
                      onChanged: (v) => setS(() => status = v ?? 'PUBLISHED'),
                      decoration: const InputDecoration(
                          labelText: 'Publish Status',
                          border: OutlineInputBorder(),
                          isDense: true),
                    ),
                  ),
                  SizedBox(
                    width: 210,
                    child: TextField(
                        controller: categoryCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Category',
                            border: OutlineInputBorder(),
                            isDense: true)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                  controller: summaryCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Short Summary (shown in search cards)',
                      border: OutlineInputBorder(),
                      isDense: true)),
              const SizedBox(height: 10),
              TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Search Tags (comma separated)',
                      hintText:
                          'partner automation, fees, admissions, lms, leaderboards',
                      border: OutlineInputBorder(),
                      isDense: true)),
              const SizedBox(height: 10),
              TextField(
                  controller: contentCtrl,
                  maxLines: 7,
                  decoration: const InputDecoration(
                      labelText: 'Article Content *',
                      border: OutlineInputBorder())),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Expose to Public Support AI (is_public)'),
                subtitle: const Text(
                    'Turn OFF for internal staff-only SOPs & sensitive guidelines.'),
                value: isPublic,
                onChanged: (v) => setS(() => isPublic = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty ||
                    contentCtrl.text.trim().isEmpty) return;
                final tags = tagsCtrl.text
                    .split(',')
                    .map((t) => t.trim())
                    .where((t) => t.isNotEmpty)
                    .toList();
                await LiveChatApiService.instance.saveKnowledgeArticle({
                  'title': titleCtrl.text.trim(),
                  'content_type': ctype,
                  'category': categoryCtrl.text.trim().isEmpty
                      ? 'General'
                      : categoryCtrl.text.trim(),
                  'status': status,
                  'is_public': isPublic,
                  'portal_scope': _portalScope,
                  'summary': summaryCtrl.text.trim(),
                  'content': contentCtrl.text.trim(),
                  'tags': tags,
                }, id: clone ? null : item?['id']?.toString());
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              },
              icon: const Icon(Icons.save, size: 16),
              label: Text(clone ? 'Create Clone' : 'Save Article'),
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInspectorPanel(BuildContext context, Map<String, dynamic> a) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final id = a['id']?.toString() ?? '';
    final isPublic = a['is_public'] == true;
    final status = a['status']?.toString() ?? 'PUBLISHED';
    final ctype = a['content_type']?.toString() ?? 'FAQ';
    final contentText = a['content']?.toString() ?? '';
    final wordCount = contentText
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;
    final estTokens = (wordCount * 1.35).round();
    final tags = (a['tags'] as List? ?? []).map((e) => e.toString()).toList();

    return lcSurfaceCard(
      context,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_stories_rounded, size: 18, color: primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Article Inspector',
                    style: GoogleFonts.outfit(
                        fontSize: 14.5, fontWeight: FontWeight.bold)),
              ),
              IconButton(
                tooltip: 'Close Inspector',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => setState(() => _selectedArticle = null),
              ),
            ],
          ),
          const Divider(height: 16),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              LcStatusPill(label: ctype, color: _typeAccent(ctype, primary)),
              LcStatusPill(
                  label: status,
                  color: status == 'PUBLISHED'
                      ? const Color(0xFF06B6D4)
                      : Colors.grey,
                  showDot: status == 'PUBLISHED'),
              LcStatusPill(
                  label: isPublic ? 'Public AI ON' : 'Private Only',
                  color: isPublic
                      ? const Color(0xFF10B981)
                      : Colors.amber.shade700),
              LcStatusPill(
                  label: '$wordCount words (~$estTokens tok)',
                  color: Colors.blueGrey),
            ],
          ),
          const SizedBox(height: 12),
          Text(a['title']?.toString() ?? '',
              style: GoogleFonts.outfit(
                  fontSize: 16, fontWeight: FontWeight.bold)),
          if ((a['summary']?.toString() ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(a['summary'].toString(),
                style: GoogleFonts.dmSans(
                    fontSize: 12.5, color: Colors.grey, height: 1.4)),
          ],
          const SizedBox(height: 12),
          Container(
            constraints: const BoxConstraints(maxHeight: 280),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                contentText,
                style: GoogleFonts.dmSans(fontSize: 12.5, height: 1.5),
              ),
            ),
          ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: tags
                  .map((t) => Chip(
                        label: Text('#$t', style: const TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: () => _openArticleDialog(a),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: const Text('Edit'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: primary, foregroundColor: Colors.white),
              ),
              OutlinedButton.icon(
                onPressed: () => _openArticleDialog(a, true),
                icon: const Icon(Icons.copy_all_outlined, size: 15),
                label: const Text('Clone'),
              ),
              OutlinedButton.icon(
                onPressed: () => _togglePublicFlag(a, !isPublic),
                icon: Icon(isPublic ? Icons.lock_outline : Icons.public,
                    size: 15),
                label: Text(isPublic ? 'Make Private' : 'Enable AI'),
              ),
              IconButton(
                tooltip: 'Copy Content',
                icon: const Icon(Icons.content_copy_rounded, size: 17),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: contentText));
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied article content')));
                },
              ),
              IconButton(
                tooltip: 'Delete Article',
                icon: const Icon(Icons.delete_outline,
                    size: 17, color: Colors.redAccent),
                onPressed: () async {
                  await LiveChatApiService.instance.deleteKnowledgeArticle(id);
                  _load();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final publicAiLiveCount = _articles
        .where((a) =>
            a['is_public'] == true &&
            (a['status']?.toString() ?? '') == 'PUBLISHED')
        .length;
    final privateCount = _articles.where((a) => a['is_public'] != true).length;
    final draftCount = _articles
        .where((a) => (a['status']?.toString() ?? '') == 'DRAFT')
        .length;

    final filtered = _filtered;
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final safePage = _page.clamp(1, totalPages);
    final pageRows =
        filtered.skip((safePage - 1) * _pageSize).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Application-Aware Knowledge Studio Banner
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDark
                  ? [
                      primary.withValues(alpha: 0.22),
                      const Color(0xFF15192B),
                    ]
                  : [
                      primary.withValues(alpha: 0.08),
                      Colors.white,
                    ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: primary.withValues(alpha: 0.28)),
          ),
          child: Wrap(
            spacing: 14,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: primary,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(Icons.auto_stories_rounded,
                          color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(_scopeTitle(),
                                    style: GoogleFonts.outfit(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold)),
                              ),
                              const SizedBox(width: 8),
                              LcStatusPill(
                                  label: _portalScope.toUpperCase(),
                                  color: primary),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(_scopeSubtitle(),
                              style: GoogleFonts.dmSans(
                                  fontSize: 12,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF475569),
                                  height: 1.4)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _seedingPack ? null : _seedRecommendedPack,
                    icon: _seedingPack
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_fix_high_rounded, size: 16),
                    label: Text(_seedingPack
                        ? 'Loading Pack...'
                        : 'Load Starter Pack'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _articles.isEmpty ? null : _exportKbJson,
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Export JSON'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _openArticleDialog(),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('New Article'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: primary,
                        foregroundColor: Colors.white),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. Interactive KPI Filters
        LcKpiRow(cards: [
          LcKpiStatCard(
            label: 'Total KB Articles',
            value: '${_articles.length}',
            icon: Icons.menu_book_outlined,
            accent: primary,
            active: _visFilter == 'ALL',
            onTap: () => setState(() {
              _visFilter = 'ALL';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Live in Public AI',
            value: '$publicAiLiveCount',
            subtitle: 'Published & Public AI ON',
            icon: Icons.public_rounded,
            accent: const Color(0xFF10B981),
            active: _visFilter == 'PUBLIC_AI',
            onTap: () => setState(() {
              _visFilter = 'PUBLIC_AI';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Private Internal Only',
            value: '$privateCount',
            subtitle: 'Hidden from website visitors',
            icon: Icons.lock_outline_rounded,
            accent: Colors.amber.shade700,
            active: _visFilter == 'PRIVATE',
            onTap: () => setState(() {
              _visFilter = 'PRIVATE';
              _page = 1;
            }),
          ),
          LcKpiStatCard(
            label: 'Draft Articles',
            value: '$draftCount',
            icon: Icons.edit_note_rounded,
            accent: const Color(0xFF06B6D4),
            active: _visFilter == 'DRAFT',
            onTap: () => setState(() {
              _visFilter = 'DRAFT';
              _page = 1;
            }),
          ),
        ]),
        const SizedBox(height: 16),

        // 3. Upgraded Retrieval Test & Live AI Grounded Answer Simulator
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.troubleshoot_rounded,
                          size: 20, color: Color(0xFF818CF8)),
                      const SizedBox(width: 8),
                      Text('Public AI Retrieval Simulator & Live Answer Preview',
                          style: GoogleFonts.outfit(
                              fontSize: 15.5, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch.adaptive(
                        value: _simulateAiAnswer,
                        onChanged: (v) =>
                            setState(() => _simulateAiAnswer = v),
                      ),
                      const Text('Simulate Full AI Answer',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Verify exactly which KB chunks the public AI retrieves and preview the response (Private Only & Draft articles are strictly excluded).',
                style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _sampleQueries()
                    .map((sq) => ActionChip(
                          avatar: Icon(Icons.bolt_rounded,
                              size: 14, color: primary),
                          label: Text(sq, style: const TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _runRetrievalTest(sq),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _testQueryCtrl,
                      onSubmitted: (_) => _runRetrievalTest(),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText:
                            'Enter any visitor question to test KB grounding & AI answer...',
                        prefixIcon: Icon(Icons.search_rounded, size: 18),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _testingRetrieval ? null : () => _runRetrievalTest(),
                    icon: _testingRetrieval
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.play_arrow_rounded, size: 17),
                    label: const Text('Run Test'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: primary,
                        foregroundColor: Colors.white),
                  ),
                ],
              ),
              if (_hasTestedQuery) ...[
                const SizedBox(height: 12),
                if (_testMatches.isEmpty)
                  const Text(
                      'No published public KB articles matched that query directly (AI will rely on verified Portal Catalog facts).',
                      style: TextStyle(fontSize: 12, color: Colors.orange))
                else
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: _testMatches.map((m) {
                      final rawScore = ((m['score'] as num?) ?? 0).toDouble();
                      final norm = (rawScore / 15.0).clamp(0.12, 1.0);
                      return Container(
                        width: 260,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: const Color(0xFF10B981)
                                  .withValues(alpha: 0.35)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.verified_outlined,
                                    size: 14, color: Color(0xFF10B981)),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(m['title']?.toString() ?? '',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12)),
                                ),
                                Text(rawScore.toStringAsFixed(1),
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF10B981))),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: norm,
                                minHeight: 4,
                                backgroundColor: Colors.grey.withValues(alpha: 0.2),
                                valueColor: const AlwaysStoppedAnimation(
                                    Color(0xFF10B981)),
                              ),
                            ),
                            if ((m['summary']?.toString() ?? '').isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text(m['summary'].toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.grey)),
                            ],
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                if (_testAiPreview != null && _testAiPreview!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(11),
                      border:
                          Border.all(color: primary.withValues(alpha: 0.25)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.smart_toy_rounded,
                                size: 15, color: primary),
                            const SizedBox(width: 6),
                            Text('Grounded Public AI Response Preview',
                                style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: primary)),
                            if ((_testModelUsed ?? '').isNotEmpty) ...[
                              const Spacer(),
                              LcStatusPill(
                                  label: _testModelUsed!, color: Colors.teal),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        SelectableText(_testAiPreview!,
                            style: GoogleFonts.dmSans(
                                fontSize: 12.5, height: 1.45)),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 4. Main Directory + Split Live Inspector on Wide Screens
        LayoutBuilder(
          builder: (context, constraints) {
            final showSplitInspector =
                constraints.maxWidth >= 1120 && _selectedArticle != null;

            final directoryCard = lcSurfaceCard(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LcGridToolbar(
                    title: 'Knowledge Base Directory (${filtered.length})',
                    subtitle:
                        'Click any article row/card to inspect tokens & tags, toggle Public AI access, or clone/edit.',
                    searchController: _searchCtrl,
                    searchHint: 'Search title, tags, summary, or content...',
                    onSearchChanged: (_) => setState(() => _page = 1),
                    filterPills: const [
                      MapEntry('ALL', 'All'),
                      MapEntry('PUBLIC_AI', 'Public AI ON'),
                      MapEntry('PRIVATE', 'Private Only'),
                      MapEntry('PUBLISHED', 'Published'),
                      MapEntry('DRAFT', 'Drafts'),
                    ],
                    selectedFilter: _visFilter,
                    onFilterSelected: (f) => setState(() {
                      _visFilter = f;
                      _page = 1;
                    }),
                    extraFilters: [
                      SizedBox(
                        width: 205,
                        child:
                            AppSearchableDropdownFormField<String>.fromMenuItems(
                          value: _kbTypes.contains(_typeFilter)
                              ? _typeFilter
                              : 'ALL',
                          labelText: 'Content Type',
                          isDense: true,
                          items: [
                            const DropdownMenuItem(
                                value: 'ALL',
                                child: Text('All Types',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12))),
                            ..._kbTypes.map((t) => DropdownMenuItem(
                                value: t,
                                child: Text(t,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12)))),
                          ],
                          onChanged: (v) => setState(() {
                            _typeFilter = v ?? 'ALL';
                            _page = 1;
                          }),
                        ),
                      ),
                    ],
                    viewMode: _viewMode,
                    onViewModeChanged: (m) => setState(() => _viewMode = m),
                    onRefresh: _load,
                    actions: [
                      ElevatedButton.icon(
                        onPressed: () => _openArticleDialog(),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add Article'),
                        style: ElevatedButton.styleFrom(
                            backgroundColor: primary,
                            foregroundColor: Colors.white),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const Center(
                        child: Padding(
                            padding: EdgeInsets.all(28),
                            child: CircularProgressIndicator()))
                  else if (_error != null)
                    Row(children: [
                      const Icon(Icons.error_outline, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('Error loading knowledge base: $_error')),
                      ElevatedButton(
                          onPressed: _load, child: const Text('Retry')),
                    ])
                  else if (_articles.isEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          vertical: 34, horizontal: 20),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: isDark
                                ? Colors.white12
                                : const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.auto_stories_outlined,
                              size: 40, color: primary),
                          const SizedBox(height: 10),
                          Text('No Knowledge Base Articles Yet',
                              style: GoogleFonts.outfit(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 6),
                          Text(
                            'Load the curated starter pack tailored for $_portalScope or create your own public FAQ & product guide.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 12.5, color: Colors.grey),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            children: [
                              ElevatedButton.icon(
                                onPressed:
                                    _seedingPack ? null : _seedRecommendedPack,
                                icon: const Icon(Icons.auto_fix_high_rounded,
                                    size: 16),
                                label: const Text('Load Starter Pack'),
                                style: ElevatedButton.styleFrom(
                                    backgroundColor: primary,
                                    foregroundColor: Colors.white),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _openArticleDialog(),
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Create Manually'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                  else if (_viewMode == 'CARDS')
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: pageRows.map((a) {
                        final id = a['id'].toString();
                        final isPublic = a['is_public'] == true;
                        final status = a['status']?.toString() ?? 'PUBLISHED';
                        final ctype = a['content_type']?.toString() ?? 'FAQ';
                        final isSel = _selectedArticle?['id']?.toString() == id;
                        return SizedBox(
                          width: showSplitInspector ? 310 : 340,
                          child: InkWell(
                            onTap: () => setState(() => _selectedArticle = a),
                            borderRadius: BorderRadius.circular(14),
                            child: lcSurfaceCard(
                              context,
                              borderColor: isSel ? primary : null,
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      LcStatusPill(
                                          label: ctype,
                                          color: _typeAccent(ctype, primary)),
                                      const SizedBox(width: 6),
                                      LcStatusPill(
                                          label: status,
                                          color: status == 'PUBLISHED'
                                              ? const Color(0xFF06B6D4)
                                              : Colors.grey),
                                      const Spacer(),
                                      LcStatusPill(
                                          label: isPublic
                                              ? 'Public AI ON'
                                              : 'Private',
                                          color: isPublic
                                              ? const Color(0xFF10B981)
                                              : Colors.amber.shade700),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text(a['title']?.toString() ?? '',
                                      style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14.5),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  const SizedBox(height: 4),
                                  Text(
                                      a['summary']?.toString() ??
                                          a['content']?.toString() ??
                                          '',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                          height: 1.4)),
                                  const SizedBox(height: 10),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      IconButton(
                                          tooltip: 'Full Reader',
                                          icon: const Icon(
                                              Icons.visibility_outlined,
                                              size: 17),
                                          onPressed: () =>
                                              _openPreviewDialog(a)),
                                      IconButton(
                                          tooltip: 'Clone',
                                          icon: const Icon(
                                              Icons.copy_all_outlined,
                                              size: 17),
                                          onPressed: () =>
                                              _openArticleDialog(a, true)),
                                      IconButton(
                                          tooltip: 'Edit',
                                          icon: const Icon(Icons.edit_outlined,
                                              size: 17),
                                          onPressed: () =>
                                              _openArticleDialog(a)),
                                      IconButton(
                                        tooltip: 'Delete',
                                        icon: const Icon(Icons.delete_outline,
                                            size: 17, color: Colors.redAccent),
                                        onPressed: () async {
                                          await LiveChatApiService.instance
                                              .deleteKnowledgeArticle(id);
                                          _load();
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    )
                  else
                    LcEnterpriseTable(
                      totalCount: filtered.length,
                      page: safePage,
                      pageSize: _pageSize,
                      onPageChanged: (p) => setState(() => _page = p),
                      onPageSizeChanged: (ps) => setState(() {
                        _pageSize = ps;
                        _page = 1;
                      }),
                      bulkActionBar: _selectedIds.isEmpty
                          ? null
                          : Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                  color: primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10)),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                      '${_selectedIds.length} article(s) selected',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5)),
                                  TextButton.icon(
                                    onPressed: _bulkBusy
                                        ? null
                                        : () => _runBulkAction('publish'),
                                    icon: const Icon(
                                        Icons.check_circle_outline,
                                        size: 15,
                                        color: Color(0xFF06B6D4)),
                                    label: const Text('Publish'),
                                  ),
                                  TextButton.icon(
                                    onPressed: _bulkBusy
                                        ? null
                                        : () => _runBulkAction('draft'),
                                    icon: const Icon(Icons.edit_note_rounded,
                                        size: 15, color: Colors.blueGrey),
                                    label: const Text('Draft'),
                                  ),
                                  TextButton.icon(
                                    onPressed: _bulkBusy
                                        ? null
                                        : () => _runBulkAction('make_public'),
                                    icon: const Icon(Icons.public,
                                        size: 15, color: Colors.green),
                                    label: const Text('Public AI'),
                                  ),
                                  TextButton.icon(
                                    onPressed: _bulkBusy
                                        ? null
                                        : () => _runBulkAction('make_private'),
                                    icon: const Icon(Icons.lock_outline,
                                        size: 15, color: Colors.orange),
                                    label: const Text('Private'),
                                  ),
                                  TextButton.icon(
                                    onPressed: _bulkBusy
                                        ? null
                                        : () => _runBulkAction('delete'),
                                    icon: const Icon(Icons.delete_outline,
                                        size: 15, color: Colors.redAccent),
                                    label: const Text('Delete',
                                        style:
                                            TextStyle(color: Colors.redAccent)),
                                  ),
                                ],
                              ),
                            ),
                      columns: const [
                        DataColumn(label: Text('Article & Summary')),
                        DataColumn(label: Text('Type')),
                        DataColumn(label: Text('Status')),
                        DataColumn(label: Text('Public AI Access')),
                        DataColumn(label: Text('Ver')),
                        DataColumn(label: Text('Actions')),
                      ],
                      rows: pageRows.map((a) {
                        final id = a['id'].toString();
                        final isPublic = a['is_public'] == true;
                        final status = a['status']?.toString() ?? 'PUBLISHED';
                        final ctype = a['content_type']?.toString() ?? 'FAQ';
                        return DataRow(
                          selected: _selectedIds.contains(id),
                          onSelectChanged: (sel) => setState(() {
                            _selectedArticle = a;
                            if (sel == true) {
                              _selectedIds.add(id);
                            } else {
                              _selectedIds.remove(id);
                            }
                          }),
                          cells: [
                            DataCell(
                              SizedBox(
                                width: showSplitInspector ? 260 : 340,
                                child: InkWell(
                                  onTap: () =>
                                      setState(() => _selectedArticle = a),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(a['title']?.toString() ?? '',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12.5),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      Text(
                                          a['summary']?.toString() ??
                                              a['content']?.toString() ??
                                              '',
                                          style: const TextStyle(
                                              fontSize: 11, color: Colors.grey),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            DataCell(LcStatusPill(
                                label: ctype,
                                color: _typeAccent(ctype, primary))),
                            DataCell(LcStatusPill(
                              label: status,
                              color: status == 'PUBLISHED'
                                  ? const Color(0xFF06B6D4)
                                  : Colors.grey,
                              showDot: status == 'PUBLISHED',
                            )),
                            DataCell(Switch(
                              value: isPublic,
                              onChanged: (v) => _togglePublicFlag(a, v),
                            )),
                            DataCell(Text('v${a['version'] ?? 1}',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.grey))),
                            DataCell(Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                    tooltip: 'Read Preview',
                                    icon: const Icon(Icons.visibility_outlined,
                                        size: 17),
                                    onPressed: () => _openPreviewDialog(a)),
                                IconButton(
                                    tooltip: 'Clone',
                                    icon: const Icon(Icons.copy_all_outlined,
                                        size: 17),
                                    onPressed: () =>
                                        _openArticleDialog(a, true)),
                                IconButton(
                                    tooltip: 'Edit',
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 17),
                                    onPressed: () => _openArticleDialog(a)),
                                IconButton(
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline,
                                      size: 17, color: Colors.redAccent),
                                  onPressed: () async {
                                    await LiveChatApiService.instance
                                        .deleteKnowledgeArticle(id);
                                    _load();
                                  },
                                ),
                              ],
                            )),
                          ],
                        );
                      }).toList(),
                    ),
                ],
              ),
            );

            if (!showSplitInspector) return directoryCard;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 7, child: directoryCard),
                const SizedBox(width: 14),
                Expanded(
                  flex: 4,
                  child: _buildInspectorPanel(context, _selectedArticle!),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

// =========================================================================
// 7. REPORTS, SETTINGS & AUDIT LOG SUBTABS
// =========================================================================
class LiveChatSettingsSubtab extends StatefulWidget {
  final VoidCallback onChanged;
  const LiveChatSettingsSubtab({super.key, required this.onChanged});

  @override
  State<LiveChatSettingsSubtab> createState() => _LiveChatSettingsSubtabState();
}

class _LiveChatSettingsSubtabState extends State<LiveChatSettingsSubtab> {
  Map<String, dynamic> _draft = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _testingBell = false;
  Timer? _bellPreviewTimer;

  final _holidayMsgCtrl = TextEditingController();
  final _offHoursMsgCtrl = TextEditingController();
  final _newHolidayNameCtrl = TextEditingController();
  DateTime _newHolidayDate = DateTime.now();
  bool _newHolidayRecurring = false;

  static const List<Map<String, String>> _dayDefs = [
    {'key': 'mon', 'label': 'Monday', 'short': 'Mon'},
    {'key': 'tue', 'label': 'Tuesday', 'short': 'Tue'},
    {'key': 'wed', 'label': 'Wednesday', 'short': 'Wed'},
    {'key': 'thu', 'label': 'Thursday', 'short': 'Thu'},
    {'key': 'fri', 'label': 'Friday', 'short': 'Fri'},
    {'key': 'sat', 'label': 'Saturday', 'short': 'Sat'},
    {'key': 'sun', 'label': 'Sunday', 'short': 'Sun'},
  ];

  static const List<String> _timeSlots = [
    '06:00',
    '07:00',
    '08:00',
    '08:30',
    '09:00',
    '09:30',
    '10:00',
    '10:30',
    '11:00',
    '12:00',
    '13:00',
    '14:00',
    '15:00',
    '16:00',
    '17:00',
    '17:30',
    '18:00',
    '18:30',
    '19:00',
    '20:00',
    '21:00',
    '22:00',
    '23:00',
  ];

  static const List<String> _timezones = [
    'Asia/Kolkata',
    'UTC',
    'Asia/Dubai',
    'Asia/Singapore',
    'Europe/London',
    'America/New_York',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _bellPreviewTimer?.cancel();
    if (_testingBell) stopWebRingtone();
    _holidayMsgCtrl.dispose();
    _offHoursMsgCtrl.dispose();
    _newHolidayNameCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _normalizedSchedule(Map<String, dynamic> ops) {
    final raw = (ops['schedule'] is Map)
        ? Map<String, dynamic>.from(ops['schedule'] as Map)
        : <String, dynamic>{};
    final rawDays = (raw['working_days'] is Map)
        ? Map<String, dynamic>.from(raw['working_days'] as Map)
        : <String, dynamic>{};
    final workingDays = <String, dynamic>{};
    for (final d in _dayDefs) {
      final k = d['key']!;
      final existing = (rawDays[k] is Map)
          ? Map<String, dynamic>.from(rawDays[k] as Map)
          : <String, dynamic>{};
      workingDays[k] = {
        'enabled': existing.containsKey('enabled')
            ? existing['enabled'] == true
            : (k != 'sun'),
        'start': existing['start']?.toString() ?? '09:00',
        'end': existing['end']?.toString() ?? (k == 'sat' ? '14:00' : '18:00'),
      };
    }
    final holidays = (raw['holidays'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return {
      'timezone': raw['timezone']?.toString() ?? 'Asia/Kolkata',
      'working_days': workingDays,
      'holidays': holidays,
      'holiday_message': raw['holiday_message']?.toString() ?? '',
      'off_hours_message': raw['off_hours_message']?.toString() ?? '',
    };
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await LiveChatApiService.instance.fetchConfig();
      if (!mounted) return;
      final draft =
          Map<String, dynamic>.from((res['draft_config'] as Map?) ?? {});
      final ops =
          Map<String, dynamic>.from((draft['operations'] as Map?) ?? {});
      final sched = _normalizedSchedule(ops);
      ops['schedule'] = sched;
      draft['operations'] = ops;
      _holidayMsgCtrl.text = sched['holiday_message']?.toString() ?? '';
      _offHoursMsgCtrl.text = sched['off_hours_message']?.toString() ?? '';
      setState(() {
        _draft = draft;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  void _updateOps(Map<String, dynamic> patch) {
    final ops = Map<String, dynamic>.from((_draft['operations'] as Map?) ?? {});
    ops.addAll(patch);
    setState(() => _draft['operations'] = ops);
  }

  void _updateSchedule(Map<String, dynamic> patch) {
    final ops = Map<String, dynamic>.from((_draft['operations'] as Map?) ?? {});
    final sched = _normalizedSchedule(ops)..addAll(patch);
    ops['schedule'] = sched;
    setState(() => _draft['operations'] = ops);
  }

  String _formatDateYmd(DateTime d) {
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}-$m-$day';
  }

  void _toggleBellPreview() {
    _bellPreviewTimer?.cancel();
    if (_testingBell) {
      stopWebRingtone();
      setState(() => _testingBell = false);
      return;
    }
    unlockWebAudio();
    startWebRingtone();
    setState(() => _testingBell = true);
    _bellPreviewTimer = Timer(const Duration(seconds: 4), () {
      stopWebRingtone();
      if (mounted) setState(() => _testingBell = false);
    });
  }

  Future<void> _saveAndPublish() async {
    setState(() => _saving = true);
    try {
      _updateSchedule({
        'holiday_message': _holidayMsgCtrl.text.trim(),
        'off_hours_message': _offHoursMsgCtrl.text.trim(),
      });
      await LiveChatApiService.instance.saveConfigDraft(_draft);
      await LiveChatApiService.instance.publishConfig();
      widget.onChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Channel settings, ringing bell & schedule published live!'),
            backgroundColor: Colors.green),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Save failed: $e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
    if (_error != null) {
      return lcSurfaceCard(
        context,
        child: Row(children: [
          const Icon(Icons.error_outline, color: Colors.redAccent),
          const SizedBox(width: 8),
          Expanded(child: Text('Error loading settings: $_error')),
          ElevatedButton(onPressed: _load, child: const Text('Retry')),
        ]),
      );
    }

    final ops = Map<String, dynamic>.from((_draft['operations'] as Map?) ?? {});
    final sched = _normalizedSchedule(ops);
    final workingDays = Map<String, dynamic>.from(sched['working_days'] as Map);
    final holidays = (sched['holidays'] as List)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final ringSec =
        int.tryParse('${ops['ring_timeout_seconds'] ?? 300}') ?? 300;
    final maxAttachMb = int.tryParse('${ops['max_attachment_mb'] ?? 5}') ?? 5;
    final currentTz = sched['timezone']?.toString() ?? 'Asia/Kolkata';
    final tzOptions = _timezones.contains(currentTz)
        ? _timezones
        : [currentTz, ..._timezones];
    final masterOnline = ops['live_chat_online'] != false;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top 2-Column Enterprise Console
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 980;

            final operationsCard = lcSurfaceCard(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10)),
                        child: const Icon(Icons.settings_phone_rounded,
                            color: Color(0xFF818CF8), size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Live Support Channels & Ringing Bell',
                                style: GoogleFonts.outfit(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.bold)),
                            Text(
                                'Master online switch, call-style bell timing, and file policies.',
                                style: GoogleFonts.dmSans(
                                    fontSize: 12, color: Colors.grey)),
                          ],
                        ),
                      ),
                      LcStatusPill(
                        label: masterOnline ? 'Online' : 'Offline',
                        color: masterOnline
                            ? const Color(0xFF10B981)
                            : Colors.amber.shade700,
                        showDot: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Material(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                          color: isDark
                              ? Colors.white10
                              : const Color(0xFFE2E8F0)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      child: Column(
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Master Live Human Support',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600)),
                            subtitle: const Text(
                                'When OFF, EduAI assists visitors 24/7 & captures Contact Enquiries.',
                                style: TextStyle(fontSize: 11.5)),
                            value: masterOnline,
                            onChanged: (v) =>
                                _updateOps({'live_chat_online': v}),
                          ),
                          const Divider(height: 10),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                                'Ring All Selected Responders Simultaneously',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600)),
                            subtitle: const Text(
                                'Bell rings for every available responder until any one agent accepts.',
                                style: TextStyle(fontSize: 11.5)),
                            value: ops['ring_all_selected_agents'] != false,
                            onChanged: (v) =>
                                _updateOps({'ring_all_selected_agents': v}),
                          ),
                          const Divider(height: 10),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                                'Auto-Convert Offline Chats to Enquiries',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600)),
                            subtitle: const Text(
                                'Log unresolved off-hours requests into Contact Management.',
                                style: TextStyle(fontSize: 11.5)),
                            value:
                                ops['auto_convert_offline_to_enquiry'] != false,
                            onChanged: (v) => _updateOps(
                                {'auto_convert_offline_to_enquiry': v}),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('Call Ringing Bell Duration',
                      style: GoogleFonts.outfit(
                          fontSize: 13.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ...[
                        {'sec': 180, 'label': '3 min'},
                        {'sec': 300, 'label': '5 min (Default)'},
                        {'sec': 420, 'label': '7 min'},
                        {'sec': 600, 'label': '10 min'},
                      ].map((opt) {
                        final s = opt['sec'] as int;
                        final sel = ringSec == s;
                        return ChoiceChip(
                          label: Text(opt['label'].toString(),
                              style: const TextStyle(fontSize: 12)),
                          selected: sel,
                          onSelected: (_) =>
                              _updateOps({'ring_timeout_seconds': s}),
                        );
                      }),
                      OutlinedButton.icon(
                        onPressed: _toggleBellPreview,
                        icon: Icon(
                            _testingBell
                                ? Icons.stop_rounded
                                : Icons.volume_up_rounded,
                            size: 16),
                        label: Text(
                            _testingBell ? 'Stop Bell' : 'Test Bell Sound'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  AppSearchableDropdownFormField<int>.fromMenuItems(
                    value:
                        [2, 5, 10, 20].contains(maxAttachMb) ? maxAttachMb : 5,
                    labelText: 'Max Public Visitor Attachment Size',
                    isDense: true,
                    items: const [2, 5, 10, 20]
                        .map((mb) => DropdownMenuItem(
                            value: mb,
                            child: Text('$mb MB (PDF, JPG, PNG, DOC, DOCX)')))
                        .toList(),
                    onChanged: (v) => _updateOps({'max_attachment_mb': v ?? 5}),
                  ),
                ],
              ),
            );

            final holidaysCard = lcSurfaceCard(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10)),
                        child: Icon(Icons.celebration_outlined,
                            color: Colors.amber.shade700, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Holidays & Visitor Notices',
                                style: GoogleFonts.outfit(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.bold)),
                            Text(
                                'On holidays or closed hours, visitors are informed cleanly while EduAI assists 24/7.',
                                style: GoogleFonts.dmSans(
                                    fontSize: 12, color: Colors.grey)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _newHolidayDate,
                            firstDate: DateTime(2024),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null && mounted) {
                            setState(() => _newHolidayDate = picked);
                          }
                        },
                        icon:
                            const Icon(Icons.calendar_today_rounded, size: 15),
                        label: Text(_formatDateYmd(_newHolidayDate)),
                      ),
                      SizedBox(
                        width: 220,
                        child: TextField(
                          controller: _newHolidayNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Holiday Name',
                            hintText: 'e.g. Diwali / Annual Break',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(
                            value: _newHolidayRecurring,
                            onChanged: (v) => setState(
                                () => _newHolidayRecurring = v == true),
                          ),
                          const Text('Yearly', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                      ElevatedButton.icon(
                        onPressed: () {
                          final name = _newHolidayNameCtrl.text.trim();
                          if (name.isEmpty) return;
                          final dateStr = _formatDateYmd(_newHolidayDate);
                          final next = List<Map<String, dynamic>>.from(holidays)
                            ..removeWhere(
                                (h) => h['date']?.toString() == dateStr)
                            ..add({
                              'date': dateStr,
                              'name': name,
                              'recurring': _newHolidayRecurring
                            })
                            ..sort((a, b) => (a['date'] ?? '')
                                .toString()
                                .compareTo((b['date'] ?? '').toString()));
                          _newHolidayNameCtrl.clear();
                          _updateSchedule({'holidays': next});
                        },
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add'),
                        style: ElevatedButton.styleFrom(
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (holidays.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: isDark
                                ? Colors.white10
                                : const Color(0xFFE2E8F0)),
                      ),
                      child: const Text(
                          'No holidays scheduled. Agents follow weekly working hours.',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: holidays.map((h) {
                        final d = h['date']?.toString() ?? '';
                        final n = h['name']?.toString() ?? 'Holiday';
                        final rec = h['recurring'] == true ? ' • Yearly' : '';
                        return Chip(
                          avatar: const Icon(Icons.event_busy,
                              size: 15, color: Colors.orange),
                          label: Text('$d — $n$rec',
                              style: const TextStyle(fontSize: 12)),
                          onDeleted: () {
                            final next =
                                List<Map<String, dynamic>>.from(holidays)
                                  ..removeWhere((x) =>
                                      x['date']?.toString() == d &&
                                      x['name']?.toString() == n);
                            _updateSchedule({'holidays': next});
                          },
                        );
                      }).toList(),
                    ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _holidayMsgCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Custom Holiday Visitor Notice (optional)',
                      hintText:
                          'Leave blank for auto-notice with holiday name + 24/7 EduAI support.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _offHoursMsgCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Custom Outside-Hours Notice (optional)',
                      hintText:
                          'Leave blank for auto-notice showing working hours + 24/7 EduAI support.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: operationsCard),
                  const SizedBox(width: 16),
                  Expanded(child: holidaysCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                operationsCard,
                const SizedBox(height: 16),
                holidaysCard
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Bottom Full-Width Weekly Working Hours Grid (Zero horizontal overflow!)
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Weekly Real-Agent Support Hours',
                          style: GoogleFonts.outfit(
                              fontSize: 17, fontWeight: FontWeight.bold)),
                      Text(
                          'Configure active human support hours per weekday. Outside these hours, visitors see your schedule notice and chat with EduAI.',
                          style: GoogleFonts.dmSans(
                              fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton(
                        onPressed: () {
                          for (final d in _dayDefs) {
                            final k = d['key']!;
                            workingDays[k] = {
                              'enabled': k != 'sun',
                              'start': '09:00',
                              'end': k == 'sat' ? '14:00' : '18:00'
                            };
                          }
                          _updateSchedule({'working_days': workingDays});
                        },
                        child: const Text('Preset: Mon–Sat',
                            style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          for (final d in _dayDefs) {
                            final k = d['key']!;
                            workingDays[k] = {
                              'enabled': k != 'sat' && k != 'sun',
                              'start': '09:00',
                              'end': '18:00'
                            };
                          }
                          _updateSchedule({'working_days': workingDays});
                        },
                        child: const Text('Preset: Mon–Fri',
                            style: TextStyle(fontSize: 12)),
                      ),
                      SizedBox(
                        width: 225,
                        child: AppSearchableDropdownFormField<
                            String>.fromMenuItems(
                          value: currentTz,
                          labelText: 'Support Timezone',
                          isDense: true,
                          items: tzOptions
                              .map((tz) => DropdownMenuItem(
                                  value: tz,
                                  child: Text(tz,
                                      overflow: TextOverflow.ellipsis)))
                              .toList(),
                          onChanged: (v) => _updateSchedule(
                              {'timezone': v ?? 'Asia/Kolkata'}),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ..._dayDefs.map((d) {
                final key = d['key']!;
                final cfg = Map<String, dynamic>.from(
                    (workingDays[key] as Map?) ??
                        {'enabled': true, 'start': '09:00', 'end': '18:00'});
                final enabled = cfg['enabled'] == true;
                final startVal = cfg['start']?.toString() ?? '09:00';
                final endVal = cfg['end']?.toString() ?? '18:00';
                final startItems = _timeSlots.contains(startVal)
                    ? _timeSlots
                    : [startVal, ..._timeSlots];
                final endItems = _timeSlots.contains(endVal)
                    ? _timeSlots
                    : [endVal, ..._timeSlots];

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                        color:
                            isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
                  ),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                              width: 105,
                              child: Text(d['label']!,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13))),
                          Switch(
                            value: enabled,
                            onChanged: (v) {
                              workingDays[key] = {...cfg, 'enabled': v};
                              _updateSchedule({'working_days': workingDays});
                            },
                          ),
                          const SizedBox(width: 6),
                          LcStatusPill(
                            label: enabled ? 'Open' : 'Closed',
                            color:
                                enabled ? const Color(0xFF10B981) : Colors.grey,
                            showDot: enabled,
                          ),
                        ],
                      ),
                      if (enabled)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 132,
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                value: startVal,
                                labelText: 'Start',
                                isDense: true,
                                items: startItems
                                    .map((t) => DropdownMenuItem(
                                        value: t,
                                        child: Text(t,
                                            style: const TextStyle(
                                                fontSize: 12.5))))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    workingDays[key] = {...cfg, 'start': v};
                                    _updateSchedule(
                                        {'working_days': workingDays});
                                  }
                                },
                              ),
                            ),
                            const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text('to',
                                    style: TextStyle(
                                        fontSize: 12, color: Colors.grey))),
                            SizedBox(
                              width: 132,
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                value: endVal,
                                labelText: 'End',
                                isDense: true,
                                items: endItems
                                    .map((t) => DropdownMenuItem(
                                        value: t,
                                        child: Text(t,
                                            style: const TextStyle(
                                                fontSize: 12.5))))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    workingDays[key] = {...cfg, 'end': v};
                                    _updateSchedule(
                                        {'working_days': workingDays});
                                  }
                                },
                              ),
                            ),
                          ],
                        )
                      else
                        const Text('Agents off — EduAI active 24/7',
                            style: TextStyle(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _load,
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: const Text('Discard Unsaved'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _saving ? null : _saveAndPublish,
                    icon: const Icon(Icons.publish_rounded, size: 16),
                    label: Text(_saving
                        ? 'Publishing...'
                        : 'Save & Publish All Settings'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 14),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class LiveChatAuditLogSubtab extends StatefulWidget {
  const LiveChatAuditLogSubtab({super.key});

  @override
  State<LiveChatAuditLogSubtab> createState() => _LiveChatAuditLogSubtabState();
}

class _LiveChatAuditLogSubtabState extends State<LiveChatAuditLogSubtab> {
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;
  String? _error;

  final _searchCtrl = TextEditingController();
  String _categoryFilter = 'ALL';
  String _statusFilter = 'ALL';
  int _page = 1;
  int _pageSize = 10;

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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await LiveChatApiService.instance.fetchAuditLogs(
        limit: 200,
        category: _categoryFilter == 'ALL' ? null : _categoryFilter,
      );
      if (!mounted) return;
      setState(() {
        _logs = (res['data'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _logs.where((l) {
      final cat = (l['category'] ?? '').toString();
      final status = (l['status'] ?? 'Success').toString();
      if (_categoryFilter != 'ALL' && cat != _categoryFilter) return false;
      if (_statusFilter != 'ALL' &&
          status.toLowerCase() != _statusFilter.toLowerCase()) return false;
      if (q.isEmpty) return true;
      final blob = [
        l['actor_name'],
        l['actor_role'],
        l['event_type'],
        l['category'],
        l['action'],
        l['resource'],
        l['resource_type'],
      ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
      return blob.contains(q);
    }).toList();
  }

  Future<void> _exportCsv(List<Map<String, dynamic>> rows) async {
    final buf = StringBuffer(
        'Timestamp,Actor,Role,Category,Event,Action,Resource,Status\n');
    for (final l in rows) {
      final ts = (l['created_at']?.toString() ?? '')
          .split('.')
          .first
          .replaceAll('T', ' ');
      final actor =
          (l['actor_name'] ?? 'System').toString().replaceAll(',', ' ');
      final role = (l['actor_role'] ?? '').toString().replaceAll(',', ' ');
      final cat = (l['category'] ?? '').toString().replaceAll(',', ' ');
      final ev = (l['event_type'] ?? '').toString().replaceAll(',', ' ');
      final act = (l['action'] ?? '').toString().replaceAll(',', ' ');
      final res = (l['resource'] ?? '').toString().replaceAll(',', ' ');
      final st = (l['status'] ?? 'Success').toString();
      buf.writeln('$ts,$actor,$role,$cat,$ev,$act,$res,$st');
    }
    await getDownloadHelper().downloadBytes(
      Uint8List.fromList(utf8.encode(buf.toString())),
      'live_chat_audit_logs.csv',
    );
  }

  void _inspectLog(Map<String, dynamic> l) {
    final prettyDetails =
        const JsonEncoder.withIndent('  ').convert(l['details'] ?? {});
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text('${l['event_type'] ?? 'Audit Event'}'),
        content: SizedBox(
          width: math.min(520.0, MediaQuery.sizeOf(ctx).width - 80),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    'Timestamp: ${(l['created_at']?.toString() ?? '').split('.').first.replaceAll('T', ' ')}',
                    style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 4),
                Text(
                    'Actor: ${l['actor_name'] ?? 'System'} (${l['actor_role'] ?? '-'})',
                    style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 4),
                Text(
                    'Category: ${l['category'] ?? '-'} • Resource: ${l['resource'] ?? '-'}',
                    style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 4),
                Text('Action: ${l['action'] ?? '-'}',
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                const Text('Structured Payload / Changes:',
                    style: TextStyle(fontSize: 11.5, color: Colors.grey)),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: SelectableText(prettyDetails,
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 11.5)),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final successCount = _logs
        .where((l) => (l['status']?.toString() ?? 'Success') == 'Success')
        .length;
    final routingCount = _logs
        .where((l) => (l['category']?.toString() ?? '') == 'Routing & Handover')
        .length;
    final configSecCount = _logs
        .where(
            (l) => (l['category']?.toString() ?? '') == 'Settings & Security')
        .length;

    final filtered = _filtered;
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final safePage = _page.clamp(1, totalPages);
    final pageRows =
        filtered.skip((safePage - 1) * _pageSize).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LcKpiRow(cards: [
          LcKpiStatCard(
            label: 'Total Audit Events',
            value: '${_logs.length}',
            icon: Icons.receipt_long_outlined,
            accent: Theme.of(context).colorScheme.primary,
            active: _categoryFilter == 'ALL',
            onTap: () {
              setState(() {
                _categoryFilter = 'ALL';
                _page = 1;
              });
              _load();
            },
          ),
          LcKpiStatCard(
            label: 'Routing & Handovers',
            value: '$routingCount',
            icon: Icons.alt_route_rounded,
            accent: const Color(0xFF06B6D4),
            active: _categoryFilter == 'Routing & Handover',
            onTap: () {
              setState(() {
                _categoryFilter = 'Routing & Handover';
                _page = 1;
              });
              _load();
            },
          ),
          LcKpiStatCard(
            label: 'Settings & Moderation',
            value: '$configSecCount',
            icon: Icons.security_rounded,
            accent: Colors.amber.shade700,
            active: _categoryFilter == 'Settings & Security',
            onTap: () {
              setState(() {
                _categoryFilter = 'Settings & Security';
                _page = 1;
              });
              _load();
            },
          ),
          LcKpiStatCard(
            label: 'Successful Events',
            value: '$successCount',
            icon: Icons.verified_outlined,
            accent: const Color(0xFF10B981),
          ),
        ]),
        const SizedBox(height: 16),
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LcGridToolbar(
                title: 'Live Chat & AI Support Audit Log',
                subtitle:
                    'Full tamper-evident trail of agent acceptances, routing handovers, automation runs, KB edits, and config publishes.',
                searchController: _searchCtrl,
                searchHint: 'Search actor, event, action, or CHT ref...',
                onSearchChanged: (_) => setState(() => _page = 1),
                filterPills: const [
                  MapEntry('ALL', 'All Events'),
                  MapEntry('Routing & Handover', 'Routing & Handover'),
                  MapEntry('Settings & Security', 'Settings & Security'),
                  MapEntry('AI & KB', 'AI & KB'),
                  MapEntry('Automation', 'Automation'),
                ],
                selectedFilter: _categoryFilter,
                onFilterSelected: (f) {
                  setState(() {
                    _categoryFilter = f;
                    _page = 1;
                  });
                  _load();
                },
                extraFilters: [
                  SizedBox(
                    width: 175,
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      value: _statusFilter,
                      labelText: 'Status',
                      isDense: true,
                      items: SystemLookupService.instance.cachedLabels('AUDIT_STATUS', platformMode: false, includeAll: true, allLabel: 'ALL', fallback: const ['Success', 'Failed'])
                          .map((s) => DropdownMenuItem(
                              value: s,
                              child: Text(s == 'ALL' ? 'All Status' : s,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12))))
                          .toList(),
                      onChanged: (v) => setState(() {
                        _statusFilter = v ?? 'ALL';
                        _page = 1;
                      }),
                    ),
                  ),
                ],
                onRefresh: _load,
                actions: [
                  OutlinedButton.icon(
                    onPressed:
                        filtered.isEmpty ? null : () => _exportCsv(filtered),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Export CSV'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(32),
                        child: CircularProgressIndicator()))
              else if (_error != null)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10)),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: Colors.redAccent),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text('Could not load audit logs: $_error')),
                      ElevatedButton(
                          onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                )
              else
                LcEnterpriseTable(
                  totalCount: filtered.length,
                  page: safePage,
                  pageSize: _pageSize,
                  onPageChanged: (p) => setState(() => _page = p),
                  onPageSizeChanged: (ps) => setState(() {
                    _pageSize = ps;
                    _page = 1;
                  }),
                  emptyTitle: 'No audit log entries recorded yet',
                  emptySubtitle:
                      'Activity from handovers, agent assignments, KB updates, and settings changes appears here automatically.',
                  columns: const [
                    DataColumn(label: Text('Timestamp')),
                    DataColumn(label: Text('Actor')),
                    DataColumn(label: Text('Category')),
                    DataColumn(label: Text('Event & Action')),
                    DataColumn(label: Text('Resource')),
                    DataColumn(label: Text('Status')),
                    DataColumn(label: Text('Details')),
                  ],
                  rows: pageRows.map((l) {
                    final ts = (l['created_at']?.toString() ?? '')
                        .split('.')
                        .first
                        .replaceAll('T', ' ');
                    final cat = l['category']?.toString() ?? 'Live Chat';
                    final st = l['status']?.toString() ?? 'Success';
                    final catColor = cat == 'Routing & Handover'
                        ? const Color(0xFF06B6D4)
                        : (cat == 'Settings & Security'
                            ? Colors.amber.shade700
                            : (cat == 'Automation'
                                ? const Color(0xFF8B5CF6)
                                : Theme.of(context).colorScheme.primary));

                    return DataRow(cells: [
                      DataCell(Text(ts,
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.grey))),
                      DataCell(Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l['actor_name']?.toString() ?? 'System',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 12.5)),
                          Text(l['actor_role']?.toString() ?? '',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Colors.grey)),
                        ],
                      )),
                      DataCell(LcStatusPill(label: cat, color: catColor)),
                      DataCell(SizedBox(
                        width: 280,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l['event_type']?.toString() ?? '',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 12),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            Text(l['action']?.toString() ?? '',
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.grey),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      )),
                      DataCell(Text(l['resource']?.toString() ?? '-',
                          style: const TextStyle(fontSize: 12))),
                      DataCell(LcStatusPill(
                        label: st,
                        color: st == 'Success'
                            ? const Color(0xFF10B981)
                            : Colors.redAccent,
                        showDot: true,
                      )),
                      DataCell(IconButton(
                        tooltip: 'Inspect JSON Payload',
                        icon: const Icon(Icons.data_object_rounded, size: 17),
                        onPressed: () => _inspectLog(l),
                      )),
                    ]);
                  }).toList(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
