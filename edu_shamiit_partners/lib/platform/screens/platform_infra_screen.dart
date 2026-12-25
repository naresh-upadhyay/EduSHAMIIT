import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


class PlatformInfraScreen extends ConsumerStatefulWidget {
  const PlatformInfraScreen({super.key});

  @override
  ConsumerState<PlatformInfraScreen> createState() => _PlatformInfraScreenState();
}

class _PlatformInfraScreenState extends ConsumerState<PlatformInfraScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  String _search = '';
  String _statusFilter = 'all';
  int _instPage = 1;
  int _instPageSize = 10;
  String _instSortBy = 'requests_24h';
  String _instSortDir = 'DESC';

  int? get _instSortColIdx => switch (_instSortBy) {
        'name' => 0,
        'status' => 1,
        'uptime' => 2,
        'response_ms' => 3,
        'storage_mb' => 4,
        _ => null,
      };

  void _onSortInst(String sortKey, bool asc) {
    setState(() {
      if (_instSortBy == sortKey) {
        _instSortDir = _instSortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _instSortBy = sortKey;
        _instSortDir = asc ? 'ASC' : 'DESC';
      }
      _instPage = 1;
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
      final params = <String>[
        'inst_sort_by=$_instSortBy',
        'inst_sort_dir=$_instSortDir',
      ];
      if (_search.isNotEmpty) params.add('search=${Uri.encodeQueryComponent(_search)}');
      if (_statusFilter != 'all') params.add('status=$_statusFilter');
      final q = params.isEmpty ? '' : '?${params.join('&')}';
      final res = await ApiService().get('/platform/infra$q', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        if (mounted) {
          setState(() {
            _data = Map<String, dynamic>.from(res['data'] as Map);
            _loading = false;
            _instPage = 1;
          });
        }
      } else {
        throw Exception(res['detail'] ?? 'Failed to load infrastructure telemetry');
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

  Future<void> _ackAlert(String id) async {
    try {
      await ApiService().post('/platform/infra/alerts/$id/ack', {});
      if (mounted) showPlatformToast(context, 'Alert acknowledged.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Widget _gaugeCard(String title, double pct, IconData icon, Color accent) {
    final safePct = pct.clamp(0.0, 100.0);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 54,
            height: 54,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: safePct / 100.0,
                  strokeWidth: 6,
                  backgroundColor: accent.withValues(alpha: 0.14),
                  valueColor: AlwaysStoppedAnimation<Color>(safePct > 85 ? const Color(0xFFEF4444) : accent),
                ),
                Text('${safePct.toStringAsFixed(0)}%', style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 15, color: accent),
                    const SizedBox(width: 6),
                    Text(title, style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 13)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(safePct > 85 ? 'High Load' : 'Nominal', style: TextStyle(fontSize: 11, color: safePct > 85 ? const Color(0xFFEF4444) : accent, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final metrics = Map<String, dynamic>.from(_data['metrics'] as Map? ?? {});
    final gauges = Map<String, dynamic>.from(_data['gauges'] as Map? ?? {});
    final services = (_data['services'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final alerts = (_data['alerts'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final institutions = (_data['institutions'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final chartData = (_data['chart_data'] as List<dynamic>? ?? []).whereType<Map>().toList();

    final instStart = ((_instPage - 1) * _instPageSize).clamp(0, institutions.length);
    final instEnd = (instStart + _instPageSize).clamp(0, institutions.length);
    final pagedInsts = institutions.sublist(instStart, instEnd);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'Infrastructure Telemetry',
            title: 'SaaS Infrastructure Monitor',
            subtitle: 'Live host utilization (psutil), service health, active institute alerts, and multi-tenant node uptime.',
            icon: Icons.monitor_heart_rounded,
            isLoading: _loading,
            onRefresh: _load,
          ),
          const SizedBox(height: 16),
          if (_loading && _data.isEmpty)
            const Center(child: Padding(padding: EdgeInsets.all(48), child: CircularProgressIndicator()))
          else if (_error != null && _data.isEmpty)
            PlatformErrorState(message: _error!, onRetry: _load)
          else ...[
            LayoutBuilder(builder: (ctx, c) {
              final cols = c.maxWidth >= 1100 ? 4 : (c.maxWidth >= 650 ? 2 : 1);
              final w = (c.maxWidth - (cols - 1) * 14) / cols;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Monitored Institutes', value: '${metrics['total_institutions'] ?? institutions.length}', icon: Icons.apartment_rounded, color: cs.primary)),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Healthy Services', value: '${metrics['healthy_servers'] ?? services.length}', icon: Icons.dns_rounded, color: const Color(0xFF10B981))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Uptime SLA', value: '${metrics['uptime_pct'] ?? 99.99}%', icon: Icons.verified_rounded, color: const Color(0xFF0284C7))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Active Alerts', value: '${metrics['active_alerts'] ?? alerts.length}', icon: Icons.notifications_active_rounded, color: alerts.isEmpty ? const Color(0xFF10B981) : const Color(0xFFF59E0B))),
                ],
              );
            }),
            const SizedBox(height: 16),
            LayoutBuilder(builder: (ctx, c) {
              final twoCol = c.maxWidth >= 960;
              final gaugesCard = PlatformSectionCard(
                title: 'Real-Time Host Resource Utilization',
                subtitle: 'Sampled directly from the FastAPI cluster host via psutil',
                child: LayoutBuilder(builder: (cx, cc) {
                  final gw = cc.maxWidth >= 520 ? (cc.maxWidth - 12) / 2 : cc.maxWidth;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(width: gw, child: _gaugeCard('CPU Usage', ((gauges['cpu_usage'] as num?) ?? 0).toDouble(), Icons.memory, cs.primary)),
                      SizedBox(width: gw, child: _gaugeCard('Memory Usage', ((gauges['memory_usage'] as num?) ?? 0).toDouble(), Icons.storage, const Color(0xFF0284C7))),
                      SizedBox(width: gw, child: _gaugeCard('Disk Usage', ((gauges['disk_usage'] as num?) ?? 0).toDouble(), Icons.disc_full, const Color(0xFF8B5CF6))),
                      SizedBox(width: gw, child: _gaugeCard('Network I/O', ((gauges['network_io'] as num?) ?? 0).toDouble(), Icons.wifi_tethering, const Color(0xFFF59E0B))),
                    ],
                  );
                }),
              );
              final trafficChart = PlatformSectionCard(
                title: '7-Day Request & Latency Telemetry',
                subtitle: 'Daily cross-tenant API request volume',
                child: SizedBox(
                  height: 196,
                  child: chartData.isEmpty
                      ? const Center(child: Text('No daily telemetry records yet'))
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
                                  reservedSize: 24,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.toInt();
                                    if ((v - idx).abs() > 0.01 || idx < 0 || idx >= chartData.length) return const SizedBox.shrink();
                                    return Text('${chartData[idx]['date']}'.split('-').skip(1).join('/'), style: const TextStyle(fontSize: 10));
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            lineBarsData: [
                              LineChartBarData(
                                spots: [
                                  for (int i = 0; i < chartData.length; i++)
                                    FlSpot(i.toDouble(), ((chartData[i]['requests'] as num?) ?? 0).toDouble()),
                                ],
                                isCurved: true,
                                color: cs.primary,
                                barWidth: 3,
                                belowBarData: BarAreaData(show: true, color: cs.primary.withValues(alpha: 0.14)),
                              ),
                            ],
                          ),
                        ),
                ),
              );
              if (twoCol) {
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: gaugesCard), const SizedBox(width: 16), Expanded(child: trafficChart)]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [gaugesCard, const SizedBox(height: 16), trafficChart]);
            }),
            const SizedBox(height: 16),
            LayoutBuilder(builder: (ctx, c) {
              final twoCol = c.maxWidth >= 960;
              final servicesCard = PlatformSectionCard(
                title: 'Core Runtime Services (${services.length})',
                child: Column(
                  children: services.map((s) => ListTile(
                    dense: true,
                    leading: CircleAvatar(radius: 14, backgroundColor: cs.primary.withValues(alpha: 0.12), child: Icon(Icons.dns_outlined, size: 15, color: cs.primary)),
                    title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    subtitle: Text('Port ${s['port']} • Uptime ${s['uptime']} • Host ${s['host_server']}'),
                    trailing: PlatformStatusBadge('${s['status']}'),
                  )).toList(),
                ),
              );
              final alertsCard = PlatformSectionCard(
                title: 'Active Infrastructure Alerts (${alerts.length})',
                child: alerts.isEmpty
                    ? const Padding(padding: EdgeInsets.all(16), child: Text('No active infrastructure alerts across any tenant.'))
                    : Column(
                        children: alerts.map((a) => ListTile(
                          dense: true,
                          leading: PlatformStatusBadge('${a['severity']}'),
                          title: Text('${a['title']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          subtitle: Text('${a['institute_name'] ?? 'Platform Cluster'} • ${a['created_at']}'),
                          trailing: TextButton.icon(
                            onPressed: () => _ackAlert('${a['id']}'),
                            icon: const Icon(Icons.check_circle_outline, size: 16),
                            label: const Text('Ack'),
                          ),
                        )).toList(),
                      ),
              );
              if (twoCol) {
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: servicesCard), const SizedBox(width: 16), Expanded(child: alertsCard)]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [servicesCard, const SizedBox(height: 16), alertsCard]);
            }),
            const SizedBox(height: 16),
            PlatformSectionCard(
              title: 'Tenant Institutions Health (${institutions.length})',
              trailing: [
                SizedBox(
                  width: 210,
                  child: TextField(
                    decoration: const InputDecoration(hintText: 'Filter institution...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                    onSubmitted: (v) {
                      setState(() => _search = v.trim());
                      _load();
                    },
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: SystemLookupService.instance.cachedCodes(
                      'INSTITUTE_STATUS',
                      includeAll: true,
                      allValue: 'all',
                      platformMode: true,
                      fallback: const ['active', 'trial', 'suspended'],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _statusFilter = v);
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
                      sortColumnIndex: _instSortColIdx,
                      sortAscending: _instSortDir == 'ASC',
                      columns: [
                        DataColumn(label: const Text('Institution'), onSort: (_, asc) => _onSortInst('name', asc)),
                        DataColumn(label: const Text('Health'), onSort: (_, asc) => _onSortInst('status', asc)),
                        DataColumn(label: const Text('Uptime'), numeric: true, onSort: (_, asc) => _onSortInst('uptime', asc)),
                        DataColumn(label: const Text('Resp. Time'), numeric: true, onSort: (_, asc) => _onSortInst('response_ms', asc)),
                        DataColumn(label: const Text('Storage Used'), numeric: true, onSort: (_, asc) => _onSortInst('storage_mb', asc)),
                      ],
                      rows: pagedInsts.map((inst) => DataRow(cells: [
                        DataCell(Text('${inst['name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(PlatformStatusBadge('${inst['status'] ?? 'healthy'}')),
                        DataCell(Text('${inst['uptime'] ?? 99.95}%')),
                        DataCell(Text('${inst['response_ms'] ?? 120}ms')),
                        DataCell(Text('${inst['storage_mb'] ?? 0} MB')),
                      ])).toList(),
                    ),
                  ),
                  PlatformPaginationBar(
                    total: institutions.length,
                    page: _instPage,
                    pageSize: _instPageSize,
                    onPageChanged: (p) => setState(() => _instPage = p),
                    onPageSizeChanged: (ps) => setState(() {
                      _instPageSize = ps;
                      _instPage = 1;
                    }),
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
