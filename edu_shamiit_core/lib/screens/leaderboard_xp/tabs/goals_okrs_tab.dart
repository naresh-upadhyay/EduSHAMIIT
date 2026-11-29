import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../services/leaderboard_xp_api_service.dart';
import '../widgets/xp_goal_reward_dialogs.dart';
import '../widgets/xp_theme_and_header.dart';

class GoalsOkrsTab extends ConsumerStatefulWidget {
  final bool canManage;
  final VoidCallback onChanged;

  const GoalsOkrsTab({super.key, required this.canManage, required this.onChanged});

  @override
  ConsumerState<GoalsOkrsTab> createState() => _GoalsOkrsTabState();
}

class _GoalsOkrsTabState extends ConsumerState<GoalsOkrsTab> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _deleteGoal(String goalId, String title) async {
    final ok = await showXpConfirmReasonDialog(
      context,
      title: 'Delete Goal / OKR',
      message: 'Permanently delete objective "$title" and its Key Results?',
      confirmLabel: 'Delete Goal',
      icon: Icons.delete_forever_rounded,
    );
    if (ok != null) {
      await LeaderboardXpApiService.instance.deleteGoal(goalId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Goal deleted.')));
        widget.onChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final data = state.goalsData;
    final items = (data['items'] as List?) ?? [];
    final totalRecords = (data['total_records'] as num?)?.toInt() ?? items.length;
    final stats = Map<String, dynamic>.from((data['stats'] as Map?) ?? {});
    if (state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) _searchCtrl.clear();
      });
    }
    final featured = items.isNotEmpty ? Map<String, dynamic>.from(items.first as Map) : null;
    final trends = (state.analyticsData['trends'] as List?) ?? [];
    final topPerformers = (state.leaderboardData['items'] as List?) ?? [];

    final goalCats = state.options.lookup('GOAL_CATEGORY');
    final goalStatuses = state.options.lookup('GOAL_STATUS');

    final onTrack = items.where((g) => g['status_code'] == 'ON_TRACK').length.toDouble();
    final inProg = items.where((g) => g['status_code'] == 'IN_PROGRESS').length.toDouble();
    final atRisk = (stats['at_risk_goals'] as num?)?.toDouble() ?? 0.0;
    final completed = (stats['achieved_goals'] as num?)?.toDouble() ?? 0.0;

    final pad = MediaQuery.sizeOf(context).width < 680 ? 12.0 : 18.0;
    return SingleChildScrollView(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Compact 5-KPI Executive Strip (78px height)
          XpResponsiveKpiGrid(
            desktopCols: 5,
            tabletCols: 3,
            mobileCols: 2,
            cardHeight: 78,
            children: [
              XpKpiCard(label: 'Active OKRs', value: '${stats['active_okrs'] ?? 0}', icon: Icons.track_changes_rounded, accentColor: XpPalette.indigo),
              XpKpiCard(label: 'Total Goals', value: '${stats['total_goals'] ?? 0}', icon: Icons.flag_rounded, accentColor: XpPalette.primary),
              XpKpiCard(label: 'Achieved Goals', value: '${stats['achieved_goals'] ?? 0}', icon: Icons.check_circle_rounded, accentColor: XpPalette.emerald),
              XpKpiCard(label: 'At Risk / Overdue', value: '${(stats['at_risk_goals'] as num? ?? 0) + (stats['overdue_goals'] as num? ?? 0)}', icon: Icons.warning_amber_rounded, accentColor: XpPalette.rose),
              XpKpiCard(label: 'Avg Completion', value: '${stats['avg_progress'] ?? 0}%', subText: '${formatXpNumber(stats['total_xp_pool'] as num?)} XP Pool', icon: Icons.trending_up_rounded, accentColor: XpPalette.amber),
            ],
          ),
          const SizedBox(height: 14),

          // Filter & Create Bar
          XpSectionCard(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (goalStatuses.isNotEmpty)
                  XpFilterDropdown<String>(
                    label: 'Status',
                    icon: Icons.flag_outlined,
                    value: state.statusFilter,
                    items: [
                      const DropdownMenuItem(value: 'ALL', child: Text('All Statuses')),
                      ...goalStatuses.map((s) => DropdownMenuItem(value: s.code, child: Text(s.label))),
                    ],
                    onChanged: (v) => notifier.updateFilters(statusFilter: v ?? 'ALL'),
                  ),
                if (goalCats.isNotEmpty)
                  XpFilterDropdown<String>(
                    label: 'Category',
                    icon: Icons.category_outlined,
                    value: state.categoryCode,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('All Categories')),
                      ...goalCats.map((ct) => DropdownMenuItem(value: ct.code, child: Text(ct.label))),
                    ],
                    onChanged: (v) => notifier.updateFilters(categoryCode: v, clearCategory: v == null),
                  ),
                XpSearchField(
                  controller: _searchCtrl,
                  hintText: 'Search goals or OKRs...',
                  onSubmitted: (v) => notifier.updateFilters(searchQuery: v.trim()),
                ),
                XpFilterDropdown<String>(
                  label: 'Sort By',
                  icon: Icons.sort_rounded,
                  value: ['featured', 'title', 'progress', 'xp_reward', 'end_date', 'status'].contains(state.sortBy)
                      ? state.sortBy
                      : 'featured',
                  items: const [
                    DropdownMenuItem(value: 'featured', child: Text('Featured First')),
                    DropdownMenuItem(value: 'title', child: Text('Goal Title')),
                    DropdownMenuItem(value: 'progress', child: Text('Progress %')),
                    DropdownMenuItem(value: 'xp_reward', child: Text('XP Reward')),
                    DropdownMenuItem(value: 'end_date', child: Text('Due Date')),
                    DropdownMenuItem(value: 'status', child: Text('Status')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      notifier.updateFilters(sortBy: v, sortOrder: (v == 'title' || v == 'end_date' || v == 'status') ? 'ASC' : 'DESC');
                    }
                  },
                ),
                IconButton(
                  tooltip: state.sortOrder == 'ASC' ? 'Ascending' : 'Descending',
                  onPressed: () => notifier.toggleSort(state.sortBy),
                  icon: Icon(
                    state.sortOrder == 'ASC' ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                    size: 18,
                    color: XpPalette.primary,
                  ),
                ),
                XpClearFiltersButton(
                  hasActiveFilters: state.hasActiveFilters || state.sortBy != 'featured',
                  onPressed: () {
                    _searchCtrl.clear();
                    notifier.resetFilters();
                  },
                ),
                if (widget.canManage)
                  ElevatedButton.icon(
                    onPressed: () => showDialog(
                      context: context,
                      builder: (_) => CreateGoalDialog(
                        options: state.options,
                        initialRecipientType: state.recipientSubTab,
                        onCreated: widget.onChanged,
                      ),
                    ),
                    icon: const Icon(Icons.add_task_rounded, size: 17),
                    label: const Text('Create Goal / OKR'),
                    style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Main 2-Column OKRs Workspace (Left 68% OKRs List | Right 32% Donut, Trend, Top Performers)
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1020;
              final leftMain = items.isEmpty
                  ? XpSectionCard(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: Text('No Goals or OKRs match these filters.', style: TextStyle(color: c.textMuted))),
                      ),
                    )
                  : Column(
                      children: items.map((g) {
                        final goal = g as Map;
                        final pct = (goal['progress_pct'] as num?)?.toDouble() ?? 0.0;
                        final krs = (goal['key_results'] as List?) ?? [];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: XpSectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.blueBorder)),
                                      child: Center(child: Text(xpSafeEmoji(goal['icon']?.toString(), '🎯'), style: const TextStyle(fontSize: 18))),
                                    ),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(maxWidth: constraints.maxWidth < 680 ? constraints.maxWidth - 90 : 380),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(goal['title']?.toString() ?? '', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 14, fontWeight: FontWeight.w800, color: c.textPrimary)),
                                          Text(
                                            '${goal['category_code'] ?? ''} • Owner: ${goal['owner_name'] ?? 'Admin'} • Due: ${goal['end_date'] ?? '-'} • +${goal['xp_reward'] ?? 0} XP',
                                            style: TextStyle(fontSize: 11, color: c.textSecondary),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    XpStatusPill(status: goal['status_code']?.toString() ?? 'IN_PROGRESS'),
                                    OutlinedButton.icon(
                                      onPressed: () async {
                                        await LeaderboardXpApiService.instance.syncGoalFromErp(goal['id'].toString());
                                        widget.onChanged();
                                      },
                                      icon: const Icon(Icons.sync_rounded, size: 14),
                                      label: const Text('ERP Sync', style: TextStyle(fontSize: 11)),
                                    ),
                                    ElevatedButton(
                                      onPressed: () => _openGoalDrawer(goal['id'].toString()),
                                      style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                                      child: const Text('Open', style: TextStyle(fontSize: 11)),
                                    ),
                                    if (widget.canManage)
                                      PopupMenuButton<String>(
                                        color: c.surface,
                                        onSelected: (act) {
                                          if (act == 'edit') {
                                            showDialog(
                                              context: context,
                                              builder: (_) => CreateGoalDialog(
                                                options: state.options,
                                                initialRecipientType: goal['recipient_type_code']?.toString() ?? 'STUDENT',
                                                existingGoal: Map<String, dynamic>.from(goal),
                                                onCreated: widget.onChanged,
                                              ),
                                            );
                                          } else if (act == 'delete') {
                                            _deleteGoal(goal['id'].toString(), goal['title']?.toString() ?? '');
                                          }
                                        },
                                        itemBuilder: (_) => [
                                          PopupMenuItem(value: 'edit', child: Text('Edit Goal', style: TextStyle(color: c.textPrimary))),
                                          const PopupMenuItem(value: 'delete', child: Text('Delete Goal', style: TextStyle(color: XpPalette.rose))),
                                        ],
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(child: XpProgressBar(pct: pct, color: pct >= 75 ? XpPalette.emerald : XpPalette.primary, height: 8)),
                                    const SizedBox(width: 10),
                                    Text('${pct.round()}%', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: c.textPrimary)),
                                  ],
                                ),
                                if (krs.isNotEmpty) ...[
                                  const Divider(height: 16),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: krs.map((kr) {
                                      final krPct = (kr['progress_pct'] as num?)?.toDouble() ?? 0.0;
                                      return Container(
                                        width: 265,
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: c.paleSurface,
                                          borderRadius: BorderRadius.circular(12),
                                          border: Border.all(color: c.blueBorder),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(child: Text(kr['title']?.toString() ?? '', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis)),
                                                Text('${krPct.round()}%', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: XpPalette.indigo)),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            XpProgressBar(pct: krPct, color: XpPalette.indigo, height: 5),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    );

              final rightCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (featured != null) ...[
                    XpFeaturedHeroCard(
                      badge: 'KEY OBJECTIVE • ${featured['category_code'] ?? ''}',
                      title: featured['title']?.toString() ?? '',
                      subtitle: featured['description']?.toString() ?? '',
                      meta: '${(featured['progress_pct'] as num?)?.round() ?? 0}% Complete • +${featured['xp_reward'] ?? 0} XP',
                      ctaLabel: 'Track & Update Progress →',
                      emoji: xpSafeEmoji(featured['icon']?.toString(), '🎯'),
                      onPressed: () => _openGoalDrawer(featured['id'].toString()),
                    ),
                    const SizedBox(height: 14),
                  ],
                  XpSectionCard(
                    title: 'Goal Progress Overview',
                    titleIcon: Icons.pie_chart_rounded,
                    child: XpDonutChart(
                      centerValue: '${stats['avg_progress'] ?? 0}%',
                      centerLabel: 'Avg Progress',
                      slices: [
                        (label: 'On Track', value: onTrack, color: XpPalette.emerald),
                        (label: 'In Progress', value: inProg, color: XpPalette.primary),
                        (label: 'At Risk', value: atRisk, color: XpPalette.rose),
                        (label: 'Completed', value: completed, color: XpPalette.purple),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'OKR Progress Trend',
                    titleIcon: Icons.show_chart_rounded,
                    child: XpTrendAreaChart(
                      color: XpPalette.purple,
                      points: trends.map((t) => (label: (t['label'] ?? '').toString(), value: (t['xp_issued'] as num?)?.toDouble() ?? 0.0)).toList(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'Top Performers',
                    titleIcon: Icons.emoji_events_outlined,
                    child: topPerformers.isEmpty
                        ? Text('No participant rankings yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: topPerformers.take(4).map((p) {
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Text('#${p['rank'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w800, color: XpPalette.primary)),
                                title: Text(p['full_name']?.toString() ?? p['name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                                trailing: Text('${formatXpNumber(p['total_xp'] as num?)} XP', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: XpPalette.emerald)),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );

              if (!wide) {
                return Column(children: [
                  leftMain,
                  const SizedBox(height: 12),
                  XpGridPaginationBar(
                    page: state.page,
                    pageSize: state.pageSize,
                    currentItemCount: items.length,
                    totalRecords: totalRecords,
                    isLoading: state.isLoadingTab,
                    onPageChanged: (p) => notifier.updateFilters(page: p),
                    onPageSizeChanged: (sz) => notifier.updateFilters(pageSize: sz, page: 1),
                  ),
                  const SizedBox(height: 16),
                  rightCol,
                ]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        leftMain,
                        const SizedBox(height: 12),
                        XpGridPaginationBar(
                          page: state.page,
                          pageSize: state.pageSize,
                          currentItemCount: items.length,
                          totalRecords: totalRecords,
                          isLoading: state.isLoadingTab,
                          onPageChanged: (p) => notifier.updateFilters(page: p),
                          onPageSizeChanged: (sz) => notifier.updateFilters(pageSize: sz, page: 1),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(width: 340, child: rightCol),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  void _openGoalDrawer(String goalId) {
    showDialog(
      context: context,
      builder: (_) => Align(
        alignment: Alignment.centerRight,
        child: Material(child: GoalDetailDrawer(goalId: goalId, canManage: widget.canManage, onChanged: widget.onChanged)),
      ),
    );
  }
}
