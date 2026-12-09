import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';
import '../platform_widgets.dart';

class PlatformWorkScreen extends ConsumerStatefulWidget {
  const PlatformWorkScreen({super.key});

  @override
  ConsumerState<PlatformWorkScreen> createState() => _PlatformWorkScreenState();
}

class _PlatformWorkScreenState extends ConsumerState<PlatformWorkScreen> {
  bool _loading = true;
  bool _boardView = false;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  int _total = 0;
  int _page = 1;
  int _pageSize = 15;
  String _search = '';
  String _statusFilter = 'all';
  String _priorityFilter = 'all';
  String _typeFilter = 'all';
  String _sortBy = 'created_at';
  String _sortDir = 'DESC';

  int? get _sortColIdx => switch (_sortBy) {
        'item_code' => 0,
        'title' => 1,
        'item_type' => 2,
        'status' => 3,
        'priority' => 4,
        'story_points' => 5,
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final q = [
        if (_search.isNotEmpty) 'search=${Uri.encodeQueryComponent(_search)}',
        if (_statusFilter != 'all') 'status=$_statusFilter',
        if (_priorityFilter != 'all') 'priority=$_priorityFilter',
        if (_typeFilter != 'all') 'item_type=$_typeFilter',
        'page=$_page',
        'page_size=$_pageSize',
        'sort_by=$_sortBy',
        'sort_dir=$_sortDir',
      ].join('&');
      final res = await ApiService().get('/platform/work?$q', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final raw = (res['data']['items'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (mounted) {
          setState(() {
            _items = raw;
            _total = (res['data']['total'] as int?) ?? raw.length;
            _loading = false;
          });
        }
      } else {
        throw Exception(res['detail'] ?? 'Failed to load work items');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _openDialog([Map<String, dynamic>? existing]) async {
    final lookups = ref.read(platformLookupsProvider);
    final typeOpts = lookups.valuesFor('WORK_TYPE').map((e) => '${e['code']}').toList();
    if (typeOpts.isEmpty) typeOpts.addAll(['task', 'onboarding', 'incident', 'deployment', 'audit']);
    final statusOpts = lookups.valuesFor('WORK_STATUS').map((e) => '${e['code']}').toList();
    if (statusOpts.isEmpty) statusOpts.addAll(['backlog', 'todo', 'in_progress', 'review', 'done']);
    final prioOpts = lookups.valuesFor('WORK_PRIORITY').map((e) => '${e['code']}').toList();
    if (prioOpts.isEmpty) prioOpts.addAll(['low', 'medium', 'high', 'critical']);

    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    final pointsCtrl = TextEditingController(text: '${existing?['story_points'] ?? 2}');
    String itemType = existing?['item_type']?.toString() ?? typeOpts.first;
    String status = existing?['status']?.toString() ?? statusOpts.first;
    String priority = existing?['priority']?.toString() ?? prioOpts.first;
    if (!typeOpts.contains(itemType)) typeOpts.add(itemType);
    if (!statusOpts.contains(status)) statusOpts.add(status);
    if (!prioOpts.contains(priority)) prioOpts.add(priority);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
          title: Text(existing == null ? 'Create Platform Work Item' : 'Edit ${existing['item_code']}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title *')),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Description / Action Items')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: itemType,
                          labelText: 'Type',
                          items: typeOpts,
                          onChanged: (v) {
                            if (v != null) setS(() => itemType = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: status,
                          labelText: 'Status',
                          items: statusOpts,
                          onChanged: (v) {
                            if (v != null) setS(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: priority,
                          labelText: 'Priority',
                          items: prioOpts,
                          onChanged: (v) {
                            if (v != null) setS(() => priority = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: pointsCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Effort Points'))),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                try {
                  final body = {
                    'title': titleCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'item_type': itemType,
                    'status': status,
                    'priority': priority,
                    'story_points': int.tryParse(pointsCtrl.text.trim()) ?? 2,
                  };
                  if (existing == null) {
                    await ApiService().post('/platform/work', body);
                  } else {
                    await ApiService().put('/platform/work/${existing['id']}', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Save Work Item'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Work item saved.');
      _load();
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> it) async {
    final yes = await showPlatformConfirmDialog(
      context,
      title: 'Delete ${it['item_code']}?',
      message: 'Remove "${it['title']}" from the platform work backlog?',
      confirmLabel: 'Delete',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!yes) return;
    try {
      await ApiService().delete('/platform/work/${it['id']}');
      if (mounted) showPlatformToast(context, 'Work item deleted.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lookups = ref.watch(platformLookupsProvider);
    final statusOpts = ['all', ...lookups.valuesFor('WORK_STATUS').map((e) => '${e['code']}')];
    if (statusOpts.length == 1) statusOpts.addAll(['backlog', 'todo', 'in_progress', 'review', 'done']);
    final prioOpts = ['all', ...lookups.valuesFor('WORK_PRIORITY').map((e) => '${e['code']}')];
    if (prioOpts.length == 1) prioOpts.addAll(['low', 'medium', 'high', 'critical']);
    final typeOpts = ['all', ...lookups.valuesFor('WORK_TYPE').map((e) => '${e['code']}')];
    if (typeOpts.length == 1) typeOpts.addAll(['task', 'onboarding', 'incident', 'deployment', 'audit']);

    final openCount = _items.where((i) => '${i['status']}' != 'done').length;
    final highCount = _items.where((i) => ['high', 'critical'].contains('${i['priority']}')).length;
    final doneCount = _items.where((i) => '${i['status']}' == 'done').length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'Platform Engineering & Ops',
            title: 'Work & Incident Management',
            subtitle: 'Track school onboarding tasks, release rollouts, compliance audits, and SRE work assignments.',
            icon: Icons.task_alt_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.table_rows_outlined, size: 16), label: Text('Grid')),
                  ButtonSegment(value: true, icon: Icon(Icons.view_kanban_outlined, size: 16), label: Text('Board')),
                ],
                selected: {_boardView},
                onSelectionChanged: (s) => setState(() => _boardView = s.first),
              ),
              PlatformPageHeader.primaryButton(
                onPressed: () => _openDialog(),
                icon: Icons.add_task_rounded,
                label: 'New Work Item',
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (ctx, c) {
            final w = c.maxWidth >= 900 ? (c.maxWidth - 42) / 4 : (c.maxWidth >= 560 ? (c.maxWidth - 14) / 2 : c.maxWidth);
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(width: w, child: PlatformKpiCard(label: 'Total Items', value: '$_total', icon: Icons.list_alt_rounded, color: cs.primary)),
                SizedBox(width: w, child: PlatformKpiCard(label: 'Active / Open', value: '$openCount', icon: Icons.pending_actions_rounded, color: const Color(0xFF0284C7))),
                SizedBox(width: w, child: PlatformKpiCard(label: 'High / Critical', value: '$highCount', icon: Icons.priority_high_rounded, color: const Color(0xFFF59E0B))),
                SizedBox(width: w, child: PlatformKpiCard(label: 'Completed', value: '$doneCount', icon: Icons.check_circle_outline_rounded, color: const Color(0xFF10B981))),
              ],
            );
          }),
          const SizedBox(height: 16),
          PlatformSectionCard(
              title: _boardView ? 'Kanban Board' : 'Platform Work Backlog ($_total)',
              trailing: [
                SizedBox(
                  width: 200,
                  child: TextField(
                    decoration: const InputDecoration(hintText: 'Search code or title...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                    onSubmitted: (v) {
                      setState(() {
                        _search = v.trim();
                        _page = 1;
                      });
                      _load();
                    },
                  ),
                ),
                SizedBox(
                  width: 135,
                  child: AppSearchableDropdown<String>(
                    value: _typeFilter,
                    label: 'Type',
                    items: typeOpts,
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _typeFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 135,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: statusOpts,
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _statusFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 135,
                  child: AppSearchableDropdown<String>(
                    value: _priorityFilter,
                    label: 'Priority',
                    items: prioOpts,
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _priorityFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
              ],
              child: _loading && _items.isEmpty
                  ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                  : _error != null && _items.isEmpty
                      ? PlatformErrorState(message: _error!, onRetry: _load)
                      : _boardView
                          ? SizedBox(
                              height: 440,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                children: statusOpts.where((s) => s != 'all').map((colStatus) {
                                  final colItems = _items.where((i) => '${i['status']}'.toLowerCase() == colStatus.toLowerCase()).toList();
                                  return Container(
                                    width: 280,
                                    margin: const EdgeInsets.only(right: 12),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).scaffoldBackgroundColor,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.4)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Text(colStatus.toUpperCase(), style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800, fontSize: 12, color: cs.primary)),
                                            const Spacer(),
                                            Chip(label: Text('${colItems.length}'), visualDensity: VisualDensity.compact),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Expanded(
                                          child: ListView.builder(
                                            itemCount: colItems.length,
                                            itemBuilder: (_, idx) {
                                              final it = colItems[idx];
                                              return Card(
                                                margin: const EdgeInsets.only(bottom: 8),
                                                child: ListTile(
                                                  dense: true,
                                                  title: Text('${it['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                                                  subtitle: Text('${it['item_code']} • ${it['item_type']} • ${it['priority']}'),
                                                  onTap: () => _openDialog(it),
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: DataTable(
                                    sortColumnIndex: _sortColIdx,
                                    sortAscending: _sortDir == 'ASC',
                                    columns: [
                                      DataColumn(label: const Text('Code'), onSort: (_, asc) => _onSort('item_code', asc)),
                                      DataColumn(label: const Text('Title'), onSort: (_, asc) => _onSort('title', asc)),
                                      DataColumn(label: const Text('Type'), onSort: (_, asc) => _onSort('item_type', asc)),
                                      DataColumn(label: const Text('Status'), onSort: (_, asc) => _onSort('status', asc)),
                                      DataColumn(label: const Text('Priority'), onSort: (_, asc) => _onSort('priority', asc)),
                                      DataColumn(label: const Text('Pts'), numeric: true, onSort: (_, asc) => _onSort('story_points', asc)),
                                      const DataColumn(label: Text('Actions')),
                                    ],
                                    rows: _items.map((it) => DataRow(cells: [
                                      DataCell(Text('${it['item_code'] ?? ''}', style: GoogleFonts.jetBrainsMono(fontSize: 12, color: cs.primary, fontWeight: FontWeight.w700))),
                                      DataCell(Text('${it['title']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                                      DataCell(Text('${it['item_type']}')),
                                      DataCell(PlatformStatusBadge('${it['status']}')),
                                      DataCell(PlatformStatusBadge('${it['priority']}')),
                                      DataCell(Text('${it['story_points'] ?? 2}')),
                                      DataCell(Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openDialog(it)),
                                          IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)), onPressed: () => _deleteItem(it)),
                                        ],
                                      )),
                                    ])).toList(),
                                  ),
                                ),
                                PlatformPaginationBar(
                                  total: _total,
                                  page: _page,
                                  pageSize: _pageSize,
                                  onPageChanged: (p) {
                                    setState(() => _page = p);
                                    _load();
                                  },
                                  onPageSizeChanged: (ps) {
                                    setState(() {
                                      _pageSize = ps;
                                      _page = 1;
                                    });
                                    _load();
                                  },
                                ),
                              ],
                            ),
          ),
        ],
      ),
    );
  }
}
