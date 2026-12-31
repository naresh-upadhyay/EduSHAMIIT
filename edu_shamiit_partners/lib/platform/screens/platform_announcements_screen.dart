import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformAnnouncementsScreen extends ConsumerStatefulWidget {
  const PlatformAnnouncementsScreen({super.key});

  @override
  ConsumerState<PlatformAnnouncementsScreen> createState() =>
      _PlatformAnnouncementsScreenState();
}

class _PlatformAnnouncementsScreenState
    extends ConsumerState<PlatformAnnouncementsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  int _total = 0;
  int _page = 1;
  int _pageSize = 15;
  String _search = '';
  String _catFilter = 'all';
  String _prioFilter = 'all';
  String _statusFilter = 'all';
  String _sortBy = 'created_at';
  String _sortDir = 'DESC';

  int? get _sortColIdx => switch (_sortBy) {
        'title' => 0,
        'category' => 1,
        'priority' => 2,
        'target_scope' => 3,
        'status' => 4,
        'author_name' => 5,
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
        if (_catFilter != 'all') 'category=$_catFilter',
        if (_prioFilter != 'all') 'priority=$_prioFilter',
        if (_statusFilter != 'all') 'status=$_statusFilter',
        'page=$_page',
        'page_size=$_pageSize',
        'sort_by=$_sortBy',
        'sort_dir=$_sortDir',
      ].join('&');
      final res = await ApiService().get('/platform/announcements?$q', useCache: false);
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
        throw Exception(res['detail'] ?? 'Failed to load announcements');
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
    final cats = lookups.valuesFor('ANNOUNCEMENT_CATEGORY').map((e) => '${e['code']}').toList();
    if (cats.isEmpty) cats.addAll(['platform_update', 'maintenance', 'billing', 'security', 'feature_release']);
    final prios = lookups.valuesFor('ANNOUNCEMENT_PRIORITY').map((e) => '${e['code']}').toList();
    if (prios.isEmpty) prios.addAll(['normal', 'important', 'urgent']);

    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final bodyCtrl = TextEditingController(text: existing?['body']?.toString() ?? '');
    String category = existing?['category']?.toString() ?? cats.first;
    String priority = existing?['priority']?.toString() ?? prios.first;
    String status = existing?['status']?.toString() ?? 'published';
    String targetScope = existing?['target_scope']?.toString() ?? 'all_institutes';
    if (!cats.contains(category)) cats.add(category);
    if (!prios.contains(priority)) prios.add(priority);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
          title: Text(existing == null ? 'Publish Platform Announcement' : 'Edit Announcement'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Announcement Headline *')),
                  const SizedBox(height: 10),
                  TextField(controller: bodyCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Broadcast Message *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: category,
                          labelText: 'Category',
                          items: cats,
                          onChanged: (v) {
                            if (v != null) setS(() => category = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: priority,
                          labelText: 'Priority',
                          items: prios,
                          onChanged: (v) {
                            if (v != null) setS(() => priority = v);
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
                          value: status,
                          labelText: 'Status',
                          items: ref
                                  .read(platformLookupsProvider)
                                  .optionsFor('ANNOUNCEMENT_STATUS')
                                  .map((e) => e.code)
                                  .toList()
                                  .isNotEmpty
                              ? ref
                                  .read(platformLookupsProvider)
                                  .optionsFor('ANNOUNCEMENT_STATUS')
                                  .map((e) => e.code)
                                  .toList()
                              : const ['draft', 'published', 'archived'],
                          onChanged: (v) {
                            if (v != null) setS(() => status = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: targetScope,
                          labelText: 'Target Audience',
                          items: ref.read(platformLookupsProvider).codesFor(
                            'TARGET_AUDIENCE',
                            fallback: const ['all_institutes', 'platform_staff', 'trial_institutes'],
                          ),
                          onChanged: (v) {
                            if (v != null) setS(() => targetScope = v);
                          },
                        ),
                      ),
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
                if (titleCtrl.text.trim().isEmpty || bodyCtrl.text.trim().isEmpty) return;
                try {
                  final body = {
                    'title': titleCtrl.text.trim(),
                    'body': bodyCtrl.text.trim(),
                    'category': category,
                    'priority': priority,
                    'status': status,
                    'target_scope': targetScope,
                    'target_institute_ids': <String>[],
                  };
                  if (existing == null) {
                    await ApiService().post('/platform/announcements', body);
                  } else {
                    await ApiService().put('/platform/announcements/${existing['id']}', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Save Announcement'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Announcement saved.');
      _load();
    }
  }

  Future<void> _deleteAnnouncement(Map<String, dynamic> ann) async {
    final yes = await showPlatformConfirmDialog(
      context,
      title: 'Delete "${ann['title']}"?',
      message: 'Remove this broadcast announcement permanently?',
      confirmLabel: 'Delete',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!yes) return;
    try {
      await ApiService().delete('/platform/announcements/${ann['id']}');
      if (mounted) showPlatformToast(context, 'Announcement deleted.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lookups = ref.watch(platformLookupsProvider);
    final catOpts = ['all', ...lookups.valuesFor('ANNOUNCEMENT_CATEGORY').map((e) => '${e['code']}')];
    if (catOpts.length == 1) catOpts.addAll(['platform_update', 'maintenance', 'billing', 'security', 'feature_release']);
    final prioOpts = ['all', ...lookups.valuesFor('ANNOUNCEMENT_PRIORITY').map((e) => '${e['code']}')];
    if (prioOpts.length == 1) prioOpts.addAll(['normal', 'important', 'urgent']);

    final publishedCount = _items.where((i) => '${i['status']}' == 'published').length;
    final urgentCount = _items.where((i) => '${i['priority']}' == 'urgent').length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'SaaS Broadcast Communications',
            title: 'Platform Announcements',
            subtitle: 'Broadcast release notes, maintenance advisories, and compliance notices across institute tenants and internal staff.',
            icon: Icons.campaign_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openDialog(),
                icon: Icons.add_alert_rounded,
                label: 'New Announcement',
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (ctx, c) {
            final w = c.maxWidth >= 760 ? (c.maxWidth - 28) / 3 : c.maxWidth;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(width: w, child: PlatformKpiCard(label: 'Total Broadcasts', value: '$_total', icon: Icons.campaign_outlined, color: cs.primary)),
                SizedBox(width: w, child: PlatformKpiCard(label: 'Published', value: '$publishedCount', icon: Icons.public, color: const Color(0xFF10B981))),
                SizedBox(width: w, child: PlatformKpiCard(label: 'Urgent Notices', value: '$urgentCount', icon: Icons.priority_high_rounded, color: const Color(0xFFEF4444))),
              ],
            );
          }),
          const SizedBox(height: 16),
          PlatformSectionCard(
            title: 'Announcements Feed ($_total)',
            trailing: [
              SizedBox(
                width: 200,
                child: TextField(
                  decoration: const InputDecoration(hintText: 'Search headline or body...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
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
                width: 160,
                child: AppSearchableDropdown<String>(
                  value: _catFilter,
                  label: 'Category',
                  items: catOpts,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _catFilter = v;
                        _page = 1;
                      });
                      _load();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 130,
                child: AppSearchableDropdown<String>(
                  value: _prioFilter,
                  label: 'Priority',
                  items: prioOpts,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _prioFilter = v;
                        _page = 1;
                      });
                      _load();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 130,
                child: AppSearchableDropdown<String>(
                  value: _statusFilter,
                  label: 'Status',
                  items: lookups.codesFor(
                    'ANNOUNCEMENT_STATUS',
                    includeAll: true,
                    allValue: 'all',
                    fallback: const ['published', 'draft', 'archived'],
                  ),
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
            ],
            child: _loading && _items.isEmpty
                ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                : _error != null && _items.isEmpty
                    ? PlatformErrorState(message: _error!, onRetry: _load)
                    : _items.isEmpty
                        ? PlatformEmptyState(
                            title: 'No Announcements Published',
                            subtitle: 'Create your first SaaS-wide broadcast announcement.',
                            icon: Icons.campaign_outlined,
                            action: PlatformPageHeader.primaryButton(onPressed: () => _openDialog(), icon: Icons.add, label: 'Create Announcement'),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: ResizableDataTable(
                                  sortColumnIndex: _sortColIdx,
                                  sortAscending: _sortDir == 'ASC',
                                  columns: [
                                    DataColumn(label: const Text('Headline'), onSort: (_, asc) => _onSort('title', asc)),
                                    DataColumn(label: const Text('Category'), onSort: (_, asc) => _onSort('category', asc)),
                                    DataColumn(label: const Text('Priority'), onSort: (_, asc) => _onSort('priority', asc)),
                                    DataColumn(label: const Text('Audience'), onSort: (_, asc) => _onSort('target_scope', asc)),
                                    DataColumn(label: const Text('Status'), onSort: (_, asc) => _onSort('status', asc)),
                                    DataColumn(label: const Text('Author'), onSort: (_, asc) => _onSort('author_name', asc)),
                                    const DataColumn(label: Text('Actions')),
                                  ],
                                  rows: _items.map((a) => DataRow(cells: [
                                    DataCell(Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text('${a['title']}', style: TextStyle(fontWeight: FontWeight.w700, color: cs.primary)),
                                        Text('${a['body']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 11)),
                                      ],
                                    )),
                                    DataCell(Text('${a['category']}')),
                                    DataCell(PlatformStatusBadge('${a['priority']}')),
                                    DataCell(Text('${a['target_scope'] ?? 'all_institutes'}')),
                                    DataCell(PlatformStatusBadge('${a['status']}')),
                                    DataCell(Text('${a['author_name'] ?? 'Platform Owner'}')),
                                    DataCell(Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if ('${a['status']}'.toLowerCase() == 'archived')
                                          IconButton(
                                            tooltip: 'Restore Announcement to Draft',
                                            icon: const Icon(Icons.restore_from_trash_rounded, size: 18, color: Color(0xFF10B981)),
                                            onPressed: () async {
                                              await ApiService().put('/platform/announcements/${a['id']}', {
                                                'title': a['title'],
                                                'body': a['body'],
                                                'category': a['category'],
                                                'priority': a['priority'],
                                                'status': 'draft',
                                                'target_scope': a['target_scope'] ?? 'all_institutes',
                                                'target_institute_ids': <String>[],
                                              });
                                              if (mounted) showPlatformToast(context, 'Announcement restored to Draft.');
                                              _load();
                                            },
                                          ),
                                        IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openDialog(a)),
                                        IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)), onPressed: () => _deleteAnnouncement(a)),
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
