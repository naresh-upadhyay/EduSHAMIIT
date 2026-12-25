import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformCalendarScreen extends ConsumerStatefulWidget {
  const PlatformCalendarScreen({super.key});

  @override
  ConsumerState<PlatformCalendarScreen> createState() => _PlatformCalendarScreenState();
}

class _PlatformCalendarScreenState extends ConsumerState<PlatformCalendarScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _events = [];
  String _search = '';
  String _typeFilter = 'all';
  int _page = 1;
  int _pageSize = 12;
  String _sortBy = 'start_at';
  String _sortDir = 'ASC';

  int? get _sortColIdx => switch (_sortBy) {
        'title' => 0,
        'event_type' => 1,
        'start_at' => 2,
        'institute_name' => 3,
        'status' => 4,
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
        if (_typeFilter != 'all') 'event_type=$_typeFilter',
        'sort_by=$_sortBy',
        'sort_dir=$_sortDir',
      ].join('&');
      final res = await ApiService().get('/platform/calendar${q.isEmpty ? '' : '?$q'}', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final raw = (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (mounted) {
          setState(() {
            _events = raw;
            _page = 1;
            _loading = false;
          });
        }
      } else {
        throw Exception(res['detail'] ?? 'Failed to load calendar events');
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
    final typeOpts = lookups.valuesFor('CALENDAR_EVENT_TYPE').map((e) => '${e['code']}').toList();
    if (typeOpts.isEmpty) typeOpts.addAll(['operations', 'maintenance', 'institute_onboarding', 'billing_review', 'compliance_audit']);

    final now = DateTime.now().toUtc();
    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    final locCtrl = TextEditingController(text: existing?['location']?.toString() ?? 'Virtual / HQ');
    final meetCtrl = TextEditingController(text: existing?['meeting_url']?.toString() ?? '');
    final startCtrl = TextEditingController(text: existing?['start_at']?.toString() ?? now.add(const Duration(hours: 1)).toIso8601String());
    final endCtrl = TextEditingController(text: existing?['end_at']?.toString() ?? now.add(const Duration(hours: 2)).toIso8601String());
    String evType = existing?['event_type']?.toString() ?? typeOpts.first;
    String status = existing?['status']?.toString() ?? 'scheduled';
    if (!typeOpts.contains(evType)) typeOpts.add(evType);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
          title: Text(existing == null ? 'Schedule Operations Event' : 'Edit Event'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Event Title *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: evType,
                          labelText: 'Event Type',
                          items: typeOpts,
                          onChanged: (v) {
                            if (v != null) setS(() => evType = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: status,
                          labelText: 'Status',
                          items: (() {
                            final opts = ref
                                .read(platformLookupsProvider)
                                .optionsFor('CALENDAR_EVENT_STATUS')
                                .map((e) => e.code)
                                .toList();
                            return opts.isNotEmpty
                                ? opts
                                : const ['scheduled', 'in_progress', 'completed', 'cancelled'];
                          })(),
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
                      Expanded(child: TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'Start (ISO UTC) *'))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'End (ISO UTC) *'))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'Location'))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: meetCtrl, decoration: const InputDecoration(labelText: 'Meeting Link'))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Agenda & Notes')),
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
                    'event_type': evType,
                    'status': status,
                    'start_at': startCtrl.text.trim(),
                    'end_at': endCtrl.text.trim(),
                    'location': locCtrl.text.trim(),
                    'meeting_url': meetCtrl.text.trim(),
                    'color_hex': '#10B981',
                  };
                  if (existing == null) {
                    await ApiService().post('/platform/calendar', body);
                  } else {
                    await ApiService().put('/platform/calendar/${existing['id']}', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Save Event'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (mounted) showPlatformToast(context, 'Calendar event saved.');
      _load();
    }
  }

  Future<void> _deleteEvent(Map<String, dynamic> ev) async {
    final yes = await showPlatformConfirmDialog(
      context,
      title: 'Delete "${ev['title']}"?',
      message: 'Remove this event from the Platform Operations Calendar?',
      confirmLabel: 'Delete',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!yes) return;
    try {
      await ApiService().delete('/platform/calendar/${ev['id']}');
      if (mounted) showPlatformToast(context, 'Event deleted.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lookups = ref.watch(platformLookupsProvider);
    final typeOpts = ['all', ...lookups.valuesFor('CALENDAR_EVENT_TYPE').map((e) => '${e['code']}')];
    if (typeOpts.length == 1) typeOpts.addAll(['operations', 'maintenance', 'institute_onboarding', 'billing_review', 'compliance_audit']);

    final start = ((_page - 1) * _pageSize).clamp(0, _events.length);
    final end = (start + _pageSize).clamp(0, _events.length);
    final paged = _events.sublist(start, end);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'SaaS Operations Schedule',
            title: 'Platform Calendar & Maintenance Windows',
            subtitle: 'Coordinate tenant onboarding sessions, planned maintenance windows, compliance reviews, and executive check-ins.',
            icon: Icons.calendar_month_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openDialog(),
                icon: Icons.event_available_rounded,
                label: 'Schedule Event',
              ),
            ],
          ),
          const SizedBox(height: 16),
          PlatformSectionCard(
            title: 'Scheduled Platform Events (${_events.length})',
            trailing: [
              SizedBox(
                width: 210,
                child: TextField(
                  decoration: const InputDecoration(hintText: 'Search event title...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                  onSubmitted: (v) {
                    setState(() => _search = v.trim());
                    _load();
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: AppSearchableDropdown<String>(
                  value: _typeFilter,
                  label: 'Event Type',
                  items: typeOpts,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _typeFilter = v);
                      _load();
                    }
                  },
                ),
              ),
            ],
            child: _loading && _events.isEmpty
                ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                : _error != null && _events.isEmpty
                    ? PlatformErrorState(message: _error!, onRetry: _load)
                    : paged.isEmpty
                        ? PlatformEmptyState(
                            title: 'No Platform Events Scheduled',
                            subtitle: 'Schedule maintenance windows or onboarding calls to keep the platform team aligned.',
                            icon: Icons.event_busy_outlined,
                            action: PlatformPageHeader.primaryButton(onPressed: () => _openDialog(), icon: Icons.add, label: 'Schedule Event'),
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
                                    DataColumn(label: const Text('Event'), onSort: (_, asc) => _onSort('title', asc)),
                                    DataColumn(label: const Text('Category'), onSort: (_, asc) => _onSort('event_type', asc)),
                                    DataColumn(label: const Text('Start (UTC)'), onSort: (_, asc) => _onSort('start_at', asc)),
                                    DataColumn(label: const Text('Location / Scope'), onSort: (_, asc) => _onSort('institute_name', asc)),
                                    DataColumn(label: const Text('Status'), onSort: (_, asc) => _onSort('status', asc)),
                                    const DataColumn(label: Text('Actions')),
                                  ],
                                  rows: paged.map((ev) => DataRow(cells: [
                                    DataCell(Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text('${ev['title']}', style: TextStyle(fontWeight: FontWeight.w700, color: cs.primary)),
                                        if ((ev['description'] ?? '').toString().isNotEmpty)
                                          Text('${ev['description']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                                      ],
                                    )),
                                    DataCell(Text('${ev['event_type']}')),
                                    DataCell(Text('${ev['start_at']}'.replaceFirst('T', ' ').substring(0, ('${ev['start_at']}'.length).clamp(0, 16)), style: GoogleFonts.jetBrainsMono(fontSize: 11.5))),
                                    DataCell(Text('${ev['institute_name'] ?? ev['location'] ?? 'Platform'}')),
                                    DataCell(PlatformStatusBadge('${ev['status'] ?? 'scheduled'}')),
                                    DataCell(Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openDialog(ev)),
                                        IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFEF4444)), onPressed: () => _deleteEvent(ev)),
                                      ],
                                    )),
                                  ])).toList(),
                                ),
                              ),
                              PlatformPaginationBar(
                                total: _events.length,
                                page: _page,
                                pageSize: _pageSize,
                                onPageChanged: (p) => setState(() => _page = p),
                                onPageSizeChanged: (ps) => setState(() {
                                  _pageSize = ps;
                                  _page = 1;
                                }),
                              ),
                            ],
                          ),
          ),
        ],
      ),
    );
  }
}
