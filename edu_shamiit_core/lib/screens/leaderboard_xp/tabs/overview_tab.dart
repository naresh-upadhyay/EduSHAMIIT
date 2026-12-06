import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../widgets/xp_dialogs_and_drawers.dart';
import '../widgets/xp_theme_and_header.dart';

class OverviewTab extends ConsumerWidget {
  final bool canManage;
  final VoidCallback onChanged;

  const OverviewTab({super.key, required this.canManage, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final data = state.overviewData;
    final kpis = Map<String, dynamic>.from((data['kpis'] as Map?) ?? {});
    final rec = Map<String, dynamic>.from((data['recipient_overview'] as Map?) ?? {});
    final dist = Map<String, dynamic>.from((data['distributions'] as Map?) ?? {});
    final top = Map<String, dynamic>.from((data['top_performers'] as Map?) ?? {});
    final activeComps = (data['active_competitions'] as List?) ?? [];
    final recentGoals = (data['recent_goals'] as List?) ?? [];
    final recentTx = (data['recent_activity'] as List?) ?? [];

    final growthPct = kpis['xp_growth_pct'];
    final growthText = growthPct != null ? '${(growthPct as num) >= 0 ? '▲ +' : '▼ '}$growthPct% vs prior 30d' : null;
    final topStudents = (top['students'] as List?) ?? [];
    final leaderStudent = topStudents.isNotEmpty ? Map<String, dynamic>.from(topStudents.first as Map) : null;

    final pad = MediaQuery.sizeOf(context).width < 680 ? 12.0 : 18.0;
    return SingleChildScrollView(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _GlobalFilterBar(state: state, notifier: notifier),
          const SizedBox(height: 14),

          // Top KPI Bento Strip (Compact 82px cards — never balloons on wide desktop)
          XpResponsiveKpiGrid(
            desktopCols: 5,
            tabletCols: 3,
            mobileCols: 2,
            cardHeight: 82,
            children: [
              XpRankSpotlightCard(
                badge: '#1 Top Performer',
                name: leaderStudent?['full_name']?.toString() ?? 'Top Earner',
                meta: leaderStudent?['class']?.toString() ?? 'All Classes',
                xpText: '${formatXpNumber(leaderStudent?['total_xp'] as num?)} XP',
                onTap: () => notifier.setTab(1, recipientOverride: 'STUDENT'),
              ),
              XpKpiCard(
                label: 'Total XP Issued',
                value: formatXpNumber(kpis['total_xp_issued'] as num?),
                subText: growthText,
                icon: Icons.bolt_rounded,
                accentColor: XpPalette.primary,
                onTap: () => notifier.setTab(6),
              ),
              XpKpiCard(
                label: 'Active Participants',
                value: '${kpis['active_participants'] ?? 0} / ${kpis['total_participants'] ?? 0}',
                subText: '${kpis['participation_rate'] ?? 0}% active',
                icon: Icons.groups_rounded,
                accentColor: XpPalette.indigo,
                onTap: () => notifier.setTab(1, recipientOverride: 'STUDENT'),
              ),
              XpKpiCard(
                label: 'Total Competitions',
                value: '${kpis['total_competitions'] ?? 0}',
                subText: '${kpis['active_competitions'] ?? 0} Active',
                icon: Icons.emoji_events_rounded,
                accentColor: XpPalette.amber,
                onTap: () => notifier.setTab(2),
              ),
              XpKpiCard(
                label: 'Active Goals & OKRs',
                value: '${kpis['active_goals'] ?? 0}',
                subText: '${kpis['achieved_goals'] ?? 0} Completed',
                icon: Icons.track_changes_rounded,
                accentColor: XpPalette.emerald,
                onTap: () => notifier.setTab(3),
              ),
              XpKpiCard(
                label: 'Achievements Unlocked',
                value: '${kpis['achievements_unlocked'] ?? 0}',
                icon: Icons.verified_rounded,
                accentColor: XpPalette.purple,
                onTap: () => notifier.setTab(4),
              ),
              XpKpiCard(
                label: 'Rewards Issued',
                value: '${kpis['rewards_issued'] ?? 0}',
                icon: Icons.card_giftcard_rounded,
                accentColor: XpPalette.cyan,
                onTap: () => notifier.setTab(5),
              ),
              XpKpiCard(
                label: 'XP Redeemed',
                value: formatXpNumber(kpis['xp_redeemed'] as num?),
                icon: Icons.redeem_rounded,
                accentColor: XpPalette.rose,
                onTap: () => notifier.setTab(5),
              ),
              XpKpiCard(
                label: 'Engagement Score',
                value: '${kpis['avg_engagement_score'] ?? 0}%',
                icon: Icons.insights_rounded,
                accentColor: XpPalette.indigo,
              ),
              XpKpiCard(
                label: 'Avg Goal Progress',
                value: '${(kpis['avg_goal_progress'] as num?)?.round() ?? 0}%',
                subText: '${kpis['at_risk_goals'] ?? 0} At Risk',
                icon: Icons.trending_up_rounded,
                accentColor: XpPalette.amber,
                onTap: () => notifier.setTab(3),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Recipient Overview 4-Panel Row (Compact 94px cards)
          XpResponsiveKpiGrid(
            desktopCols: 4,
            tabletCols: 2,
            mobileCols: 2,
            cardHeight: 94,
            children: [
              _recipientPanel(c, 'Students', Icons.school_rounded, XpPalette.primary, rec['students'], () => notifier.setTab(1, recipientOverride: 'STUDENT')),
              _recipientPanel(c, 'Teachers', Icons.cast_for_education_rounded, XpPalette.purple, rec['teachers'], () => notifier.setTab(1, recipientOverride: 'TEACHER')),
              _recipientPanel(c, 'Non-Teaching Staff', Icons.badge_rounded, XpPalette.emerald, rec['non_teaching_staff'], () => notifier.setTab(1, recipientOverride: 'NON_TEACHING_STAFF')),
              _recipientPanel(c, 'Institutions', Icons.domain_rounded, XpPalette.amber, rec['institutions'], () => notifier.setTab(1, recipientOverride: 'INSTITUTION')),
            ],
          ),
          const SizedBox(height: 14),

          // Main 2-Column Bento Workspace
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1020;
              final byCat = (dist['by_category'] as List?) ?? [];
              final monthly = (dist['monthly_growth'] as List?) ?? [];
              final byDept = (dist['by_department'] as List?) ?? [];
              final byClass = (dist['by_class'] as List?) ?? [];

              final leftCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (ctxB, consB) {
                      final sideBySide = consB.maxWidth >= 620;
                      final deptCard = XpSectionCard(
                        title: 'XP by Department',
                        titleIcon: Icons.apartment_rounded,
                        child: _barBreakdown(c, byDept, 'department', 'total_xp', XpPalette.purple),
                      );
                      final clsCard = XpSectionCard(
                        title: 'XP by Class',
                        titleIcon: Icons.class_rounded,
                        child: _barBreakdown(c, byClass, 'class_name', 'total_xp', XpPalette.emerald),
                      );
                      if (!sideBySide) return Column(children: [deptCard, const SizedBox(height: 12), clsCard]);
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [Expanded(child: deptCard), const SizedBox(width: 14), Expanded(child: clsCard)],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  XpSectionCard(
                    title: 'Active Competitions',
                    titleIcon: Icons.emoji_events_rounded,
                    trailing: TextButton(onPressed: () => notifier.setTab(2), child: const Text('View All →')),
                    child: activeComps.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: Text('No active competitions right now.', style: TextStyle(fontSize: 12, color: c.textMuted))),
                          )
                        : Column(
                            children: activeComps.map((comp) {
                              final pct = (comp['completion_pct'] as num?)?.toDouble() ?? 0.0;
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(backgroundColor: c.paleSurface, child: Text(xpSafeEmoji(comp['icon']?.toString(), '🏆'))),
                                title: Text(comp['title']?.toString() ?? '', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('${comp['participants_count'] ?? 0} participants • Up to ${comp['max_xp'] ?? 0} XP', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                    const SizedBox(height: 4),
                                    XpProgressBar(pct: pct, height: 5),
                                  ],
                                ),
                                trailing: OutlinedButton(
                                  onPressed: () => showDialog(
                                    context: context,
                                    builder: (_) => CompetitionDetailDialog(competitionId: comp['id'].toString(), canManage: canManage, onChanged: onChanged),
                                  ),
                                  child: const Text('View', style: TextStyle(fontSize: 11)),
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                  const SizedBox(height: 16),
                  // Top Performers Preview Strip
                  LayoutBuilder(
                    builder: (ctx2, cons2) {
                      final cols2 = cons2.maxWidth >= 700 ? 2 : 1;
                      final cards = [
                        _topListCard(context, c, 'Top Students', topStudents, 'STUDENT', notifier),
                        _topListCard(context, c, 'Top Teachers', top['teachers'] as List? ?? [], 'TEACHER', notifier),
                        _topListCard(context, c, 'Top Staff', top['staff'] as List? ?? [], 'NON_TEACHING_STAFF', notifier),
                        _topInstCard(c, 'Top Institutions (Normalized)', top['institutions'] as List? ?? [], notifier),
                      ];
                      if (cols2 == 1) {
                        return Column(children: cards.map((x) => Padding(padding: const EdgeInsets.only(bottom: 12), child: x)).toList());
                      }
                      return Column(
                        children: [
                          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: cards[0]), const SizedBox(width: 12), Expanded(child: cards[1])]),
                          const SizedBox(height: 12),
                          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: cards[2]), const SizedBox(width: 12), Expanded(child: cards[3])]),
                        ],
                      );
                    },
                  ),
                ],
              );

              final rightCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  XpSectionCard(
                    title: 'XP Breakdown by Category',
                    titleIcon: Icons.pie_chart_rounded,
                    child: XpDonutChart(
                      centerValue: formatXpNumber(kpis['total_xp_issued'] as num?),
                      centerLabel: 'Total XP',
                      slices: List.generate(byCat.length, (i) {
                        final row = byCat[i] as Map;
                        return (
                          label: state.options.labelFor('XP_ACTIVITY_CATEGORY', row['category']?.toString()),
                          value: (row['total_xp'] as num?)?.toDouble() ?? 0.0,
                          color: XpPalette.chartColors[i % XpPalette.chartColors.length],
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 16),
                  XpSectionCard(
                    title: 'Monthly XP Growth',
                    titleIcon: Icons.show_chart_rounded,
                    child: XpTrendAreaChart(
                      color: XpPalette.primary,
                      points: monthly
                          .map((m) => (label: (m['month_label'] ?? '').toString(), value: (m['total_xp'] as num?)?.toDouble() ?? 0.0))
                          .toList(),
                    ),
                  ),
                  if (recentGoals.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    XpSectionCard(
                      title: 'Active OKRs & Goals',
                      titleIcon: Icons.track_changes_rounded,
                      trailing: TextButton(onPressed: () => notifier.setTab(3), child: const Text('View All →')),
                      child: Column(
                        children: recentGoals.map((g) {
                          final gp = (g['progress_pct'] as num?)?.toDouble() ?? 0.0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: Text(g['title']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis)),
                                    Text('${gp.round()}%', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.emerald)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                XpProgressBar(pct: gp, color: XpPalette.emerald, height: 6),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  XpSectionCard(
                    title: 'Recent Auditable XP Activity',
                    titleIcon: Icons.history_rounded,
                    child: recentTx.isEmpty
                        ? Text('No recent XP activity recorded.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: recentTx.take(7).map((tx) {
                              final amt = (tx['amount'] as num?)?.toInt() ?? 0;
                              return InkWell(
                                onTap: () {
                                  final rid = tx['recipient_id']?.toString();
                                  if (rid != null && rid.isNotEmpty) {
                                    showDialog(
                                      context: context,
                                      builder: (_) => Align(
                                        alignment: Alignment.centerRight,
                                        child: Material(child: RecipientDetailDrawer(recipientId: rid, canManage: canManage, onChanged: onChanged)),
                                      ),
                                    );
                                  }
                                },
                                child: ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: CircleAvatar(
                                    radius: 15,
                                    backgroundColor: (amt >= 0 ? XpPalette.emerald : XpPalette.rose).withValues(alpha: 0.16),
                                    child: Icon(amt >= 0 ? Icons.arrow_upward_rounded : Icons.undo_rounded,
                                        size: 15, color: amt >= 0 ? XpPalette.emerald : XpPalette.rose),
                                  ),
                                  title: Text(tx['recipient_name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                  subtitle: Text(tx['description']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: c.textSecondary)),
                                  trailing: Text('${amt >= 0 ? '+' : ''}$amt XP',
                                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5, color: amt >= 0 ? XpPalette.emerald : XpPalette.rose)),
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );

              if (!wide) {
                return Column(children: [leftCol, const SizedBox(height: 16), rightCol]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: leftCol),
                  const SizedBox(width: 16),
                  SizedBox(width: 360, child: rightCol),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _recipientPanel(XpThemeColors c, String title, IconData icon, Color color, dynamic raw, VoidCallback onTap) {
    final m = (raw as Map?) ?? {};
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.blueBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 17),
                const SizedBox(width: 7),
                Expanded(child: Text(title, style: TextStyle(fontFamily: AppFonts.heading, fontSize: 12.5, fontWeight: FontWeight.w800, color: c.textPrimary), overflow: TextOverflow.ellipsis)),
                Icon(Icons.chevron_right_rounded, size: 17, color: c.textMuted),
              ],
            ),
            const SizedBox(height: 5),
            Text(formatXpNumber(m['total_xp'] as num?), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color, height: 1.1)),
            const SizedBox(height: 2),
            Text('${m['total_count'] ?? 0} participants • Avg ${formatXpNumber(m['avg_xp'] as num?)} XP',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: c.textSecondary)),
          ],
        ),
      ),
    );
  }

  Widget _barBreakdown(XpThemeColors c, List<dynamic> rows, String labelKey, String valKey, Color color) {
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(child: Text('No records match selected filters.', style: TextStyle(fontSize: 12, color: c.textMuted))),
      );
    }
    final maxVal = rows.map((r) => (r[valKey] as num?)?.toDouble() ?? 0.0).fold<double>(1, (a, b) => a > b ? a : b);
    return Column(
      children: rows.take(5).map((r) {
        final v = (r[valKey] as num?)?.toDouble() ?? 0.0;
        final pct = maxVal > 0 ? (v / maxVal) * 100.0 : 0.0;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text(r[labelKey]?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textPrimary), overflow: TextOverflow.ellipsis)),
                  Text('${formatXpNumber(v)} XP', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c.textSecondary)),
                ],
              ),
              const SizedBox(height: 4),
              XpProgressBar(pct: pct, color: color, height: 6),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _topListCard(BuildContext context, XpThemeColors c, String title, List<dynamic> items, String recipientType, LeaderboardXpNotifier notifier) {
    return XpSectionCard(
      title: title,
      trailing: TextButton(onPressed: () => notifier.setTab(1, recipientOverride: recipientType), child: const Text('View All →', style: TextStyle(fontSize: 11))),
      child: items.isEmpty
          ? Text('No ranked records yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
          : Column(
              children: items.asMap().entries.map((entry) {
                final idx = entry.key;
                final r = entry.value as Map;
                final medal = idx == 0 ? '🥇' : (idx == 1 ? '🥈' : (idx == 2 ? '🥉' : '#${idx + 1}'));
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text(medal, style: const TextStyle(fontSize: 16)),
                  title: Text(r['full_name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                  subtitle: Text(r['class']?.toString() ?? r['department']?.toString() ?? r['level_name']?.toString() ?? '', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                  trailing: Text('${formatXpNumber(r['total_xp'] as num?)} XP', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.primary)),
                  onTap: () => showDialog(
                    context: context,
                    builder: (_) => Align(
                      alignment: Alignment.centerRight,
                      child: Material(child: RecipientDetailDrawer(recipientId: r['id'].toString(), canManage: canManage, onChanged: onChanged)),
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _topInstCard(XpThemeColors c, String title, List<dynamic> items, LeaderboardXpNotifier notifier) {
    return XpSectionCard(
      title: title,
      trailing: TextButton(onPressed: () => notifier.setTab(1, recipientOverride: 'INSTITUTION'), child: const Text('View All →', style: TextStyle(fontSize: 11))),
      child: items.isEmpty
          ? Text('No institutions ranked yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
          : Column(
              children: items.asMap().entries.map((entry) {
                final idx = entry.key;
                final r = entry.value as Map;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(radius: 13, backgroundColor: c.paleSurface, child: Text('${idx + 1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.primary))),
                  title: Text(r['name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                  subtitle: Text('${r['participant_count'] ?? 0} users • Norm: ${r['normalized_score'] ?? 0}', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                  trailing: Text('${formatXpNumber(r['total_xp'] as num?)} XP', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.indigo)),
                );
              }).toList(),
            ),
    );
  }
}

class _GlobalFilterBar extends StatelessWidget {
  final LeaderboardXpState state;
  final LeaderboardXpNotifier notifier;

  const _GlobalFilterBar({required this.state, required this.notifier});

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final cats = state.options.lookup('XP_ACTIVITY_CATEGORY');
    final recTypes = state.options.lookup('RECIPIENT_TYPE');

    return XpSectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.filter_alt_outlined, size: 17, color: XpPalette.primary),
              const SizedBox(width: 6),
              Text('Global Filters:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: c.textPrimary)),
            ],
          ),
          if (state.options.institutions.length > 1)
            XpFilterDropdown<String>(
              label: 'Institution',
              icon: Icons.domain_rounded,
              value: state.institutionId,
              items: [
                const DropdownMenuItem(value: null, child: Text('All Institutions')),
                ...state.options.institutions.map((i) => DropdownMenuItem(value: i['id']?.toString(), child: Text(i['name']?.toString() ?? ''))),
              ],
              onChanged: (v) => notifier.updateFilters(institutionId: v, clearInstitution: v == null),
            ),
          if (state.options.campuses.isNotEmpty)
            XpFilterDropdown<String>(
              label: 'Campus',
              icon: Icons.location_city_rounded,
              value: state.campusId,
              items: [
                const DropdownMenuItem(value: null, child: Text('All Campuses')),
                ...state.options.campuses.map((cm) => DropdownMenuItem(value: cm['id']?.toString(), child: Text(cm['name']?.toString() ?? ''))),
              ],
              onChanged: (v) => notifier.updateFilters(campusId: v, clearCampus: v == null),
            ),
          XpFilterDropdown<String>(
            label: 'Recipient',
            icon: Icons.people_outline_rounded,
            value: state.recipientSubTab,
            items: [
              const DropdownMenuItem(value: 'ALL', child: Text('All Recipients')),
              ...recTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))),
            ],
            onChanged: (v) => notifier.setRecipientSubTab(v ?? 'ALL'),
          ),
          if (state.options.classes.isNotEmpty)
            XpFilterDropdown<String>(
              label: 'Class',
              icon: Icons.class_outlined,
              value: state.className,
              items: [
                const DropdownMenuItem(value: null, child: Text('All Classes')),
                ...state.options.classes.map((cl) => DropdownMenuItem(value: cl['name']?.toString(), child: Text(cl['name']?.toString() ?? ''))),
              ],
              onChanged: (v) => notifier.updateFilters(className: v, clearClass: v == null),
            ),
          if (cats.isNotEmpty)
            XpFilterDropdown<String>(
              label: 'XP Category',
              icon: Icons.category_outlined,
              value: state.categoryCode,
              items: [
                const DropdownMenuItem(value: null, child: Text('All Categories')),
                ...cats.map((ct) => DropdownMenuItem(value: ct.code, child: Text(ct.label))),
              ],
              onChanged: (v) => notifier.updateFilters(categoryCode: v, clearCategory: v == null),
            ),
          XpClearFiltersButton(
            hasActiveFilters: state.hasActiveFilters,
            onPressed: () => notifier.resetFilters(),
          ),
        ],
      ),
    );
  }
}
