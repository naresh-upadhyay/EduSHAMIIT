import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';
import '../platform_widgets.dart';

class PlatformLookupsScreen extends ConsumerStatefulWidget {
  const PlatformLookupsScreen({super.key});

  @override
  ConsumerState<PlatformLookupsScreen> createState() => _PlatformLookupsScreenState();
}

class _PlatformLookupsScreenState extends ConsumerState<PlatformLookupsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _keys = [];
  String? _selectedKeyCode;
  String _keySearch = '';
  String _valSearch = '';
  String _valStatusFilter = 'all';
  int _valPage = 1;
  int _valPageSize = 12;
  String _valSortBy = 'sort_order';
  String _valSortOrder = 'ASC';
  int? _valSortColIdx = 2;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _onSortValues(String col, int colIdx, bool asc) {
    setState(() {
      if (_valSortBy == col) {
        _valSortOrder = _valSortOrder == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _valSortBy = col;
        _valSortOrder = asc ? 'ASC' : 'DESC';
      }
      _valSortColIdx = colIdx;
      _valPage = 1;
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().get(
        '/platform/lookups',
        query: {'include_inactive': 'true', 'sort_by': _valSortBy, 'sort_order': _valSortOrder},
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map) {
        final raw = (res['data']['keys'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        await ref.read(platformLookupsProvider.notifier).load(force: true);
        if (mounted) {
          setState(() {
            _keys = raw;
            if (_selectedKeyCode == null && raw.isNotEmpty) {
              _selectedKeyCode = '${raw.first['key_code']}';
            }
            _loading = false;
          });
        }
      } else {
        throw Exception(res['detail'] ?? 'Failed to load lookup registry');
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

  Future<void> _openKeyDialog([Map<String, dynamic>? existing]) async {
    final codeCtrl = TextEditingController(text: existing?['key_code']?.toString() ?? '');
    final nameCtrl = TextEditingController(text: existing?['key_name']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    String status = existing?['status']?.toString() ?? 'ACTIVE';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text(existing == null ? 'New Lookup Key' : 'Edit Lookup Key'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: codeCtrl, enabled: existing == null, decoration: const InputDecoration(labelText: 'Key Code (UPPER_SNAKE) *')),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Key Name *')),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Description')),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<String>(
                    value: status,
                    labelText: 'Status',
                    items: const ['ACTIVE', 'INACTIVE'],
                    onChanged: (v) {
                      if (v != null) setS(() => status = v);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService().post('/platform/lookups/keys', {
                    'key_id': existing?['id'],
                    'key_code': codeCtrl.text.trim().toUpperCase(),
                    'key_name': nameCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'status': status,
                  });
                  _selectedKeyCode = codeCtrl.text.trim().toUpperCase();
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Save Key'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Lookup key saved.');
      _load();
    }
  }

  Future<void> _openValueDialog(String keyCode, [Map<String, dynamic>? existing]) async {
    final codeCtrl = TextEditingController(text: existing?['code']?.toString() ?? '');
    final labelCtrl = TextEditingController(text: existing?['label']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    final sortCtrl = TextEditingController(text: '${existing?['sort_order'] ?? 10}');
    String status = existing?['status']?.toString() ?? 'ACTIVE';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text(existing == null ? 'Add Lookup Value ($keyCode)' : 'Edit Lookup Value'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Value Code *')),
                  const SizedBox(height: 10),
                  TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Display Label *')),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Description / Metadata')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: sortCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sort Order'))),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: status,
                          labelText: 'Status',
                          items: const ['ACTIVE', 'INACTIVE'],
                          onChanged: (v) {
                            if (v != null) setS(() => status = v);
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
                try {
                  await ApiService().post('/platform/lookups/$keyCode/values', {
                    'value_id': existing?['id'],
                    'value_code': codeCtrl.text.trim(),
                    'value_name': labelCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'sort_order': int.tryParse(sortCtrl.text.trim()) ?? 10,
                    'status': status,
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Save Value'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Lookup value saved.');
      _load();
    }
  }

  Future<void> _deleteValue(Map<String, dynamic> val) async {
    final yes = await showPlatformConfirmDialog(
      context,
      title: 'Delete lookup value "${val['label']}"?',
      message: 'Dropdowns using this key will immediately stop displaying this option.',
      confirmLabel: 'Delete',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!yes) return;
    try {
      await ApiService().delete('/platform/lookups/values/${val['id']}');
      if (mounted) showPlatformToast(context, 'Lookup value deleted.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filteredKeys = _keys.where((k) {
      if (_keySearch.isEmpty) return true;
      final q = _keySearch.toLowerCase();
      return '${k['key_code']}'.toLowerCase().contains(q) || '${k['key_name']}'.toLowerCase().contains(q);
    }).toList();

    final selectedKey = _keys.cast<Map<String, dynamic>?>().firstWhere(
          (k) => '${k?['key_code']}' == _selectedKeyCode,
          orElse: () => _keys.isNotEmpty ? _keys.first : null,
        );
    final allVals = (selectedKey?['values'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((v) {
          final q = _valSearch.toLowerCase();
          final matchesQ = q.isEmpty || '${v['code']}'.toLowerCase().contains(q) || '${v['label']}'.toLowerCase().contains(q);
          final matchesSt = _valStatusFilter == 'all' || '${v['status']}'.toUpperCase() == _valStatusFilter.toUpperCase();
          return matchesQ && matchesSt;
        })
        .toList();

    final start = ((_valPage - 1) * _valPageSize).clamp(0, allVals.length);
    final end = (start + _valPageSize).clamp(0, allVals.length);
    final pagedVals = allVals.sublist(start, end);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'Dynamic Dropdown Architecture',
            title: 'Platform Lookup Key-Value Manager',
            subtitle: 'Zero hardcoded dropdowns: every status, priority, category, ticket type, and color preset is managed here in PostgreSQL.',
            icon: Icons.tune_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openKeyDialog(),
                icon: Icons.add_box_outlined,
                label: 'New Lookup Key',
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loading && _keys.isEmpty)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_error != null && _keys.isEmpty)
            Expanded(child: PlatformErrorState(message: _error!, onRetry: _load))
          else
            Expanded(
              child: LayoutBuilder(builder: (ctx, c) {
                final wide = c.maxWidth >= 900;
                final keysPane = PlatformSectionCard(
                  title: 'Lookup Keys (${filteredKeys.length})',
                  trailing: [
                    SizedBox(
                      width: 170,
                      child: TextField(
                        decoration: const InputDecoration(hintText: 'Filter keys...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                        onChanged: (v) => setState(() => _keySearch = v.trim()),
                      ),
                    ),
                  ],
                  child: SizedBox(
                    height: wide ? 520 : 240,
                    child: ListView.separated(
                      itemCount: filteredKeys.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final k = filteredKeys[idx];
                        final code = '${k['key_code']}';
                        final active = code == '${selectedKey?['key_code']}';
                        final count = (k['values'] as List?)?.length ?? 0;
                        return ListTile(
                          dense: true,
                          selected: active,
                          selectedTileColor: cs.primary.withValues(alpha: 0.1),
                          title: Text('${k['key_name']}', style: TextStyle(fontWeight: FontWeight.w700, color: active ? cs.primary : null)),
                          subtitle: Text('$code • $count values', style: GoogleFonts.jetBrainsMono(fontSize: 11)),
                          trailing: IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            onPressed: () => _openKeyDialog(k),
                          ),
                          onTap: () => setState(() {
                            _selectedKeyCode = code;
                            _valPage = 1;
                          }),
                        );
                      },
                    ),
                  ),
                );

                final valuesPane = PlatformSectionCard(
                  title: selectedKey == null ? 'Select a Lookup Key' : '${selectedKey['key_name']} (${allVals.length})',
                  subtitle: selectedKey?['description']?.toString(),
                  trailing: [
                    if (selectedKey != null)
                      PlatformPageHeader.primaryButton(
                        onPressed: () => _openValueDialog('${selectedKey['key_code']}'),
                        icon: Icons.add,
                        label: 'Add Value',
                      ),
                    SizedBox(
                      width: 170,
                      child: TextField(
                        decoration: const InputDecoration(hintText: 'Search values...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                        onChanged: (v) => setState(() {
                          _valSearch = v.trim();
                          _valPage = 1;
                        }),
                      ),
                    ),
                    SizedBox(
                      width: 120,
                      child: AppSearchableDropdown<String>(
                        value: _valStatusFilter,
                        label: 'Status',
                        items: const ['all', 'ACTIVE', 'INACTIVE'],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _valStatusFilter = v;
                              _valPage = 1;
                            });
                          }
                        },
                      ),
                    ),
                  ],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (pagedVals.isEmpty)
                        const Padding(padding: EdgeInsets.all(24), child: Text('No lookup values match this filter.'))
                      else
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            sortColumnIndex: _valSortColIdx,
                            sortAscending: _valSortOrder == 'ASC',
                            columns: [
                              DataColumn(label: const Text('Code'), onSort: (i, asc) => _onSortValues('code', i, asc)),
                              DataColumn(label: const Text('Label'), onSort: (i, asc) => _onSortValues('label', i, asc)),
                              DataColumn(label: const Text('Order'), numeric: true, onSort: (i, asc) => _onSortValues('sort_order', i, asc)),
                              DataColumn(label: const Text('Status'), onSort: (i, asc) => _onSortValues('status', i, asc)),
                              const DataColumn(label: Text('Actions')),
                            ],
                            rows: pagedVals.map((v) => DataRow(cells: [
                              DataCell(Text('${v['code']}', style: GoogleFonts.jetBrainsMono(fontSize: 12, color: cs.primary, fontWeight: FontWeight.w700))),
                              DataCell(Text('${v['label']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                              DataCell(Text('${v['sort_order'] ?? 10}')),
                              DataCell(PlatformStatusBadge('${v['status'] ?? 'ACTIVE'}')),
                              DataCell(Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openValueDialog('${selectedKey!['key_code']}', v)),
                                  IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)), onPressed: () => _deleteValue(v)),
                                ],
                              )),
                            ])).toList(),
                          ),
                        ),
                      PlatformPaginationBar(
                        total: allVals.length,
                        page: _valPage,
                        pageSize: _valPageSize,
                        onPageChanged: (p) => setState(() => _valPage = p),
                        onPageSizeChanged: (ps) => setState(() {
                          _valPageSize = ps;
                          _valPage = 1;
                        }),
                      ),
                    ],
                  ),
                );

                if (wide) {
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 4, child: keysPane), const SizedBox(width: 16), Expanded(flex: 7, child: SingleChildScrollView(child: valuesPane))]);
                }
                return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [keysPane, const SizedBox(height: 16), valuesPane]));
              }),
            ),
        ],
      ),
    );
  }
}
