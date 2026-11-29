import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../services/leaderboard_xp_api_service.dart';
import '../widgets/xp_dialogs_and_drawers.dart';
import '../widgets/xp_theme_and_header.dart';

class LeaderboardTab extends ConsumerStatefulWidget {
  final bool canManage;
  final VoidCallback onChanged;

  const LeaderboardTab({super.key, required this.canManage, required this.onChanged});

  @override
  ConsumerState<LeaderboardTab> createState() => _LeaderboardTabState();
}

class _LeaderboardTabState extends ConsumerState<LeaderboardTab> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final data = state.leaderboardData;
    final items = (data['items'] as List?) ?? [];
    final total = (data['total_records'] as num?)?.toInt() ?? 0;
    final rType = (data['recipient_type']?.toString() ?? state.recipientSubTab).toUpperCase();
    final isInstitution = rType == 'INSTITUTION';
    final isStaffContext = rType == 'TEACHER' || rType == 'NON_TEACHING_STAFF' || rType == 'STAFF_ALL';
    if (state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
          _searchCtrl.clear();
        }
      });
    }

    final ov = state.overviewData;
    final kpis = Map<String, dynamic>.from((ov['kpis'] as Map?) ?? {});
    final activeComps = (ov['active_competitions'] as List?) ?? [];
    final recentGoals = (ov['recent_goals'] as List?) ?? [];
    final byCat = ((ov['distributions'] as Map?)?['by_category'] as List?) ?? [];
    final topRec = items.isNotEmpty ? Map<String, dynamic>.from(items.first as Map) : null;

    final periods = state.options.lookup('RANKING_PERIOD');
    final cats = state.options.lookup('XP_ACTIVITY_CATEGORY');
    final depts = state.options.lookup('DEPARTMENT');
    final levelNames = state.options.levels.map((l) => l['level_name']?.toString() ?? '').where((e) => e.isNotEmpty).toSet().toList();

    final pad = MediaQuery.sizeOf(context).width < 680 ? 12.0 : 18.0;
    return SingleChildScrollView(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top 6-Card Bento KPI Strip (Single sleek 80px row on Desktop)
          XpResponsiveKpiGrid(
            desktopCols: 6,
            tabletCols: 3,
            mobileCols: 2,
            cardHeight: 80,
            children: [
              XpRankSpotlightCard(
                badge: isInstitution ? '#1 Institution' : (isStaffContext ? '#1 Staff Rank' : '#1 Student'),
                name: topRec?['full_name']?.toString() ?? topRec?['name']?.toString() ?? 'Top Leader',
                meta: isInstitution
                    ? 'Norm: ${topRec?['normalized_score'] ?? 0}'
                    : (topRec?['class']?.toString() ?? topRec?['department']?.toString() ?? 'Leader'),
                xpText: '${formatXpNumber(topRec?['total_xp'] as num?)} XP',
                onTap: (!isInstitution && topRec != null)
                    ? () => _openInspector(context, topRec['id'].toString())
                    : null,
              ),
              XpKpiCard(
                label: isInstitution ? 'Institutions Ranked' : 'Active Participants',
                value: '$total',
                icon: Icons.groups_rounded,
                accentColor: XpPalette.purple,
              ),
              XpKpiCard(
                label: 'XP Growth (30d)',
                value: kpis['xp_growth_pct'] != null ? '${kpis['xp_growth_pct']}%' : formatXpNumber(kpis['total_xp_issued'] as num?),
                subText: 'vs Previous Period',
                icon: Icons.trending_up_rounded,
                accentColor: XpPalette.emerald,
              ),
              XpKpiCard(
                label: 'Active Competitions',
                value: '${kpis['active_competitions'] ?? activeComps.length}',
                icon: Icons.emoji_events_rounded,
                accentColor: XpPalette.amber,
                onTap: () => notifier.setTab(2),
              ),
              XpKpiCard(
                label: 'Badges Unlocked',
                value: '${kpis['achievements_unlocked'] ?? 0}',
                icon: Icons.verified_rounded,
                accentColor: XpPalette.indigo,
                onTap: () => notifier.setTab(4),
              ),
              XpKpiCard(
                label: 'Participation Rate',
                value: '${kpis['participation_rate'] ?? 0}%',
                icon: Icons.pie_chart_rounded,
                accentColor: XpPalette.cyan,
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Main 2-Column Layout (Left ~68% Leaderboard + Insights | Right ~32% Live Sidebar)
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1040;
              final leftColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isStaffContext)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.paleSurface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.blueBorder),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Icon(Icons.balance_rounded, color: XpPalette.primary, size: 18),
                          Text('Role-Scoped Staff Ranking (Separate Evaluation Rules):',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: c.textPrimary)),
                          XpPillToggle(label: 'Teachers & Academic', selected: rType == 'TEACHER', onTap: () => notifier.setRecipientSubTab('TEACHER')),
                          XpPillToggle(label: 'Non-Teaching & Ops Staff', selected: rType == 'NON_TEACHING_STAFF', onTap: () => notifier.setRecipientSubTab('NON_TEACHING_STAFF')),
                          XpPillToggle(label: 'Combined Staff Directory', selected: rType == 'STAFF_ALL', onTap: () => notifier.setRecipientSubTab('STAFF_ALL')),
                        ],
                      ),
                    ),

                  if (isInstitution)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(gradient: XpPalette.heroGradient, borderRadius: BorderRadius.circular(14)),
                      child: const Row(
                        children: [
                          Icon(Icons.domain_verification_rounded, color: Colors.white),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Institution Fair-Play Normalization Active: Schools are ranked by per-capita XP + achievement & OKR weighting rather than raw headcount.',
                              style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Filter & Sort Toolbar Card (Theme-Proof!)
                  XpSectionCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            XpPillToggle(label: 'Overall XP', selected: state.sortMode == 'total_xp', icon: Icons.leaderboard_rounded, onTap: () => notifier.updateFilters(sortMode: 'total_xp')),
                            XpPillToggle(label: 'Top Improvers (7d)', selected: state.sortMode == 'improvers', icon: Icons.trending_up_rounded, onTap: () => notifier.updateFilters(sortMode: 'improvers')),
                            XpPillToggle(label: 'Most Consistent', selected: state.sortMode == 'consistent', icon: Icons.local_fire_department_rounded, onTap: () => notifier.updateFilters(sortMode: 'consistent')),
                            XpFilterDropdown<String>(
                              label: 'Sort By',
                              icon: Icons.sort_rounded,
                              value: state.sortBy,
                              items: isInstitution
                                  ? const [
                                      DropdownMenuItem(value: 'rank', child: Text('Rank')),
                                      DropdownMenuItem(value: 'name', child: Text('Institution Name')),
                                      DropdownMenuItem(value: 'normalized_score', child: Text('Normalized Score')),
                                      DropdownMenuItem(value: 'total_xp', child: Text('Total XP Pool')),
                                      DropdownMenuItem(value: 'participation', child: Text('Participation %')),
                                    ]
                                  : const [
                                      DropdownMenuItem(value: 'rank', child: Text('Rank')),
                                      DropdownMenuItem(value: 'name', child: Text('Participant Name')),
                                      DropdownMenuItem(value: 'class', child: Text('Class / Dept')),
                                      DropdownMenuItem(value: 'level', child: Text('Level Tier')),
                                      DropdownMenuItem(value: 'badges', child: Text('Badges / Comp')),
                                      DropdownMenuItem(value: 'total_xp', child: Text('Total XP')),
                                    ],
                              onChanged: (v) {
                                if (v != null) {
                                  notifier.updateFilters(
                                    sortBy: v,
                                    sortOrder: (v == 'rank' || v == 'name' || v == 'class') ? 'ASC' : 'DESC',
                                  );
                                }
                              },
                            ),
                            IconButton(
                              tooltip: state.sortOrder == 'ASC' ? 'Ascending Order (tap to reverse)' : 'Descending Order (tap to reverse)',
                              onPressed: () => notifier.toggleSort(state.sortBy),
                              icon: Icon(
                                state.sortOrder == 'ASC' ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                                size: 18,
                                color: XpPalette.primary,
                              ),
                              style: IconButton.styleFrom(
                                backgroundColor: c.paleSurface,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: c.blueBorder)),
                              ),
                            ),
                            if (widget.canManage && !isInstitution)
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await LeaderboardXpApiService.instance.captureSnapshot(periodCode: state.period);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rank snapshot captured!')));
                                    widget.onChanged();
                                  }
                                },
                                icon: const Icon(Icons.camera_alt_outlined, size: 15),
                                label: const Text('Snapshot', style: TextStyle(fontSize: 12)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (!isInstitution && rType == 'STUDENT' && state.options.classes.isNotEmpty)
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
                            if (!isInstitution && rType != 'STUDENT' && depts.isNotEmpty)
                              XpFilterDropdown<String>(
                                label: 'Department',
                                icon: Icons.apartment_rounded,
                                value: state.department,
                                items: [
                                  const DropdownMenuItem(value: null, child: Text('All Departments')),
                                  ...depts.map((d) => DropdownMenuItem(value: d.label, child: Text(d.label))),
                                ],
                                onChanged: (v) => notifier.updateFilters(department: v, clearDepartment: v == null),
                              ),
                            if (!isInstitution && cats.isNotEmpty)
                              XpFilterDropdown<String>(
                                label: 'Category',
                                icon: Icons.category_outlined,
                                value: state.categoryCode,
                                items: [
                                  const DropdownMenuItem(value: null, child: Text('All Categories')),
                                  ...cats.map((ct) => DropdownMenuItem(value: ct.code, child: Text(ct.label))),
                                ],
                                onChanged: (v) => notifier.updateFilters(categoryCode: v, clearCategory: v == null),
                              ),
                            if (!isInstitution && levelNames.isNotEmpty)
                              XpFilterDropdown<String>(
                                label: 'Level',
                                icon: Icons.workspace_premium_outlined,
                                value: state.levelName,
                                items: [
                                  const DropdownMenuItem(value: null, child: Text('All Levels')),
                                  ...levelNames.map((l) => DropdownMenuItem(value: l, child: Text(l))),
                                ],
                                onChanged: (v) => notifier.updateFilters(levelName: v, clearLevel: v == null),
                              ),
                            if (periods.isNotEmpty)
                              XpFilterDropdown<String>(
                                label: 'Period',
                                icon: Icons.date_range_rounded,
                                value: state.period,
                                items: periods.map((p) => DropdownMenuItem(value: p.code, child: Text(p.label))).toList(),
                                onChanged: (v) => notifier.updateFilters(period: v ?? 'CURRENT_TERM'),
                              ),
                            XpSearchField(
                              controller: _searchCtrl,
                              hintText: 'Search name, ID, dept...',
                              onSubmitted: (v) => notifier.updateFilters(searchQuery: v.trim()),
                            ),
                            XpClearFiltersButton(
                              hasActiveFilters: state.hasActiveFilters || state.sortBy != 'rank' || state.sortMode != 'total_xp',
                              onPressed: () {
                                _searchCtrl.clear();
                                notifier.resetFilters();
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Ranked Leaderboard Standings (Mobile Cards on <680px, Full-Width DataTable on Tablet/Desktop)
                  XpSectionCard(
                    title: isInstitution
                        ? 'Institutional Rankings ($total)'
                        : '${state.options.labelFor('RECIPIENT_TYPE', rType)} Standings ($total)',
                    titleIcon: Icons.emoji_events_rounded,
                    trailing: Text('Page ${state.page}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textSecondary)),
                    child: items.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 36),
                            child: Center(child: Text('No ranked participants match these filters.', style: TextStyle(color: c.textMuted))),
                          )
                        : LayoutBuilder(
                            builder: (ctxTbl, tblCons) {
                              if (tblCons.maxWidth < 680) {
                                return Column(
                                  children: items.map((r) {
                                    final row = r as Map;
                                    final rank = (row['rank'] as num?)?.toInt() ?? 0;
                                    if (isInstitution) {
                                      return Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                                        child: Row(
                                          children: [
                                            _rankBadge(c, rank),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(row['name']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: c.textPrimary)),
                                                  Text('${row['student_count'] ?? 0} students • Norm ${row['normalized_score'] ?? 0} pts', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                                  const SizedBox(height: 4),
                                                  XpLevelPill(
                                                    levelName: row['level_name']?.toString() ?? 'Emerging Campus',
                                                    badgeIcon: row['level_icon']?.toString(),
                                                    badgeColor: row['level_color']?.toString(),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Text('${formatXpNumber(row['total_xp'] as num?)} XP', style: const TextStyle(fontWeight: FontWeight.w900, color: XpPalette.primary)),
                                          ],
                                        ),
                                      );
                                    }
                                    return InkWell(
                                      onTap: () => _openInspector(context, row['id'].toString()),
                                      child: Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.all(11),
                                        decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                                        child: Row(
                                          children: [
                                            _rankBadge(c, rank),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(row['full_name']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                                                  Text('${row['class'] ?? row['department'] ?? row['role'] ?? ''} • Streak ${row['learning_streak'] ?? 0}d',
                                                      style: TextStyle(fontSize: 10.5, color: c.textSecondary), overflow: TextOverflow.ellipsis),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Column(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                                children: [
                                                  Text('${formatXpNumber(row['total_xp'] as num?)} XP', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5, color: XpPalette.primary)),
                                                  const SizedBox(height: 3),
                                                  XpLevelPill(
                                                    levelName: row['level_name']?.toString() ?? 'Bronze',
                                                    badgeIcon: row['level_icon']?.toString(),
                                                    badgeColor: row['level_color']?.toString(),
                                                  ),
                                                ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                );
                              }
                              return SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(minWidth: tblCons.maxWidth),
                                  child: isInstitution
                                      ? _buildInstitutionTable(c, state, notifier, items)
                                      : _buildIndividualTable(context, c, state, notifier, items),
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 12),

                  // Enterprise Grid Pagination & Records-Per-Page Bar
                  XpGridPaginationBar(
                    page: state.page,
                    pageSize: state.pageSize,
                    currentItemCount: items.length,
                    totalRecords: total,
                    isLoading: state.isLoadingTab,
                    onPageChanged: (p) => notifier.updateFilters(page: p),
                    onPageSizeChanged: (sz) => notifier.updateFilters(pageSize: sz, page: 1),
                  ),
                  const SizedBox(height: 16),

                  // Bottom Insights & Radar Analytics Row
                  LayoutBuilder(
                    builder: (ctx2, cons2) {
                      final narrow2 = cons2.maxWidth < 720;
                      final radarCard = XpSectionCard(
                        title: 'Performance Radar Insights',
                        titleIcon: Icons.radar_rounded,
                        child: XpRadarInsightsChart(
                          metrics: [
                            (label: 'Academic', primary: (topRec?['cat1_xp'] as num?)?.toDouble().clamp(20, 96) ?? 78, benchmark: 64),
                            (label: 'Assignments', primary: (topRec?['cat2_xp'] as num?)?.toDouble().clamp(20, 95) ?? 72, benchmark: 60),
                            (label: 'Consistency', primary: ((topRec?['learning_streak'] as num?)?.toDouble() ?? 5) * 10 + 40, benchmark: 58),
                            (label: 'Competitions', primary: ((topRec?['competitions_count'] as num?)?.toDouble() ?? 2) * 15 + 45, benchmark: 55),
                            (label: 'Badges', primary: ((topRec?['achievements_count'] as num?)?.toDouble() ?? 3) * 14 + 42, benchmark: 52),
                          ],
                        ),
                      );
                      final improversCard = XpSectionCard(
                        title: 'Top Movers (Last 7 Days)',
                        titleIcon: Icons.rocket_launch_rounded,
                        child: Column(
                          children: items.take(4).map((it) {
                            final row = it as Map;
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                radius: 15,
                                backgroundColor: XpPalette.emerald.withValues(alpha: 0.16),
                                child: Text('#${row['rank']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.emerald)),
                              ),
                              title: Text(row['full_name']?.toString() ?? row['name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                              subtitle: Text(row['class']?.toString() ?? row['department']?.toString() ?? row['institution_type']?.toString() ?? '', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                              trailing: Text('+${formatXpNumber(row['xp_7d'] as num? ?? row['gain_30d'] as num?)} XP', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: XpPalette.emerald)),
                            );
                          }).toList(),
                        ),
                      );
                      if (narrow2) return Column(children: [improversCard, const SizedBox(height: 12), radarCard]);
                      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: improversCard), const SizedBox(width: 14), Expanded(child: radarCard)]);
                    },
                  ),
                ],
              );

              final rightSidebar = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  XpFeaturedHeroCard(
                    badge: 'LIVE COMPETITIONS',
                    title: activeComps.isNotEmpty ? (activeComps.first['title']?.toString() ?? 'Institutional Challenge') : 'Live XP Challenges',
                    subtitle: activeComps.isNotEmpty ? '${activeComps.first['participants_count'] ?? 0} participants competing right now' : 'Join active events to boost your ranking!',
                    meta: activeComps.isNotEmpty ? 'Up to +${activeComps.first['max_xp'] ?? 0} XP' : 'Competitions Open',
                    ctaLabel: 'View All Competitions →',
                    emoji: '🚀',
                    onPressed: () => notifier.setTab(2),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'XP Breakdown',
                    titleIcon: Icons.donut_large_rounded,
                    child: XpDonutChart(
                      centerValue: formatXpNumber(kpis['total_xp_issued'] as num?),
                      centerLabel: 'Total XP',
                      slices: List.generate(byCat.length, (i) {
                        final r = byCat[i] as Map;
                        return (
                          label: state.options.labelFor('XP_ACTIVITY_CATEGORY', r['category']?.toString()),
                          value: (r['total_xp'] as num?)?.toDouble() ?? 0.0,
                          color: XpPalette.chartColors[i % XpPalette.chartColors.length],
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'Active Goals & OKRs',
                    titleIcon: Icons.track_changes_rounded,
                    trailing: TextButton(onPressed: () => notifier.setTab(3), child: const Text('View All →', style: TextStyle(fontSize: 11))),
                    child: recentGoals.isEmpty
                        ? Text('No goals tracked yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: recentGoals.take(4).map((g) {
                              final gp = (g['progress_pct'] as num?)?.toDouble() ?? 0.0;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(child: Text(g['title']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis)),
                                        Text('${gp.round()}%', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.primary)),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    XpProgressBar(pct: gp, color: XpPalette.primary, height: 6),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );

              if (!wide) {
                return Column(children: [leftColumn, const SizedBox(height: 16), rightSidebar]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: leftColumn),
                  const SizedBox(width: 16),
                  SizedBox(width: 340, child: rightSidebar),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  void _openInspector(BuildContext context, String recipientId) {
    showDialog(
      context: context,
      builder: (_) => Align(
        alignment: Alignment.centerRight,
        child: Material(child: RecipientDetailDrawer(recipientId: recipientId, canManage: widget.canManage, onChanged: widget.onChanged)),
      ),
    );
  }

  Widget _buildInstitutionTable(
    XpThemeColors c,
    LeaderboardXpState state,
    LeaderboardXpNotifier notifier,
    List<dynamic> items,
  ) {
    final hdrStyle = TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: c.textSecondary);
    final cellStyle = TextStyle(fontSize: 12.5, color: c.textPrimary);
    return DataTable(
      columnSpacing: 16,
      horizontalMargin: 14,
      headingRowColor: WidgetStateProperty.all(c.paleSurface),
      headingTextStyle: hdrStyle,
      dataTextStyle: cellStyle,
      columns: [
        DataColumn(label: XpSortableHeader(label: 'Rank', sortKey: 'rank', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('rank', defaultOrder: 'ASC'))),
        DataColumn(label: XpSortableHeader(label: 'Institution', sortKey: 'name', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('name', defaultOrder: 'ASC'))),
        DataColumn(label: XpSortableHeader(label: 'Type', sortKey: 'type', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('type', defaultOrder: 'ASC'))),
        DataColumn(label: XpSortableHeader(label: 'Tier', sortKey: 'level', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('level', defaultOrder: 'DESC'))),
        DataColumn(label: XpSortableHeader(label: 'Students / Staff', sortKey: 'students', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('students', defaultOrder: 'DESC'))),
        DataColumn(label: XpSortableHeader(label: 'Participation', sortKey: 'participation', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('participation', defaultOrder: 'DESC'))),
        DataColumn(label: XpSortableHeader(label: 'Normalized Score', sortKey: 'normalized_score', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('normalized_score', defaultOrder: 'DESC'))),
        DataColumn(label: XpSortableHeader(label: 'Total XP Pool', sortKey: 'total_xp', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('total_xp', defaultOrder: 'DESC'))),
      ],
      rows: items.map((r) {
        final rank = (r['rank'] as num?)?.toInt() ?? 0;
        return DataRow(cells: [
          DataCell(_rankBadge(c, rank)),
          DataCell(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(r['name']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
              Text(r['region']?.toString() ?? '', style: TextStyle(fontSize: 10, color: c.textMuted)),
            ],
          )),
          DataCell(Text(r['institution_type']?.toString() ?? '')),
          DataCell(XpLevelPill(
            levelName: r['level_name']?.toString() ?? 'Emerging Campus',
            badgeIcon: r['level_icon']?.toString(),
            badgeColor: r['level_color']?.toString(),
          )),
          DataCell(Text('${r['student_count'] ?? 0} / ${r['staff_count'] ?? 0}')),
          DataCell(Text('${r['participation_rate'] ?? 0}%', style: const TextStyle(fontWeight: FontWeight.w700, color: XpPalette.emerald))),
          DataCell(Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
            child: Text('${r['normalized_score'] ?? 0} pts', style: TextStyle(fontWeight: FontWeight.w900, color: c.isDark ? const Color(0xFF93C5FD) : XpPalette.indigo)),
          )),
          DataCell(Text('${formatXpNumber(r['total_xp'] as num?)} XP', style: const TextStyle(fontWeight: FontWeight.w800, color: XpPalette.primary))),
        ]);
      }).toList(),
    );
  }

  Widget _buildIndividualTable(
    BuildContext context,
    XpThemeColors c,
    LeaderboardXpState state,
    LeaderboardXpNotifier notifier,
    List<dynamic> items,
  ) {
    final hdrStyle = TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: c.textSecondary);
    final cellStyle = TextStyle(fontSize: 12.5, color: c.textPrimary);
    return DataTable(
      columnSpacing: 16,
      horizontalMargin: 12,
      headingRowColor: WidgetStateProperty.all(c.paleSurface),
      headingTextStyle: hdrStyle,
      dataTextStyle: cellStyle,
      columns: [
        DataColumn(label: XpSortableHeader(label: 'Rank', sortKey: 'rank', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('rank', defaultOrder: 'ASC'))),
        DataColumn(label: XpSortableHeader(label: 'Participant', sortKey: 'name', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('name', defaultOrder: 'ASC'))),
        DataColumn(label: XpSortableHeader(label: 'Class / Dept', sortKey: 'class', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('class', defaultOrder: 'ASC'))),
        DataColumn(label: XpSortableHeader(label: 'Level', sortKey: 'level', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('level', defaultOrder: 'DESC'))),
        DataColumn(label: Text('XP Breakdown', style: hdrStyle)),
        DataColumn(label: XpSortableHeader(label: 'Badges / Comp', sortKey: 'badges', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('badges', defaultOrder: 'DESC'))),
        DataColumn(label: XpSortableHeader(label: 'Total XP', sortKey: 'total_xp', activeSortBy: state.sortBy, sortOrder: state.sortOrder, onTap: () => notifier.toggleSort('total_xp', defaultOrder: 'DESC'))),
        DataColumn(label: Text('Actions', style: hdrStyle)),
      ],
      rows: items.map((r) {
        final rank = (r['rank'] as num?)?.toInt() ?? 0;
        final prevRank = (r['prev_rank'] as num?)?.toInt();
        final delta = prevRank != null ? (prevRank - rank) : 0;
        return DataRow(cells: [
          DataCell(Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _rankBadge(c, rank),
              if (delta != 0)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    delta > 0 ? '▲$delta' : '▼${delta.abs()}',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: delta > 0 ? XpPalette.emerald : XpPalette.rose),
                  ),
                ),
            ],
          )),
          DataCell(Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: XpPalette.indigo.withValues(alpha: 0.18),
                child: Text(
                  (r['full_name']?.toString() ?? 'U').substring(0, 1).toUpperCase(),
                  style: TextStyle(fontWeight: FontWeight.w800, color: c.isDark ? const Color(0xFFA5B4FC) : XpPalette.indigo, fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(r['full_name']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: c.textPrimary)),
                  Text('${r['role'] ?? ''} • Streak: ${r['learning_streak'] ?? 0}d', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                ],
              ),
            ],
          )),
          DataCell(Text(r['class']?.toString() ?? r['department']?.toString() ?? r['designation']?.toString() ?? 'General', style: TextStyle(fontSize: 12, color: c.textPrimary))),
          DataCell(XpLevelPill(
            levelName: r['level_name']?.toString() ?? 'Bronze',
            badgeIcon: r['level_icon']?.toString(),
            badgeColor: r['level_color']?.toString(),
          )),
          DataCell(Text('A:${r['cat1_xp'] ?? 0} | C:${r['cat2_xp'] ?? 0} | G:${r['cat3_xp'] ?? 0}', style: TextStyle(fontSize: 11, color: c.textSecondary))),
          DataCell(Text('🏅 ${r['achievements_count'] ?? 0} • 🏆 ${r['competitions_count'] ?? 0}', style: TextStyle(fontSize: 12, color: c.textPrimary))),
          DataCell(Text('${formatXpNumber(r['total_xp'] as num?)} XP', style: const TextStyle(fontFamily: AppFonts.heading, fontWeight: FontWeight.w900, color: XpPalette.primary))),
          DataCell(Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => _openInspector(context, r['id'].toString()),
                child: const Text('Inspect', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
              if (widget.canManage)
                IconButton(
                  tooltip: 'Award / Deduct XP',
                  icon: const Icon(Icons.bolt_rounded, color: XpPalette.amber, size: 18),
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => ManualAwardXpDialog(
                      options: ref.read(leaderboardXpProvider).options,
                      initialRecipientId: r['id'].toString(),
                      onSaved: widget.onChanged,
                    ),
                  ),
                ),
            ],
          )),
        ]);
      }).toList(),
    );
  }

  Widget _rankBadge(XpThemeColors c, int rank) {
    if (rank == 1) return const Text('🥇 #1', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13));
    if (rank == 2) return const Text('🥈 #2', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13));
    if (rank == 3) return const Text('🥉 #3', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13));
    return Text('#$rank', style: TextStyle(fontWeight: FontWeight.w800, color: c.textSecondary));
  }
}
