import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


class PlatformDashboardScreen extends ConsumerStatefulWidget {
  const PlatformDashboardScreen({super.key});

  @override
  ConsumerState<PlatformDashboardScreen> createState() => _PlatformDashboardScreenState();
}

class _PlatformDashboardScreenState extends ConsumerState<PlatformDashboardScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  int _days = 30;
  String _sortBy = 'students';
  String _sortOrder = 'DESC';
  int? _sortColumnIndex = 4;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _onSortInstitutes(String col, int colIdx, bool asc) {
    setState(() {
      if (_sortBy == col) {
        _sortOrder = _sortOrder == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _sortBy = col;
        _sortOrder = asc ? 'ASC' : 'DESC';
      }
      _sortColumnIndex = colIdx;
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
        '/platform/dashboard',
        query: {'days': _days, 'sort_by': _sortBy, 'sort_order': _sortOrder},
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map) {
        setState(() {
          _data = Map<String, dynamic>.from(res['data'] as Map);
          _loading = false;
        });
      } else {
        setState(() {
          _error = (res['detail'] ?? 'Failed to load platform dashboard').toString();
          _loading = false;
        });
      }
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final kpis = Map<String, dynamic>.from(_data['kpis'] as Map? ?? {});
    final growthChart = (_data['growth_chart'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final revenueChart = (_data['revenue_chart'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final subBreakdown = (_data['subscription_breakdown'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final instituteComparison = (_data['institute_comparison'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final recentRegs = (_data['recent_registrations'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final recentActivity = (_data['recent_activity'] as List<dynamic>? ?? []).whereType<Map>().toList();
    final health = (_data['system_health'] as List<dynamic>? ?? []).whereType<Map>().toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'SaaS Command Center',
            title: 'Platform Owner Dashboard',
            subtitle: 'Live cross-tenant metrics, recurring revenue, subscription health, and operational telemetry.',
            icon: Icons.space_dashboard_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              SizedBox(
                width: 170,
                child: AppSearchableDropdown<int>(
                  value: _days,
                  items: const [7, 30, 90, 365],
                  itemLabel: (d) => d == 365 ? 'Last 12 Months' : 'Last $d Days',
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _days = v);
                      _load();
                    }
                  },
                ),
              ),
              ShamiitRouteLink(
                route: '/platform/institutes/register',
                onTapOverride: () => context.go('/platform/institutes/register'),
                child: PlatformPageHeader.primaryButton(
                  onPressed: () => context.go('/platform/institutes/register'),
                  icon: Icons.add_business_rounded,
                  label: 'Register Institute',
                ),
              ),
              ShamiitRouteLink(
                route: '/platform/support-sessions',
                onTapOverride: () => context.go('/platform/support-sessions'),
                child: PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: () => context.go('/platform/support-sessions'),
                  icon: Icons.admin_panel_settings_outlined,
                  label: 'Support Access',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (_loading && _data.isEmpty)
            const Center(child: Padding(padding: EdgeInsets.all(48), child: CircularProgressIndicator()))
          else if (_error != null && _data.isEmpty)
            PlatformErrorState(message: _error!, onRetry: _load)
          else ...[
            // Primary SaaS KPI Grid
            LayoutBuilder(builder: (ctx, c) {
              final cols = c.maxWidth >= 1200 ? 4 : (c.maxWidth >= 700 ? 2 : 1);
              final w = (c.maxWidth - (cols - 1) * 14) / cols;
              final cards = [
                PlatformKpiCard(
                  label: 'Registered Institutes',
                  value: '${kpis['total_institutes'] ?? 0}',
                  sublabel: '${kpis['active_institutes'] ?? 0} active • ${kpis['trial_institutes'] ?? 0} trial • ${kpis['suspended_institutes'] ?? 0} suspended',
                  icon: Icons.apartment_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                PlatformKpiCard(
                  label: 'Monthly Recurring Revenue',
                  value: formatInr(kpis['mrr'] as num?),
                  sublabel: 'ARR: ${formatInr(kpis['arr'] as num?)} • ${kpis['active_subscriptions'] ?? 0} active subs',
                  icon: Icons.currency_rupee_rounded,
                  color: const Color(0xFF10B981),
                ),
                PlatformKpiCard(
                  label: 'Ecosystem Users',
                  value: '${kpis['total_students'] ?? 0} Students',
                  sublabel: '${kpis['total_teachers'] ?? 0} teachers • ${kpis['total_parents'] ?? 0} parents',
                  icon: Icons.groups_rounded,
                  color: const Color(0xFF06B6D4),
                ),
                PlatformKpiCard(
                  label: 'Expiring & Payment Alerts',
                  value: '${kpis['expiring_subscriptions'] ?? 0} Expiring',
                  sublabel: '${kpis['pending_payments_count'] ?? 0} pending • ${kpis['failed_payments_count'] ?? 0} failed payments',
                  icon: Icons.warning_amber_rounded,
                  color: const Color(0xFFF59E0B),
                ),
                PlatformKpiCard(
                  label: 'Inactive / Grace Institutes',
                  value: '${(kpis['inactive_institutes'] ?? 0) + (kpis['grace_institutes'] ?? 0)}',
                  sublabel: '${kpis['grace_institutes'] ?? 0} in grace • ${kpis['inactive_institutes'] ?? 0} inactive',
                  icon: Icons.pause_circle_outline_rounded,
                  color: const Color(0xFF8B5CF6),
                ),
                PlatformKpiCard(
                  label: 'Storage Utilization',
                  value: '${kpis['storage_used_mb'] ?? 0} MB',
                  sublabel: '${kpis['storage_utilization_pct'] ?? 0}% of ${kpis['storage_quota_mb'] ?? 0} MB quota',
                  icon: Icons.cloud_queue_rounded,
                  color: const Color(0xFF3B82F6),
                ),
                PlatformKpiCard(
                  label: 'API Calls ($_days d)',
                  value: '${kpis['api_calls_period'] ?? 0}',
                  sublabel: '${kpis['api_errors_period'] ?? 0} 5xx responses',
                  icon: Icons.api_rounded,
                  color: const Color(0xFFEC4899),
                ),
                PlatformKpiCard(
                  label: 'Support & Tickets',
                  value: '${kpis['open_tickets'] ?? 0} Open Tickets',
                  sublabel: '${kpis['active_support_sessions'] ?? 0} active support sessions',
                  icon: Icons.support_agent_rounded,
                  color: const Color(0xFF14B8A6),
                ),
              ];
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: cards.map((card) => SizedBox(width: w, child: card)).toList(),
              );
            }),
            const SizedBox(height: 18),

            // Charts Row: Institute Growth & Revenue Trend
            LayoutBuilder(builder: (ctx, c) {
              final twoCol = c.maxWidth >= 980;
              final child1 = PlatformSectionCard(
                title: 'Tenant & Student Growth (6 Months)',
                subtitle: 'Cumulative institute registrations across the SaaS network',
                child: SizedBox(
                  height: 220,
                  child: growthChart.isEmpty
                      ? const Center(child: Text('No growth data yet'))
                      : LineChart(
                          LineChartData(
                            gridData: const FlGridData(show: true),
                            titlesData: FlTitlesData(
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 44,
                                  getTitlesWidget: (v, meta) => SideTitleWidget(
                                    axisSide: meta.axisSide,
                                    space: 6,
                                    child: Text(
                                      meta.formattedValue,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: const TextStyle(fontSize: 10),
                                    ),
                                  ),
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  interval: 1,
                                  reservedSize: 28,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.toInt();
                                    if ((v - idx).abs() > 0.01 || idx < 0 || idx >= growthChart.length) return const SizedBox.shrink();
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text('${growthChart[idx]['month']}', style: const TextStyle(fontSize: 10)),
                                    );
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            lineBarsData: [
                              LineChartBarData(
                                spots: [
                                  for (int i = 0; i < growthChart.length; i++)
                                    FlSpot(i.toDouble(), ((growthChart[i]['institutes'] as num?) ?? 0).toDouble()),
                                ],
                                isCurved: true,
                                color: Theme.of(context).colorScheme.primary,
                                barWidth: 3,
                                dotData: const FlDotData(show: true),
                              ),
                            ],
                          ),
                        ),
                ),
              );

              final child2 = PlatformSectionCard(
                title: 'Revenue vs Invoiced Trend (6 Months)',
                subtitle: 'Verified subscription payments captured vs billed',
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: SizedBox(
                    height: 220,
                    child: revenueChart.isEmpty
                        ? const Center(child: Text('No billing history yet'))
                        : BarChart(
                            BarChartData(
                              gridData: const FlGridData(show: true),
                              titlesData: FlTitlesData(
                                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                leftTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    reservedSize: 52,
                                    getTitlesWidget: (v, meta) => SideTitleWidget(
                                      axisSide: meta.axisSide,
                                      space: 6,
                                      child: Text(
                                        meta.formattedValue,
                                        maxLines: 1,
                                        softWrap: false,
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                    ),
                                  ),
                                ),
                                bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    interval: 1,
                                    reservedSize: 28,
                                    getTitlesWidget: (v, _) {
                                      final idx = v.toInt();
                                      if ((v - idx).abs() > 0.01 || idx < 0 || idx >= revenueChart.length) return const SizedBox.shrink();
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Text('${revenueChart[idx]['month']}', style: const TextStyle(fontSize: 10)),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              borderData: FlBorderData(show: false),
                              barGroups: [
                                for (int i = 0; i < revenueChart.length; i++)
                                  BarChartGroupData(
                                    x: i,
                                    barRods: [
                                      BarChartRodData(
                                        toY: ((revenueChart[i]['revenue'] as num?) ?? 0).toDouble(),
                                        color: const Color(0xFF10B981),
                                        width: 14,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      BarChartRodData(
                                        toY: ((revenueChart[i]['invoiced'] as num?) ?? 0).toDouble(),
                                        color: const Color(0xFF3B82F6),
                                        width: 14,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                  ),
                ),
              );

              if (!twoCol) {
                return Column(children: [child1, const SizedBox(height: 16), child2]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: child1),
                  const SizedBox(width: 16),
                  Expanded(child: child2),
                ],
              );
            }),
            const SizedBox(height: 18),

            // Subscription Breakdown + System Health + Recent Registrations
            LayoutBuilder(builder: (ctx, c) {
              final twoCol = c.maxWidth >= 980;
              final left = PlatformSectionCard(
                title: 'Recent Institute Registrations',
                trailing: [
                  ShamiitRouteLink(
                    route: '/platform/institutes',
                    onTapOverride: () => context.go('/platform/institutes'),
                    child: TextButton(
                      onPressed: () => context.go('/platform/institutes'),
                      child: const Text('View All'),
                    ),
                  ),
                ],
                child: Column(
                  children: recentRegs.isEmpty
                      ? [const Text('No institute registrations recorded')]
                      : recentRegs.map((s) {
                          final route = '/platform/institutes/${s['id']}';
                          return ShamiitRouteLink(
                            route: route,
                            onTapOverride: () => context.go(route),
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const CircleAvatar(child: Icon(Icons.school_outlined, size: 18)),
                              title: Text('${s['name']}', style: GoogleFonts.dmSans(fontWeight: FontWeight.w600)),
                              subtitle: Text('${s['institute_code'] ?? ''} • ${s['students_count'] ?? 0} students • ${s['owner_email'] ?? ''}'),
                              trailing: PlatformStatusBadge('${s['subscription_status'] ?? 'active'}'),
                              onTap: () => context.go(route),
                            ),
                          );
                        }).toList(),
                ),
              );

              final right = Column(
                children: [
                  PlatformSectionCard(
                    title: 'Subscription Tier Distribution',
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: subBreakdown.map((b) {
                        return Chip(
                          label: Text('${b['plan_name']}: ${b['count']} (${b['active_count']} active)'),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  PlatformSectionCard(
                    title: 'System Health & Services',
                    child: health.isEmpty
                        ? const Text('All core services operational')
                        : Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: health.map((h) {
                              return Chip(
                                avatar: Icon(
                                  Icons.circle,
                                  size: 10,
                                  color: '${h['status']}'.toLowerCase() == 'healthy'
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B),
                                ),
                                label: Text('${h['service_name']} (${h['uptime_percent'] ?? 99.9}%)'),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );

              if (!twoCol) return Column(children: [left, const SizedBox(height: 16), right]);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: left), const SizedBox(width: 16), Expanded(child: right)],
              );
            }),
            const SizedBox(height: 18),

            // Institute Comparison + Recent Platform Activity
            PlatformSectionCard(
              title: 'Top Institutes Comparison',
              subtitle: 'Real student, teacher, parent, and storage distribution (aggregate counts only)',
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ResizableDataTable(
                  showCheckboxColumn: false,
                  sortColumnIndex: _sortColumnIndex,
                  sortAscending: _sortOrder == 'ASC',
                  columns: [
                    DataColumn(label: const Text('Institute'), onSort: (i, asc) => _onSortInstitutes('name', i, asc)),
                    DataColumn(label: const Text('Code'), onSort: (i, asc) => _onSortInstitutes('institute_code', i, asc)),
                    DataColumn(label: const Text('Status'), onSort: (i, asc) => _onSortInstitutes('subscription_status', i, asc)),
                    DataColumn(label: const Text('Plan'), onSort: (i, asc) => _onSortInstitutes('subscription_tier', i, asc)),
                    DataColumn(label: const Text('Students'), numeric: true, onSort: (i, asc) => _onSortInstitutes('students', i, asc)),
                    DataColumn(label: const Text('Teachers'), numeric: true, onSort: (i, asc) => _onSortInstitutes('teachers', i, asc)),
                    DataColumn(label: const Text('Parents'), numeric: true, onSort: (i, asc) => _onSortInstitutes('parents', i, asc)),
                    DataColumn(label: const Text('Storage (MB)'), numeric: true, onSort: (i, asc) => _onSortInstitutes('storage_mb', i, asc)),
                  ],
                  rows: instituteComparison.map((s) {
                    return DataRow(
                      onSelectChanged: (_) => context.go('/platform/institutes/${s['id']}'),
                      cells: [
                        DataCell(Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(Text('${s['institute_code'] ?? '-'}')),
                        DataCell(PlatformStatusBadge('${s['subscription_status'] ?? 'active'}')),
                        DataCell(Text('${s['subscription_tier'] ?? '-'}'.toUpperCase())),
                        DataCell(Text('${s['students'] ?? 0}')),
                        DataCell(Text('${s['teachers'] ?? 0}')),
                        DataCell(Text('${s['parents'] ?? 0}')),
                        DataCell(Text('${s['storage_mb'] ?? 0}')),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: 18),
            PlatformSectionCard(
              title: 'Recent Platform Activity Timeline',
              trailing: [
                ShamiitRouteLink(
                  route: '/platform/audit-logs',
                  onTapOverride: () => context.go('/platform/audit-logs'),
                  child: TextButton(onPressed: () => context.go('/platform/audit-logs'), child: const Text('Full Audit Logs')),
                ),
              ],
              child: recentActivity.isEmpty
                  ? const Text('No platform audit events recorded yet.')
                  : Column(
                      children: recentActivity.map((a) {
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: PlatformStatusBadge('${a['status'] ?? 'success'}'),
                          title: Text('${a['action']} • ${a['resource']}', style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, fontSize: 13)),
                          subtitle: Text('${a['actor_email'] ?? 'System'} • ${a['created_at'] ?? ''}'),
                        );
                      }).toList(),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
