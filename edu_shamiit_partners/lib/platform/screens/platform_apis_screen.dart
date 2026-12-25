import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';


class PlatformApisScreen extends ConsumerStatefulWidget {
  const PlatformApisScreen({super.key});

  @override
  ConsumerState<PlatformApisScreen> createState() => _PlatformApisScreenState();
}

class _PlatformApisScreenState extends ConsumerState<PlatformApisScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  String _search = '';
  String _categoryFilter = 'all';
  String _statusFilter = 'all';
  int _page = 1;
  int _pageSize = 15;
  String _sortBy = 'api_name';
  String _sortDir = 'ASC';

  int? get _sortColIdx => switch (_sortBy) {
        'api_name' => 0,
        'path_prefix' => 1,
        'category' => 2,
        'version' => 3,
        'requests' => 4,
        'success_rate' => 5,
        'is_active' => 6,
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
        if (_categoryFilter != 'all') 'category=${Uri.encodeQueryComponent(_categoryFilter)}',
        if (_statusFilter != 'all') 'status=$_statusFilter',
        'page=$_page',
        'page_size=$_pageSize',
        'sort_by=$_sortBy',
        'sort_dir=$_sortDir',
      ].join('&');
      final res = await ApiService().get('/platform/api-gateway?$q', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        if (mounted) {
          setState(() {
            _data = Map<String, dynamic>.from(res['data'] as Map);
            _loading = false;
          });
        }
      } else {
        throw Exception(res['detail'] ?? 'Failed to load API gateway metrics');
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

  Future<void> _openUpsertDialog([Map<String, dynamic>? existing]) async {
    final prefixCtrl = TextEditingController(text: existing?['path_prefix']?.toString() ?? '/api/platform/');
    final nameCtrl = TextEditingController(text: existing?['api_name']?.toString() ?? '');
    final versionCtrl = TextEditingController(text: existing?['version']?.toString() ?? 'v1.0');
    final lookups = ref.read(platformLookupsProvider);
    final catItems = lookups.valuesFor('API_CATEGORY').map((e) => '${e['code']}').toList();
    if (catItems.isEmpty) catItems.addAll(['Platform', 'Authentication', 'Student', 'Academic', 'Finance', 'Communication']);
    String category = existing?['category']?.toString() ?? catItems.first;
    if (!catItems.contains(category)) catItems.add(category);
    bool isActive = existing?['is_active'] != false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text(existing == null ? 'Register API Gateway Route' : 'Configure API Route'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: prefixCtrl,
                    enabled: existing == null,
                    decoration: const InputDecoration(labelText: 'Path Prefix *', hintText: '/api/platform/institutes'),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'API Name *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: category,
                          labelText: 'Category',
                          items: catItems,
                          onChanged: (v) {
                            if (v != null) setS(() => category = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: versionCtrl, decoration: const InputDecoration(labelText: 'Version'))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppGradientSwitchListTile(
                    title: const Text('Gateway Route Enabled'),
                    value: isActive,
                    onChanged: (v) => setS(() => isActive = v),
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
                  await ApiService().post('/platform/api-gateway/configs', {
                    'path_prefix': prefixCtrl.text.trim(),
                    'api_name': nameCtrl.text.trim(),
                    'category': category,
                    'version': versionCtrl.text.trim(),
                    'is_active': isActive,
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: const Text('Save Configuration'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      if (mounted) showPlatformToast(context, 'API Gateway configuration updated.');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lookups = ref.watch(platformLookupsProvider);
    final metrics = Map<String, dynamic>.from(_data['metrics'] as Map? ?? {});
    final items = (_data['items'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final total = (_data['total'] as int?) ?? items.length;
    final daily = (_data['daily_traffic'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final catBreakdown = (_data['category_breakdown'] as List<dynamic>? ?? []).whereType<Map>().toList();

    final catOpts = ['all', ...lookups.valuesFor('API_CATEGORY').map((e) => '${e['code']}')];
    if (catOpts.length == 1) catOpts.addAll(['Platform', 'Authentication', 'Student', 'Academic', 'Finance', 'Communication']);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'API Control Plane',
            title: 'SaaS API Gateway & Telemetry',
            subtitle: 'Live FastAPI endpoint discovery, rate limits, SLA success rates, and category distribution.',
            icon: Icons.api_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openUpsertDialog(),
                icon: Icons.add_link_rounded,
                label: 'Register API Route',
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loading && _data.isEmpty)
            const Center(child: Padding(padding: EdgeInsets.all(48), child: CircularProgressIndicator()))
          else if (_error != null && _data.isEmpty)
            PlatformErrorState(message: _error!, onRetry: _load)
          else ...[
            LayoutBuilder(builder: (ctx, c) {
              final cols = c.maxWidth >= 1150 ? 5 : (c.maxWidth >= 700 ? 3 : 1);
              final w = (c.maxWidth - (cols - 1) * 14) / cols;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Cataloged APIs', value: '${metrics['total_apis'] ?? total}', icon: Icons.hub_outlined, color: cs.primary)),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Total Requests', value: '${metrics['total_requests'] ?? 0}', icon: Icons.swap_vert_rounded, color: const Color(0xFF0284C7))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Success Rate', value: '${metrics['success_rate'] ?? 99.6}%', icon: Icons.verified_user_outlined, color: const Color(0xFF10B981))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Avg Response', value: '${metrics['avg_response_ms'] ?? 45}ms', icon: Icons.speed_rounded, color: const Color(0xFFF59E0B))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Rate Limit Hits', value: '${metrics['rate_limit_hits'] ?? 0}', icon: Icons.shield_outlined, color: const Color(0xFFEF4444))),
                ],
              );
            }),
            const SizedBox(height: 16),
            LayoutBuilder(builder: (ctx, c) {
              final twoCol = c.maxWidth >= 960;
              final trafficCard = PlatformSectionCard(
                title: '7-Day API Traffic Overview',
                subtitle: 'Total vs Successful vs Failed requests',
                child: SizedBox(
                  height: 220,
                  child: daily.isEmpty
                      ? const Center(child: Text('No daily API metrics recorded yet'))
                      : LineChart(
                          LineChartData(
                            gridData: const FlGridData(show: true),
                            titlesData: FlTitlesData(
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  interval: 1,
                                  reservedSize: 26,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.toInt();
                                    if ((v - idx).abs() > 0.01 || idx < 0 || idx >= daily.length) return const SizedBox.shrink();
                                    return Text('${daily[idx]['label']}', style: const TextStyle(fontSize: 10));
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            lineBarsData: [
                              LineChartBarData(
                                spots: [for (int i = 0; i < daily.length; i++) FlSpot(i.toDouble(), ((daily[i]['requests'] as num?) ?? 0).toDouble())],
                                isCurved: true,
                                color: cs.primary,
                                barWidth: 3,
                              ),
                              LineChartBarData(
                                spots: [for (int i = 0; i < daily.length; i++) FlSpot(i.toDouble(), ((daily[i]['successful'] as num?) ?? 0).toDouble())],
                                isCurved: true,
                                color: const Color(0xFF0284C7),
                                barWidth: 2,
                              ),
                              LineChartBarData(
                                spots: [for (int i = 0; i < daily.length; i++) FlSpot(i.toDouble(), ((daily[i]['failed'] as num?) ?? 0).toDouble())],
                                isCurved: true,
                                color: const Color(0xFFEF4444),
                                barWidth: 2,
                              ),
                            ],
                          ),
                        ),
                ),
              );
              final catCard = PlatformSectionCard(
                title: 'API Domains Breakdown',
                child: Column(
                  children: catBreakdown.map((cb) => ListTile(
                    dense: true,
                    leading: CircleAvatar(radius: 13, backgroundColor: cs.primary.withValues(alpha: 0.14), child: Icon(Icons.layers_outlined, size: 14, color: cs.primary)),
                    title: Text('${cb['category']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    trailing: Text('${cb['count']} endpoints • ${cb['requests']} reqs', style: GoogleFonts.jetBrainsMono(fontSize: 11.5)),
                  )).toList(),
                ),
              );
              if (twoCol) {
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 3, child: trafficCard), const SizedBox(width: 16), Expanded(flex: 2, child: catCard)]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [trafficCard, const SizedBox(height: 16), catCard]);
            }),
            const SizedBox(height: 16),
            PlatformSectionCard(
              title: 'Registered API Routes ($total)',
              trailing: [
                SizedBox(
                  width: 210,
                  child: TextField(
                    decoration: const InputDecoration(hintText: 'Search route or path...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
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
                    value: _categoryFilter,
                    label: 'Category',
                    items: catOpts,
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _categoryFilter = v;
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
                    items: (() {
                      final opts = ref
                          .watch(platformLookupsProvider)
                          .optionsFor('API_STATUS')
                          .map((e) => e.code)
                          .toList();
                      return ['all', ...(opts.isNotEmpty ? opts : const ['active', 'disabled'])];
                    })(),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ResizableDataTable(
                      sortColumnIndex: _sortColIdx,
                      sortAscending: _sortDir == 'ASC',
                      columns: [
                        DataColumn(label: const Text('API Name'), onSort: (_, asc) => _onSort('api_name', asc)),
                        DataColumn(label: const Text('Path Prefix'), onSort: (_, asc) => _onSort('path_prefix', asc)),
                        DataColumn(label: const Text('Category'), onSort: (_, asc) => _onSort('category', asc)),
                        DataColumn(label: const Text('Version'), onSort: (_, asc) => _onSort('version', asc)),
                        DataColumn(label: const Text('Requests'), numeric: true, onSort: (_, asc) => _onSort('requests', asc)),
                        DataColumn(label: const Text('Success'), numeric: true, onSort: (_, asc) => _onSort('success_rate', asc)),
                        DataColumn(label: const Text('Status'), onSort: (_, asc) => _onSort('is_active', asc)),
                        const DataColumn(label: Text('Actions')),
                      ],
                      rows: items.map((it) {
                        final active = it['is_active'] == true;
                        return DataRow(cells: [
                          DataCell(Text('${it['api_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text('${it['path_prefix']}', style: GoogleFonts.jetBrainsMono(fontSize: 11.5, color: cs.primary))),
                          DataCell(Text('${it['category']}')),
                          DataCell(Text('${it['version'] ?? 'v1.0'}')),
                          DataCell(Text('${it['requests'] ?? 0}')),
                          DataCell(Text('${it['success_rate'] ?? 100}%')),
                          DataCell(PlatformStatusBadge(active ? 'active' : 'disabled')),
                          DataCell(IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: () => _openUpsertDialog(Map<String, dynamic>.from(it)),
                          )),
                        ]);
                      }).toList(),
                    ),
                  ),
                  PlatformPaginationBar(
                    total: total,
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
        ],
      ),
    );
  }
}
