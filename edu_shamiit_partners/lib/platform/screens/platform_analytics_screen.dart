import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';




class PlatformAnalyticsScreen extends ConsumerStatefulWidget {
  final String mode; // legacy alias: 'revenue' | 'usage'
  final int? initialTab;
  const PlatformAnalyticsScreen({
    super.key,
    this.mode = 'revenue',
    this.initialTab,
  });

  @override
  ConsumerState<PlatformAnalyticsScreen> createState() =>
      _PlatformAnalyticsScreenState();
}

class _PlatformAnalyticsScreenState
    extends ConsumerState<PlatformAnalyticsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  int _days = 90;
  String _chartMetric = 'mrr_run_rate';
  String _usageChartMetric = 'students';
  String _moduleCategory = 'all';
  int _touchedPieIndex = -1;

  int get _resolvedInitialTab =>
      (widget.initialTab ?? (widget.mode == 'usage' ? 1 : 0)).clamp(0, 3);

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 4,
      vsync: this,
      initialIndex: _resolvedInitialTab,
    );
    _chartMetric = widget.mode == 'usage' ? 'students' : 'mrr_run_rate';
    _load();
  }

  List<int> _visibleTabIndices(PlatformAuthState pAuth) {
    final canRev = pAuth.canViewTab('platform.analytics.screen.main.tab.revenue.view') ||
        pAuth.canViewScreen('platform.analytics.screen.main.view');
    final canUsage = pAuth.canViewTab('platform.analytics.screen.main.tab.usage.view') ||
        pAuth.canViewScreen('platform.analytics.screen.main.view');
    final out = <int>[];
    if (canRev) out.add(0);
    if (canUsage) out.add(1);
    if (canRev) out.add(2);
    if (canUsage) out.add(3);
    return out;
  }

  @override
  void didUpdateWidget(PlatformAnalyticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldTarget =
        (oldWidget.initialTab ?? (oldWidget.mode == 'usage' ? 1 : 0))
            .clamp(0, 3);
    final newTarget = _resolvedInitialTab;
    if (oldTarget != newTarget && _tabCtrl.index != newTarget) {
      _tabCtrl.animateTo(newTarget);
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _mapList(dynamic raw) {
    return (raw as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService()
          .get('/platform/analytics', query: {'days': _days}, useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        setState(() {
          _data = Map<String, dynamic>.from(res['data'] as Map);
          _loading = false;
        });
      } else {
        setState(() {
          _loading = false;
          _error = 'Unexpected analytics payload received.';
        });
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _exportCsv() async {
    try {
      final csv = await ApiService()
          .getString('/platform/analytics/export', query: {'days': _days});
      downloadFile(csv, 'platform_saas_analytics_${_days}d.csv');
      if (mounted) showPlatformToast(context, 'Analytics report exported.');
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  String _shortMonthLabel(String raw) {
    final parts = raw.trim().split(RegExp(r'\s+'));
    if (parts.length == 2 && parts[1].length == 4) {
      return "${parts[0]} '${parts[1].substring(2)}";
    }
    return raw;
  }

  double _niceInterval(double maxY) {
    if (maxY <= 0) return 25;
    final rawStep = maxY / 4;
    final mag = math.pow(10, (math.log(rawStep) / math.ln10).floor()).toDouble();
    final norm = rawStep / mag;
    double nice;
    if (norm <= 1) {
      nice = 1;
    } else if (norm <= 2) {
      nice = 2;
    } else if (norm <= 2.5) {
      nice = 2.5;
    } else if (norm <= 5) {
      nice = 5;
    } else {
      nice = 10;
    }
    return math.max(1.0, nice * mag);
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final kpis = Map<String, dynamic>.from(_data['kpis'] as Map? ?? {});
    final trends = _mapList(_data['monthly_trends']);
    final lifecycle =
        Map<String, dynamic>.from(_data['subscription_lifecycle'] as Map? ?? {});
    final revByPlan = _mapList(_data['revenue_by_plan']);
    final mrrMove =
        Map<String, dynamic>.from(_data['mrr_movement'] as Map? ?? {});
    final cohorts = _mapList(_data['cohort_conversion']);
    final adoption = _mapList(_data['feature_adoption']);
    final failures = _mapList(_data['payment_failures']);
    final storageTop = _mapList(_data['storage_top_institutes']);
    final topInstitutes = _mapList(_data['top_institutes_by_usage']);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'SAAS BUSINESS INTELLIGENCE & TELEMETRY',
            title: 'SaaS Growth & Tenant Analytics',
            subtitle:
                'Unified executive view of recurring revenue, cash collection, module adoption, cohort retention & billing health.',
            icon: Icons.trending_up_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              SizedBox(
                width: 155,
                child: AppSearchableDropdown<int>(
                  value: _days,
                  items: const [30, 90, 180, 365],
                  itemLabel: (d) => 'Last $d Days',
                  pinAllOption: false,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _days = v);
                      _load();
                    }
                  },
                ),
              ),
              PlatformPageHeader.primaryButton(
                onPressed: _exportCsv,
                icon: Icons.download_rounded,
                label: 'Export CSV',
              ),
            ],
          ),
          const SizedBox(height: 12),
          Builder(builder: (ctx) {
            final pAuth = ref.watch(platformAuthProvider);
            final visible = _visibleTabIndices(pAuth);
            if (visible.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No analytics tabs enabled for your role.')),
              );
            }
            if (!visible.contains(_tabCtrl.index)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !visible.contains(_tabCtrl.index)) {
                  _tabCtrl.animateTo(visible.first);
                }
              });
            }
            final allTabs = <int, PlatformTabItem>{
              0: const PlatformTabItem('Overview & Revenue',
                  icon: Icons.currency_rupee_rounded),
              1: const PlatformTabItem('Usage & Adoption',
                  icon: Icons.data_usage_rounded),
              2: const PlatformTabItem('Cohorts & Retention',
                  icon: Icons.grid_view_rounded),
              3: PlatformTabItem(
                'Institutes & Billing Risk (${topInstitutes.length})',
                icon: Icons.apartment_rounded,
              ),
            };
            final currentVisiblePos = visible.indexOf(_tabCtrl.index);
            final activePos = currentVisiblePos >= 0 ? currentVisiblePos : 0;
            return DefaultTabController(
              key: ValueKey('analytics_${visible.join("_")}_$activePos'),
              length: visible.length,
              initialIndex: activePos,
              child: Builder(
                builder: (tabCtx) => PlatformTabBar(
                  controller: DefaultTabController.of(tabCtx),
                  onTap: (pos) {
                    if (pos < 0 || pos >= visible.length) return;
                    final orig = visible[pos];
                    _tabCtrl.animateTo(orig);
                    syncAdminTabUrl('/platform/analytics', orig);
                    context.go('/platform/analytics?tab=$orig');
                    setState(() {});
                  },
                  tabs: [for (final orig in visible) allTabs[orig]!],
                ),
              ),
            );
          }),
          const SizedBox(height: 16),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(56),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_error != null)
            PlatformErrorState(message: _error!, onRetry: _load)
          else ...[
            _buildExecutiveKpiStrip(kpis, lifecycle, primary),
            const SizedBox(height: 16),
            AnimatedBuilder(
              animation: _tabCtrl,
              builder: (context, _) {
                switch (_tabCtrl.index) {
                  case 1:
                    return _buildUsageAndAdoptionTab(
                      kpis,
                      trends,
                      adoption,
                      storageTop,
                      primary,
                      isDark,
                    );
                  case 2:
                    return _buildCohortsAndRetentionTab(
                      kpis,
                      lifecycle,
                      cohorts,
                      primary,
                      isDark,
                    );
                  case 3:
                    return _buildInstitutesAndRiskTab(
                      topInstitutes,
                      failures,
                      primary,
                      isDark,
                    );
                  case 0:
                  default:
                    return _buildOverviewAndRevenueTab(
                      kpis,
                      trends,
                      mrrMove,
                      revByPlan,
                      lifecycle,
                      primary,
                      isDark,
                    );
                }
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExecutiveKpiStrip(
    Map<String, dynamic> kpis,
    Map<String, dynamic> lifecycle,
    Color primary,
  ) {
    final mrr = (kpis['mrr_inr'] as num?) ?? 0;
    final arr = (kpis['arr_inr'] as num?) ?? 0;
    final arpu = (kpis['arpu_inr'] as num?) ?? 0;
    final activeInstitutes =
        (kpis['active_institutes'] as num?) ?? (lifecycle['active'] as num?) ?? 0;
    final trialInstitutes =
        (kpis['trial_institutes'] as num?) ?? (lifecycle['trial'] as num?) ?? 0;
    final riskCount = ((lifecycle['grace_period'] as num?) ?? 0) +
        ((lifecycle['suspended'] as num?) ?? 0);

    final cards = [
      PlatformKpiCard(
        label: 'Monthly Revenue (MRR)',
        value: formatInr(mrr),
        sublabel: '${formatInrCompact(arr)} annualized (ARR)',
        icon: Icons.currency_rupee_rounded,
        color: primary,
      ),
      PlatformKpiCard(
        label: 'Avg / Paying Institute',
        value: formatInr(arpu),
        sublabel: '$activeInstitutes active paying institutes',
        icon: Icons.analytics_outlined,
        color: const Color(0xFF3B82F6),
      ),
      PlatformKpiCard(
        label: 'Paying vs Trial',
        value: '$activeInstitutes / $trialInstitutes',
        sublabel: '${kpis['trial_conversion_pct'] ?? 0}% paid conversion',
        icon: Icons.hourglass_top_rounded,
        color: const Color(0xFF0EA5E9),
      ),
      PlatformKpiCard(
        label: 'Net Revenue Retention',
        value: '${kpis['nrr_pct'] ?? 100}%',
        sublabel: 'Gross retention: ${kpis['grr_pct'] ?? 100}%',
        icon: Icons.verified_rounded,
        color: const Color(0xFF10B981),
      ),
      PlatformKpiCard(
        label: 'Invoice Collection',
        value: '${kpis['collection_rate_pct'] ?? 100}%',
        sublabel: 'Paid vs billed GST invoices',
        icon: Icons.payments_rounded,
        color: const Color(0xFF8B5CF6),
      ),
      PlatformKpiCard(
        label: 'At-Risk & Churn',
        value: '${lifecycle['churn_rate_pct'] ?? 0}%',
        sublabel: '$riskCount grace or suspended',
        icon: Icons.trending_down_rounded,
        color: riskCount > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
      ),
    ];

    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = c.maxWidth >= 1220
            ? 6
            : (c.maxWidth >= 820 ? 3 : (c.maxWidth >= 520 ? 2 : 1));
        final w =
            cols == 1 ? c.maxWidth : (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: cards.map((card) => SizedBox(width: w, child: card)).toList(),
        );
      },
    );
  }

  // --------------------------------------------------------------------------
  // TAB 0: OVERVIEW & REVENUE
  // --------------------------------------------------------------------------
  Widget _buildOverviewAndRevenueTab(
    Map<String, dynamic> kpis,
    List<Map<String, dynamic>> trends,
    Map<String, dynamic> mrrMove,
    List<Map<String, dynamic>> revByPlan,
    Map<String, dynamic> lifecycle,
    Color primary,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTrajectoryChartCard(
          title: 'Revenue & Growth Trajectory (${trends.length} Months)',
          subtitle:
              'Track contracted MRR vs actual gateway cash collections alongside institute & student growth',
          trends: trends,
          metric: _chartMetric,
          options: const [
            ('mrr_run_rate', 'MRR Run-Rate'),
            ('collected_revenue', 'Collected Cash'),
            ('total_institutes', 'Institutes'),
            ('students', 'Students'),
          ],
          onMetricChanged: (v) => setState(() => _chartMetric = v),
          primary: primary,
          isDark: isDark,
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (ctx, c) {
            final leftCard = _buildMrrCompositionCard(mrrMove, primary);
            final rightCard =
                _buildPlanMixAndLifecycleCard(revByPlan, lifecycle, primary);
            if (c.maxWidth < 980) {
              return Column(
                children: [leftCard, const SizedBox(height: 16), rightCard],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: leftCard),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: rightCard),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTrajectoryChartCard({
    required String title,
    required String subtitle,
    required List<Map<String, dynamic>> trends,
    required String metric,
    required List<(String, String)> options,
    required ValueChanged<String> onMetricChanged,
    required Color primary,
    required bool isDark,
  }) {
    final values =
        trends.map((t) => ((t[metric] as num?) ?? 0).toDouble()).toList();
    final maxVal = values.isEmpty ? 10.0 : values.reduce(math.max);
    final interval = _niceInterval(maxVal <= 0 ? 100.0 : maxVal * 1.18);
    final effectiveMaxY = ((maxVal <= 0 ? 100.0 : maxVal * 1.15) / interval)
            .ceil() *
        interval;
    final isCurrency =
        metric == 'mrr_run_rate' || metric == 'collected_revenue';

    final latestVal = values.isNotEmpty ? values.last : 0.0;
    final prevVal = values.length >= 2 ? values[values.length - 2] : 0.0;
    final delta = latestVal - prevVal;
    final deltaPct = prevVal > 0 ? (delta / prevVal) * 100.0 : null;

    String fmtVal(double v) => isCurrency ? formatInr(v) : v.toStringAsFixed(0);
    String fmtAxis(double v) => isCurrency
        ? formatInrCompact(v)
        : (v >= 1000
            ? '${(v / 1000).toStringAsFixed(1)}k'
            : v.toStringAsFixed(0));

    return PlatformSectionCard(
      title: title,
      subtitle: subtitle,
      trailing: [
        for (final opt in options)
          ChoiceChip(
            selected: metric == opt.$1,
            label: Text(opt.$2),
            onSelected: (_) => onMetricChanged(opt.$1),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (trends.isNotEmpty) ...[
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _statChip(
                  'Latest (${_shortMonthLabel('${trends.last['month']}')}): ${fmtVal(latestVal)}',
                  primary,
                ),
                _statChip(
                  'Period Peak: ${fmtVal(maxVal)}',
                  const Color(0xFF3B82F6),
                ),
                if (deltaPct != null)
                  _statChip(
                    'MoM Change: ${delta >= 0 ? '+' : ''}${deltaPct.toStringAsFixed(1)}%',
                    delta >= 0
                        ? const Color(0xFF10B981)
                        : const Color(0xFFEF4444),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          SizedBox(
            height: 255,
            child: trends.isEmpty
                ? const Center(child: Text('No trajectory points recorded yet.'))
                : Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 24, 4),
                    child: LineChart(
                      LineChartData(
                        minY: 0,
                        maxY: effectiveMaxY,
                        gridData: FlGridData(
                          show: true,
                          horizontalInterval: interval,
                          drawVerticalLine: false,
                          getDrawingHorizontalLine: (_) => FlLine(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFE2E8F0),
                            strokeWidth: 1,
                            dashArray: [4, 4],
                          ),
                        ),
                        borderData: FlBorderData(show: false),
                        lineTouchData: LineTouchData(
                          handleBuiltInTouches: true,
                          touchTooltipData: LineTouchTooltipData(
                            getTooltipItems: (spots) => spots.map((s) {
                              final idx =
                                  s.x.round().clamp(0, trends.length - 1);
                              return LineTooltipItem(
                                '${trends[idx]['month']}\n${fmtVal(s.y)}',
                                GoogleFonts.dmSans(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        titlesData: FlTitlesData(
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              interval: interval,
                              reservedSize: 60,
                              getTitlesWidget: (v, meta) {
                                if (v > effectiveMaxY * 1.001) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Text(
                                    fmtAxis(v),
                                    maxLines: 1,
                                    softWrap: false,
                                    textAlign: TextAlign.right,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              interval: trends.length > 8 ? 2 : 1,
                              reservedSize: 28,
                              getTitlesWidget: (v, _) {
                                if ((v - v.roundToDouble()).abs() > 0.01) {
                                  return const SizedBox.shrink();
                                }
                                final i = v.round();
                                if (i < 0 || i >= trends.length) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    _shortMonthLabel('${trends[i]['month']}'),
                                    maxLines: 1,
                                    softWrap: false,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? const Color(0xFFCBD5E1)
                                          : const Color(0xFF475569),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        lineBarsData: [
                          LineChartBarData(
                            spots: [
                              for (int i = 0; i < trends.length; i++)
                                FlSpot(i.toDouble(), values[i]),
                            ],
                            isCurved: true,
                            preventCurveOverShooting: true,
                            color: primary,
                            barWidth: 3,
                            dotData: FlDotData(
                              show: true,
                              getDotPainter: (spot, pct, bar, idx) =>
                                  FlDotCirclePainter(
                                radius: idx == trends.length - 1 ? 4.5 : 3.2,
                                color: primary,
                                strokeWidth: 1.5,
                                strokeColor: Colors.white,
                              ),
                            ),
                            belowBarData: BarAreaData(
                              show: true,
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  primary.withValues(alpha: 0.22),
                                  primary.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMrrCompositionCard(
    Map<String, dynamic> mrrMove,
    Color primary,
  ) {
    final activeMrr = ((mrrMove['active_mrr'] as num?) ?? 0).toDouble();
    final yearlyMrr =
        ((mrrMove['yearly_normalized_mrr'] as num?) ?? 0).toDouble();
    final monthlyMrr =
        ((mrrMove['monthly_billed_mrr'] as num?) ?? 0).toDouble();
    final trialMrr = ((mrrMove['trial_pipeline_mrr'] as num?) ?? 0).toDouble();
    final riskMrr = ((mrrMove['at_risk_mrr'] as num?) ?? 0).toDouble();
    final churnMrr = ((mrrMove['churned_mrr'] as num?) ?? 0).toDouble();
    final totalPool = math.max(
      [activeMrr, yearlyMrr, monthlyMrr, trialMrr, riskMrr, churnMrr, 100.0]
          .reduce(math.max),
      activeMrr + trialMrr,
    );

    return PlatformSectionCard(
      title: 'Revenue Composition & Trial Pipeline',
      subtitle:
          'How recurring revenue breaks down across billing cycles, pending trials & churn risk',
      child: Column(
        children: [
          _waterfallRow(
            'Active Contracted MRR',
            'Confirmed paying subscriptions',
            activeMrr,
            totalPool,
            primary,
          ),
          _waterfallRow(
            'Annual Plans (Monthly Eq.)',
            'Yearly contracts normalized / 12 months',
            yearlyMrr,
            totalPool,
            const Color(0xFF10B981),
          ),
          _waterfallRow(
            'Monthly Billed Plans',
            'Month-to-month recurring subscriptions',
            monthlyMrr,
            totalPool,
            const Color(0xFF3B82F6),
          ),
          _waterfallRow(
            'Trial Conversion Pipeline',
            'Potential MRR if active trials convert',
            trialMrr,
            totalPool,
            const Color(0xFF0EA5E9),
          ),
          _waterfallRow(
            'Grace / Payment Risk',
            'Subscriptions with overdue payment grace',
            riskMrr,
            totalPool,
            const Color(0xFFF59E0B),
          ),
          _waterfallRow(
            'Cancelled / Expired MRR',
            'Lost recurring run-rate',
            churnMrr,
            totalPool,
            const Color(0xFFEF4444),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanMixAndLifecycleCard(
    List<Map<String, dynamic>> revByPlan,
    Map<String, dynamic> lifecycle,
    Color primary,
  ) {
    const palette = [
      Color(0xFF10B981),
      Color(0xFF3B82F6),
      Color(0xFF8B5CF6),
      Color(0xFFF59E0B),
      Color(0xFF06B6D4),
    ];
    final nonZero = revByPlan
        .where((r) =>
            ((r['subs_count'] as num?) ?? 0) > 0 ||
            ((r['mrr_inr'] as num?) ?? 0) > 0)
        .toList();
    final sectionsSource =
        nonZero.isNotEmpty ? nonZero : revByPlan.take(3).toList();

    return PlatformSectionCard(
      title: 'Plan Revenue Mix & Account Status',
      subtitle: 'MRR share and active/trial counts across subscription tiers',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sectionsSource.isNotEmpty)
            LayoutBuilder(
              builder: (ctx, c) {
                final pie = SizedBox(
                  width: 155,
                  height: 160,
                  child: PieChart(
                    PieChartData(
                      centerSpaceRadius: 36,
                      sectionsSpace: 2,
                      pieTouchData: PieTouchData(
                        touchCallback: (event, resp) {
                          if (!event.isInterestedForInteractions ||
                              resp?.touchedSection == null) {
                            if (_touchedPieIndex != -1) {
                              setState(() => _touchedPieIndex = -1);
                            }
                            return;
                          }
                          setState(() => _touchedPieIndex =
                              resp!.touchedSection!.touchedSectionIndex);
                        },
                      ),
                      sections: [
                        for (int i = 0; i < sectionsSource.length; i++)
                          PieChartSectionData(
                            value: math.max(
                              1.0,
                              ((sectionsSource[i]['mrr_inr'] as num?) ?? 0)
                                          .toDouble() >
                                      0
                                  ? ((sectionsSource[i]['mrr_inr'] as num?) ?? 0)
                                      .toDouble()
                                  : ((sectionsSource[i]['subs_count'] as num?) ??
                                          1)
                                      .toDouble(),
                            ),
                            title: '${sectionsSource[i]['share_pct'] ?? 0}%',
                            color: palette[i % palette.length],
                            radius: i == _touchedPieIndex ? 32 : 26,
                            titleStyle: GoogleFonts.dmSans(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
                final legend = Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (int i = 0; i < sectionsSource.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 5,
                              backgroundColor: palette[i % palette.length],
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${sectionsSource[i]['name']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '${sectionsSource[i]['active_count'] ?? 0} paid • ${sectionsSource[i]['trial_count'] ?? 0} trial',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              formatInr(sectionsSource[i]['mrr_inr'] as num?),
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
                if (c.maxWidth < 430) {
                  return Column(
                    children: [
                      Center(child: pie),
                      const SizedBox(height: 12),
                      legend,
                    ],
                  );
                }
                return SizedBox(
                  height: 160,
                  child: Row(
                    children: [
                      pie,
                      const SizedBox(width: 14),
                      Expanded(child: legend),
                    ],
                  ),
                );
              },
            ),
          const Divider(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _statChip(
                  'Active: ${lifecycle['active'] ?? 0}', const Color(0xFF10B981)),
              _statChip(
                  'Trial: ${lifecycle['trial'] ?? 0}', const Color(0xFF3B82F6)),
              _statChip('Grace: ${lifecycle['grace_period'] ?? 0}',
                  const Color(0xFFF59E0B)),
              _statChip('Suspended: ${lifecycle['suspended'] ?? 0}',
                  const Color(0xFFEF4444)),
              _statChip('Total: ${lifecycle['total'] ?? 0}', primary),
            ],
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 1: USAGE & ADOPTION
  // --------------------------------------------------------------------------
  Widget _buildUsageAndAdoptionTab(
    Map<String, dynamic> kpis,
    List<Map<String, dynamic>> trends,
    List<Map<String, dynamic>> adoption,
    List<Map<String, dynamic>> storageTop,
    Color primary,
    bool isDark,
  ) {
    final categories = <String>{
      'all',
      ...adoption
          .map((a) => '${a['category'] ?? 'general'}'.toLowerCase())
          .where((c) => c.isNotEmpty),
    }.toList();
    final filteredAdoption = _moduleCategory == 'all'
        ? adoption
        : adoption
            .where((a) =>
                '${a['category'] ?? 'general'}'.toLowerCase() ==
                _moduleCategory)
            .toList();
    final totalInstitutes = (kpis['total_institutes'] as num?)?.toInt() ?? 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (ctx, c) {
            final cols = c.maxWidth >= 900 ? 4 : (c.maxWidth >= 520 ? 2 : 1);
            final w =
                cols == 1 ? c.maxWidth : (c.maxWidth - (cols - 1) * 12) / cols;
            final miniCards = [
              PlatformKpiCard(
                label: 'Enrolled Students',
                value: '${kpis['total_students'] ?? 0}',
                sublabel: '${kpis['total_teachers'] ?? 0} active teachers',
                icon: Icons.school_rounded,
                color: primary,
              ),
              PlatformKpiCard(
                label: 'Total Institute Campuses',
                value: '${kpis['total_institutes'] ?? 0}',
                sublabel:
                    '${kpis['active_institutes'] ?? 0} paid • ${kpis['trial_institutes'] ?? 0} trial',
                icon: Icons.apartment_rounded,
                color: const Color(0xFF3B82F6),
              ),
              PlatformKpiCard(
                label: 'Cluster Storage Used',
                value:
                    '${((kpis['total_storage_mb'] as num?) ?? 0).toStringAsFixed(1)} MB',
                sublabel:
                    '${kpis['storage_utilization_pct'] ?? 0}% of total quota',
                icon: Icons.storage_rounded,
                color: const Color(0xFF8B5CF6),
              ),
              PlatformKpiCard(
                label: 'Open Support Tickets',
                value: '${kpis['open_tickets_count'] ?? 0}',
                sublabel: 'Active cross-campus workload',
                icon: Icons.support_agent_rounded,
                color: const Color(0xFFF59E0B),
              ),
            ];
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: miniCards
                  .map((card) => SizedBox(width: w, child: card))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 16),
        _buildTrajectoryChartCard(
          title: 'Campus & User Growth (${trends.length} Months)',
          subtitle:
              'Track cumulative student, educator & campus onboarding momentum over time',
          trends: trends,
          metric: _usageChartMetric,
          options: const [
            ('students', 'Students'),
            ('teachers', 'Teachers'),
            ('total_institutes', 'Total Institutes'),
            ('new_institutes', 'New Signups / Mo'),
          ],
          onMetricChanged: (v) => setState(() => _usageChartMetric = v),
          primary: primary,
          isDark: isDark,
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (ctx, c) {
            final moduleCard = PlatformSectionCard(
              title:
                  'Module Entitlement & Feature Adoption (${filteredAdoption.length})',
              subtitle:
                  'Share of institutes with each module enabled via plan or override',
              trailing: [
                for (final cat in categories.take(6))
                  ChoiceChip(
                    selected: _moduleCategory == cat,
                    label: Text(cat == 'all'
                        ? 'All Categories'
                        : cat[0].toUpperCase() + cat.substring(1)),
                    onSelected: (_) => setState(() => _moduleCategory = cat),
                  ),
              ],
              child: filteredAdoption.isEmpty
                  ? const Text('No module catalog entries in this category.')
                  : Column(
                      children: filteredAdoption.take(12).map((a) {
                        final cnt = (a['enabled_institutes'] as num?)?.toInt() ?? 0;
                        final pct = ((a['adoption_pct'] as num?) ??
                                (totalInstitutes > 0
                                    ? (cnt / totalInstitutes) * 100
                                    : 0))
                            .toDouble()
                            .clamp(0.0, 100.0);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${a['module_name']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.dmSans(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '$cnt / $totalInstitutes (${pct.toStringAsFixed(0)}%)',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: primary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: LinearProgressIndicator(
                                  value: pct / 100.0,
                                  minHeight: 6,
                                  color: primary,
                                  backgroundColor:
                                      primary.withValues(alpha: 0.12),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            );

            final storageCard = PlatformSectionCard(
              title: 'Top Storage Consumers (${storageTop.length})',
              subtitle: 'Combined database & file object usage vs institute quota',
              trailing: [
                ShamiitRouteLink(
                  route: '/platform/data-management',
                  onTapOverride: () => context.go('/platform/data-management'),
                  child: PlatformPageHeader.secondaryButton(
                    context: context,
                    onPressed: () => context.go('/platform/data-management'),
                    icon: Icons.open_in_new_rounded,
                    label: 'Storage Ops',
                  ),
                ),
              ],
              child: storageTop.isEmpty
                  ? const Text('No per-institute storage telemetry recorded yet.')
                  : Column(
                      children: storageTop.take(8).map((s) {
                        final files =
                            ((s['file_storage_mb'] as num?) ?? 0).toDouble();
                        final db = ((s['db_size_mb'] as num?) ?? 0).toDouble();
                        final quota =
                            ((s['quota_mb'] as num?) ?? 1024).toDouble();
                        final pct =
                            ((s['utilization_pct'] as num?) ?? 0).toDouble();
                        final barColor = pct >= 85
                            ? const Color(0xFFEF4444)
                            : (pct >= 65
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF3B82F6));
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 11),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: ShamiitRouteLink(
                                      route: '/platform/institutes/${s['institute_id']}',
                                      onTapOverride: () => context.go(
                                          '/platform/institutes/${s['institute_id']}'),
                                      child: InkWell(
                                        onTap: () => context.go(
                                            '/platform/institutes/${s['institute_id']}'),
                                        child: Text(
                                          '${s['institute_name']}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.dmSans(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: primary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${(files + db).toStringAsFixed(1)} MB / ${(quota / 1024).toStringAsFixed(1)} GB (${pct.toStringAsFixed(1)}%)',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: barColor,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: LinearProgressIndicator(
                                  value: (pct / 100.0).clamp(0.0, 1.0),
                                  minHeight: 6,
                                  color: barColor,
                                  backgroundColor:
                                      barColor.withValues(alpha: 0.14),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            );

            if (c.maxWidth < 980) {
              return Column(
                children: [
                  moduleCard,
                  const SizedBox(height: 16),
                  storageCard,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: moduleCard),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: storageCard),
              ],
            );
          },
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 2: COHORTS & RETENTION
  // --------------------------------------------------------------------------
  Widget _buildCohortsAndRetentionTab(
    Map<String, dynamic> kpis,
    Map<String, dynamic> lifecycle,
    List<Map<String, dynamic>> cohorts,
    Color primary,
    bool isDark,
  ) {
    final active = (lifecycle['active'] as num?)?.toInt() ?? 0;
    final trial = (lifecycle['trial'] as num?)?.toInt() ?? 0;
    final grace = (lifecycle['grace_period'] as num?)?.toInt() ?? 0;
    final suspended = ((lifecycle['suspended'] as num?)?.toInt() ?? 0) +
        ((lifecycle['cancelled'] as num?)?.toInt() ?? 0) +
        ((lifecycle['expired'] as num?)?.toInt() ?? 0);
    final total = math.max(1, active + trial + grace + suspended);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlatformSectionCard(
          title: 'Account Lifecycle & Retention Funnel',
          subtitle:
              'Current distribution of tenant accounts across paid, trial, grace & churned stages',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 18,
                  child: Row(
                    children: [
                      if (active > 0)
                        Expanded(
                          flex: active,
                          child: Container(color: const Color(0xFF10B981)),
                        ),
                      if (trial > 0)
                        Expanded(
                          flex: trial,
                          child: Container(color: const Color(0xFF3B82F6)),
                        ),
                      if (grace > 0)
                        Expanded(
                          flex: grace,
                          child: Container(color: const Color(0xFFF59E0B)),
                        ),
                      if (suspended > 0)
                        Expanded(
                          flex: suspended,
                          child: Container(color: const Color(0xFFEF4444)),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _statChip(
                      'Paid Active: $active (${((active / total) * 100).toStringAsFixed(0)}%)',
                      const Color(0xFF10B981)),
                  _statChip(
                      'Evaluating Trial: $trial (${((trial / total) * 100).toStringAsFixed(0)}%)',
                      const Color(0xFF3B82F6)),
                  _statChip('Grace Period: $grace', const Color(0xFFF59E0B)),
                  _statChip(
                      'Suspended / Churned: $suspended', const Color(0xFFEF4444)),
                  _statChip(
                      'Trial-to-Paid: ${kpis['trial_conversion_pct'] ?? 0}%',
                      primary),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        PlatformSectionCard(
          title: 'Monthly Signup Cohort Retention Matrix',
          subtitle:
              'Tracks how each monthly signup batch converts into paying institutes and stays retained',
          child: cohorts.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                      'Cohort tracking needs at least one institute signup batch.'),
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 680),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              _cohortHeaderCell('Signup Cohort', 140),
                              _cohortHeaderCell('Signed Up', 100),
                              _cohortHeaderCell('Active Paid', 110),
                              _cohortHeaderCell('Still in Trial', 110),
                              _cohortHeaderCell('Churned', 90),
                              _cohortHeaderCell('Retention Health', 140),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final c in cohorts) _buildCohortRow(c, isDark),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _cohortHeaderCell(String text, double width) => SizedBox(
        width: width,
        child: Text(
          text.toUpperCase(),
          style: GoogleFonts.dmSans(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: Colors.grey,
          ),
        ),
      );

  Widget _buildCohortRow(Map<String, dynamic> c, bool isDark) {
    final ret = ((c['retention_pct'] as num?) ?? 0).toDouble();
    final Color badgeColor;
    if (ret >= 85) {
      badgeColor = const Color(0xFF10B981);
    } else if (ret >= 60) {
      badgeColor = const Color(0xFF3B82F6);
    } else {
      badgeColor = const Color(0xFFF59E0B);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 140,
            child: Text(
              '${c['cohort_month']}',
              style: GoogleFonts.dmSans(
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          SizedBox(
            width: 100,
            child: Text(
              '${c['signed_up'] ?? 0}',
              style: GoogleFonts.dmSans(fontWeight: FontWeight.w600),
            ),
          ),
          SizedBox(
            width: 110,
            child: Text(
              '${c['currently_active'] ?? 0}',
              style: GoogleFonts.dmSans(
                fontWeight: FontWeight.w700,
                color: const Color(0xFF10B981),
              ),
            ),
          ),
          SizedBox(
            width: 110,
            child: Text(
              '${c['still_trial'] ?? 0}',
              style: GoogleFonts.dmSans(
                fontWeight: FontWeight.w600,
                color: const Color(0xFF3B82F6),
              ),
            ),
          ),
          SizedBox(
            width: 90,
            child: Text(
              '${c['churned'] ?? 0}',
              style: GoogleFonts.dmSans(
                fontWeight: FontWeight.w600,
                color: ((c['churned'] as num?) ?? 0) > 0
                    ? const Color(0xFFEF4444)
                    : Colors.grey,
              ),
            ),
          ),
          SizedBox(
            width: 140,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${ret.toStringAsFixed(0)}% Retained',
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 3: INSTITUTES & BILLING RISK
  // --------------------------------------------------------------------------
  Widget _buildInstitutesAndRiskTab(
    List<Map<String, dynamic>> topInstitutes,
    List<Map<String, dynamic>> failures,
    Color primary,
    bool isDark,
  ) {
    final atRiskInstitutes = topInstitutes
        .where((s) => const ['grace_period', 'suspended', 'expired']
            .contains('${s['status']}'.toLowerCase()))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 450,
          child: CommonGrid<Map<String, dynamic>>(
            title:
                'Cross-Institute Telemetry & Revenue Leaderboard (${topInstitutes.length})',
            items: topInstitutes,
            onRefresh: _load,
            onRowTap: (s) => context.go('/platform/institutes/${s['institute_id']}'),
            searchMatcher: (s) =>
                '${s['institute_name']} ${s['institute_code']} ${s['plan_name']} ${s['status']}',
            filters: [
              CommonGridFilter<Map<String, dynamic>>(
                label: 'Status',
                options: const ['active', 'trial', 'grace_period', 'suspended'],
                filterFn: (s, opt) => '${s['status']}'.toLowerCase() == opt,
              ),
            ],
            columns: [
              CommonGridColumn(
                label: 'Institute (Click for 360)',
                width: 230,
                cellBuilder: (s) => InkWell(
                  onTap: () =>
                      context.go('/platform/institutes/${s['institute_id']}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${s['institute_name']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: primary,
                        ),
                      ),
                      Text(
                        '${s['institute_code']} • ${s['plan_name']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
              CommonGridColumn(
                label: 'Status',
                width: 115,
                cellBuilder: (s) => PlatformStatusBadge('${s['status']}'),
              ),
              CommonGridColumn(
                label: 'Students / Cap',
                width: 155,
                cellBuilder: (s) {
                  final cur = (s['students_count'] as num?)?.toInt() ?? 0;
                  final max = (s['max_students'] as num?)?.toInt() ?? 500;
                  final pct = max > 0 ? (cur / max).clamp(0.0, 1.0) : 0.0;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$cur / $max (${(pct * 100).toStringAsFixed(0)}%)',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      LinearProgressIndicator(
                        value: pct,
                        minHeight: 4,
                        color: primary,
                      ),
                    ],
                  );
                },
              ),
              CommonGridColumn(
                label: 'Teachers',
                width: 90,
                cellBuilder: (s) => Text('${s['teachers_count'] ?? 0}'),
              ),
              CommonGridColumn(
                label: 'Storage %',
                width: 110,
                cellBuilder: (s) => Text(
                  '${s['storage_utilization_pct'] ?? 0}%',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              CommonGridColumn(
                label: 'MRR Contribution',
                width: 140,
                cellBuilder: (s) => Text(
                  formatInr(s['mrr_inr'] as num?),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              CommonGridColumn(
                label: 'Open Tickets',
                width: 105,
                cellBuilder: (s) => Text('${s['open_tickets'] ?? 0}'),
              ),
            ],
            mobileCardBuilder: (ctx, s) => PlatformSectionCard(
              title: '${s['institute_name']}',
              subtitle:
                  '${s['plan_name']} • ${s['students_count']}/${s['max_students']} stu • MRR ${formatInr(s['mrr_inr'] as num?)}',
              trailing: [PlatformStatusBadge('${s['status']}')],
              child: const SizedBox.shrink(),
            ),
          ),
        ),
        const SizedBox(height: 16),
        PlatformSectionCard(
          title:
              'Billing Risk & Dunning Watchlist (${failures.length + atRiskInstitutes.length})',
          subtitle:
              'Failed gateway payments and accounts in grace or suspended state requiring recovery',
          trailing: [
            ShamiitRouteLink(
              route: '/platform/billing',
              onTapOverride: () => context.go('/platform/billing'),
              child: PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: () => context.go('/platform/billing'),
                icon: Icons.open_in_new_rounded,
                label: 'Open Billing Desk',
              ),
            ),
          ],
          child: failures.isEmpty && atRiskInstitutes.isEmpty
              ? Row(
                  children: [
                    const Icon(Icons.check_circle_rounded,
                        color: Color(0xFF10B981), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Healthy collections: zero failed gateway payments or grace-period accounts in this period.',
                        style: GoogleFonts.dmSans(fontSize: 13),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    for (final s in atRiskInstitutes)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.warning_amber_rounded,
                            color: Color(0xFFF59E0B)),
                        title: Text(
                          '${s['institute_name']} • ${s['plan_name']}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                            'Account in grace or suspended status — follow up on renewal'),
                        trailing: PlatformStatusBadge('${s['status']}'),
                        onTap: () =>
                            context.go('/platform/institutes/${s['institute_id']}'),
                      ),
                    for (final f in failures)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.error_outline,
                            color: Color(0xFFEF4444)),
                        title: Text(
                          '${f['institute_name']} • ${formatInr(f['amount'] as num?)}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${f['failure_reason'] ?? 'Gateway error'} • ${'${f['created_at'] ?? ''}'.split('T').first}',
                        ),
                        onTap: () =>
                            context.go('/platform/institutes/${f['institute_id']}'),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _waterfallRow(
    String label,
    String helper,
    double val,
    double maxBar,
    Color color,
  ) {
    final ratio = maxBar > 0 ? (val / maxBar).clamp(0.0, 1.0) : 0.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      helper,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        color: Colors.grey,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                formatInr(val),
                style: GoogleFonts.dmSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
              color: color,
              backgroundColor: color.withValues(alpha: 0.14),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statChip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      );
}
