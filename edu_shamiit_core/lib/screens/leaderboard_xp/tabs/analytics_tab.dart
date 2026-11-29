import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../widgets/xp_theme_and_header.dart';

class AnalyticsTab extends ConsumerWidget {
  final ValueChanged<String> onExport;

  const AnalyticsTab({super.key, required this.onExport});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final data = state.analyticsData;
    final trends = (data['trends'] as List?) ?? [];
    final levelDist = (data['level_distribution'] as List?) ?? [];
    final goalSummary = (data['goal_summary'] as List?) ?? [];
    final compSummary = (data['competition_summary'] as List?) ?? [];
    final rewardSummary = (data['reward_summary'] as List?) ?? [];
    final ov = state.overviewData;
    final kpis = Map<String, dynamic>.from((ov['kpis'] as Map?) ?? {});

    final pad = MediaQuery.sizeOf(context).width < 680 ? 12.0 : 18.0;
    return SingleChildScrollView(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XpSectionCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.analytics_rounded, color: XpPalette.indigo),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Executive Analytics & Export Suite',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: c.textPrimary),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(onPressed: () => onExport('csv'), icon: const Icon(Icons.table_chart_outlined, size: 16), label: const Text('Export CSV')),
                    OutlinedButton.icon(onPressed: () => onExport('xlsx'), icon: const Icon(Icons.grid_on_rounded, size: 16), label: const Text('Export Excel')),
                    ElevatedButton.icon(
                      onPressed: () => onExport('pdf'),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                      label: const Text('Export PDF Report'),
                      style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          XpResponsiveKpiGrid(
            desktopCols: 4,
            tabletCols: 2,
            mobileCols: 2,
            cardHeight: 82,
            children: [
              XpKpiCard(label: 'Cumulative XP Issued', value: formatXpNumber(kpis['total_xp_issued'] as num?), icon: Icons.bolt_rounded, accentColor: XpPalette.primary),
              XpKpiCard(label: 'Active Engagement', value: '${kpis['participation_rate'] ?? 0}%', icon: Icons.insights_rounded, accentColor: XpPalette.emerald),
              XpKpiCard(label: 'XP Redeemed', value: formatXpNumber(kpis['xp_redeemed'] as num?), icon: Icons.redeem_rounded, accentColor: XpPalette.purple),
              XpKpiCard(label: 'Achieved Goals', value: '${kpis['achieved_goals'] ?? 0}', icon: Icons.flag_rounded, accentColor: XpPalette.amber),
            ],
          ),
          const SizedBox(height: 16),

          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 900;
              final trendCard = XpSectionCard(
                title: 'Monthly XP Issued Trajectory',
                titleIcon: Icons.show_chart_rounded,
                child: XpTrendAreaChart(
                  color: XpPalette.primary,
                  points: trends.map((t) => (label: (t['label'] ?? '').toString(), value: (t['xp_issued'] as num?)?.toDouble() ?? 0.0)).toList(),
                ),
              );

              final levelTotal = levelDist.fold<int>(0, (acc, r) => acc + ((r['cnt'] as num?)?.toInt() ?? 0));
              final levelCard = XpSectionCard(
                title: 'Participant Level Distribution',
                titleIcon: Icons.pie_chart_rounded,
                child: XpDonutChart(
                  centerValue: '$levelTotal',
                  centerLabel: 'Wallets',
                  slices: List.generate(levelDist.length, (i) {
                    final r = levelDist[i] as Map;
                    return (
                      label: r['level_name']?.toString() ?? 'Bronze',
                      value: (r['cnt'] as num?)?.toDouble() ?? 0.0,
                      color: XpPalette.chartColors[i % XpPalette.chartColors.length],
                    );
                  }),
                ),
              );

              if (narrow) return Column(children: [trendCard, const SizedBox(height: 12), levelCard]);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: trendCard), const SizedBox(width: 14), Expanded(child: levelCard)],
              );
            },
          ),
          const SizedBox(height: 16),

          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 900 ? 3 : 1;
              final cards = [
                XpSectionCard(
                  title: 'Goals & OKRs Health',
                  titleIcon: Icons.track_changes_rounded,
                  child: goalSummary.isEmpty
                      ? Text('No goal analytics yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                      : Column(
                          children: goalSummary.map((g) {
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: XpStatusPill(status: g['status_code']?.toString() ?? ''),
                              trailing: Text('${g['cnt']} goals • avg ${g['avg_pct']}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                            );
                          }).toList(),
                        ),
                ),
                XpSectionCard(
                  title: 'Competitions by Category',
                  titleIcon: Icons.emoji_events_outlined,
                  child: compSummary.isEmpty
                      ? Text('No competition analytics yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                      : Column(
                          children: compSummary.map((cm) {
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(state.options.labelFor('COMPETITION_CATEGORY', cm['category_code']?.toString()), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                              trailing: Text('${cm['cnt']} events • ${formatXpNumber(cm['total_xp'] as num?)} XP', style: const TextStyle(fontSize: 11, color: XpPalette.primary, fontWeight: FontWeight.w800)),
                            );
                          }).toList(),
                        ),
                ),
                XpSectionCard(
                  title: 'Reward Redemption Breakdown',
                  titleIcon: Icons.card_giftcard_outlined,
                  child: rewardSummary.isEmpty
                      ? Text('No redemptions recorded yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                      : Column(
                          children: rewardSummary.map((r) {
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(state.options.labelFor('REWARD_CATEGORY', r['category_code']?.toString()), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                              trailing: Text('${r['count']}x • ${formatXpNumber(r['xp_spent'] as num?)} XP', style: const TextStyle(fontSize: 11, color: XpPalette.purple, fontWeight: FontWeight.w800)),
                            );
                          }).toList(),
                        ),
                ),
              ];
              if (cols == 1) return Column(children: cards.map((x) => Padding(padding: const EdgeInsets.only(bottom: 12), child: x)).toList());
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: cards.map((x) => Expanded(child: Padding(padding: const EdgeInsets.only(right: 12), child: x))).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
