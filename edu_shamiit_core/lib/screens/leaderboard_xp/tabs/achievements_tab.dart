import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../services/leaderboard_xp_api_service.dart';
import '../widgets/xp_goal_reward_dialogs.dart';
import '../widgets/xp_theme_and_header.dart';

class AchievementsTab extends ConsumerStatefulWidget {
  final bool canManage;
  final VoidCallback onChanged;

  const AchievementsTab({super.key, required this.canManage, required this.onChanged});

  @override
  ConsumerState<AchievementsTab> createState() => _AchievementsTabState();
}

class _AchievementsTabState extends ConsumerState<AchievementsTab> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _revoke(String achId, String recId, String name) async {
    final reason = await showXpConfirmReasonDialog(
      context,
      title: 'Revoke "$name"',
      subtitle: 'Badge & bonus XP rollback',
      message: 'Revoking this achievement will remove the unlocked badge and reverse its awarded XP.',
      confirmLabel: 'Revoke & Reverse XP',
      icon: Icons.undo_rounded,
      isDanger: true,
      requireReason: true,
      reasonLabel: 'Revocation Reason *',
    );
    if (reason != null && reason.isNotEmpty) {
      try {
        await LeaderboardXpApiService.instance.revokeAchievement(achId, recId, reason);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Achievement revoked & XP reversed.')));
          widget.onChanged();
        }
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  Future<void> _deleteAchievement(String id, String name) async {
    final ok = await showXpConfirmReasonDialog(
      context,
      title: 'Delete Achievement Badge',
      message: 'Permanently delete badge "$name" from the catalogue?',
      confirmLabel: 'Delete Badge',
      icon: Icons.delete_forever_rounded,
    );
    if (ok != null) {
      await LeaderboardXpApiService.instance.deleteAchievement(id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Achievement deleted.')));
        widget.onChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final data = state.achievementsData;
    final catalog = (data['catalog'] as List?) ?? [];
    final totalRecords = (data['total_records'] as num?)?.toInt() ?? catalog.length;
    final unlocks = (data['recent_unlocks'] as List?) ?? [];
    if (state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) _searchCtrl.clear();
      });
    }
    final catsDist = (data['categories'] as List?) ?? [];
    final stats = Map<String, dynamic>.from((data['stats'] as Map?) ?? {});
    final featured = catalog.isNotEmpty ? Map<String, dynamic>.from(catalog.first as Map) : null;
    final topAchievers = (state.leaderboardData['items'] as List?) ?? [];
    final trends = (state.analyticsData['trends'] as List?) ?? [];

    final achCats = state.options.lookup('ACHIEVEMENT_CATEGORY');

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
              XpKpiCard(label: 'Total Badges Unlocked', value: '${stats['total_unlocked'] ?? 0}', icon: Icons.verified_rounded, accentColor: XpPalette.primary),
              XpKpiCard(label: 'Student Badges', value: '${stats['student_unlocked'] ?? 0}', icon: Icons.school_rounded, accentColor: XpPalette.indigo),
              XpKpiCard(label: 'Staff Badges', value: '${stats['staff_unlocked'] ?? 0}', icon: Icons.badge_rounded, accentColor: XpPalette.purple),
              XpKpiCard(label: 'Active Badge Types', value: '${stats['active_types'] ?? 0}', icon: Icons.workspace_premium_rounded, accentColor: XpPalette.amber),
              XpKpiCard(label: 'XP from Achievements', value: formatXpNumber(stats['xp_from_achievements'] as num?), icon: Icons.bolt_rounded, accentColor: XpPalette.emerald),
            ],
          ),
          const SizedBox(height: 14),

          // Filter & Create Bar + Category Pills
          XpSectionCard(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                XpPillToggle(label: 'All Categories', selected: state.categoryCode == null, onTap: () => notifier.updateFilters(clearCategory: true)),
                ...achCats.map((ct) => XpPillToggle(
                      label: ct.label,
                      selected: state.categoryCode == ct.code,
                      onTap: () => notifier.updateFilters(categoryCode: ct.code),
                    )),
                XpSearchField(
                  controller: _searchCtrl,
                  hintText: 'Search achievement badges...',
                  onSubmitted: (v) => notifier.updateFilters(searchQuery: v.trim()),
                ),
                XpFilterDropdown<String>(
                  label: 'Sort By',
                  icon: Icons.sort_rounded,
                  value: ['featured', 'name', 'xp_reward', 'unlocked', 'rarity'].contains(state.sortBy) ? state.sortBy : 'featured',
                  items: const [
                    DropdownMenuItem(value: 'featured', child: Text('Featured First')),
                    DropdownMenuItem(value: 'name', child: Text('Badge Name')),
                    DropdownMenuItem(value: 'xp_reward', child: Text('XP Bonus')),
                    DropdownMenuItem(value: 'unlocked', child: Text('Most Unlocked')),
                    DropdownMenuItem(value: 'rarity', child: Text('Rarity')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      notifier.updateFilters(sortBy: v, sortOrder: (v == 'name' || v == 'rarity') ? 'ASC' : 'DESC');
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
                      builder: (_) => CreateAchievementDialog(
                        options: state.options,
                        initialRecipientType: state.recipientSubTab,
                        onCreated: widget.onChanged,
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Create Achievement'),
                    style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Main 2-Column Layout: Left (Catalogue + Recent Unlocks) | Right (Summary Donut, Trend, Top Achievers)
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1020;
              final leftMain = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (catalog.isEmpty)
                    XpSectionCard(child: Center(child: Text('No achievements match your filter.', style: TextStyle(color: c.textMuted))))
                  else
                    GridView.builder(
                      itemCount: catalog.length,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: constraints.maxWidth >= 700 ? 2 : 1,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 14,
                        mainAxisExtent: 200,
                      ),
                      itemBuilder: (_, idx) {
                        final a = catalog[idx] as Map;
                        return Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.border)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                                    child: Center(child: Text(xpSafeEmoji(a['icon']?.toString(), '🏅'), style: const TextStyle(fontSize: 24))),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(a['name']?.toString() ?? '', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 14, fontWeight: FontWeight.w800, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                                        Text('${a['recipient_type'] ?? 'STUDENT'} • ${(a['rarity'] ?? 'common').toString().toUpperCase()}', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.blueBorder)),
                                    child: Text('+${a['xp_reward'] ?? 0} XP', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: XpPalette.primary)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(a['criteria']?.toString() ?? a['description']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.textSecondary)),
                              const Spacer(),
                              Row(
                                children: [
                                  Expanded(child: Text('${a['recipients_count'] ?? 0} unlocked', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: XpPalette.emerald))),
                                  if (widget.canManage) ...[
                                    IconButton(
                                      tooltip: 'Edit Badge',
                                      icon: Icon(Icons.edit_outlined, size: 17, color: c.textSecondary),
                                      onPressed: () => showDialog(
                                        context: context,
                                        builder: (_) => CreateAchievementDialog(
                                          options: state.options,
                                          initialRecipientType: a['recipient_type']?.toString() ?? 'STUDENT',
                                          existingAchievement: Map<String, dynamic>.from(a),
                                          onCreated: widget.onChanged,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete Badge',
                                      icon: const Icon(Icons.delete_outline, size: 17, color: XpPalette.rose),
                                      onPressed: () => _deleteAchievement(a['id'].toString(), a['name']?.toString() ?? ''),
                                    ),
                                    ElevatedButton(
                                      onPressed: () => showDialog(
                                        context: context,
                                        builder: (_) => NominateAwardAchievementDialog(
                                          achievementId: a['id'].toString(),
                                          achievementName: a['name']?.toString() ?? '',
                                          recipientType: a['recipient_type']?.toString() ?? 'STUDENT',
                                          onAwarded: widget.onChanged,
                                        ),
                                      ),
                                      style: ElevatedButton.styleFrom(backgroundColor: XpPalette.indigo, foregroundColor: Colors.white),
                                      child: const Text('Award', style: TextStyle(fontSize: 11)),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  const SizedBox(height: 12),
                  XpGridPaginationBar(
                    page: state.page,
                    pageSize: state.pageSize,
                    currentItemCount: catalog.length,
                    totalRecords: totalRecords,
                    isLoading: state.isLoadingTab,
                    onPageChanged: (p) => notifier.updateFilters(page: p),
                    onPageSizeChanged: (sz) => notifier.updateFilters(pageSize: sz, page: 1),
                  ),
                  const SizedBox(height: 16),
                  XpSectionCard(
                    title: 'Recent Badge Unlocks (${unlocks.length})',
                    titleIcon: Icons.history_rounded,
                    child: unlocks.isEmpty
                        ? Text('No badges unlocked yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: unlocks.map((u) {
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Text(xpSafeEmoji(u['icon']?.toString(), '🏅'), style: const TextStyle(fontSize: 22)),
                                title: Text('${u['recipient_name']} unlocked ${u['achievement_name']}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Text('${u['class'] ?? u['department'] ?? u['role'] ?? ''} • +${u['xp_reward'] ?? 0} XP', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                trailing: widget.canManage
                                    ? IconButton(
                                        tooltip: 'Revoke & Reverse XP',
                                        icon: const Icon(Icons.undo_rounded, color: XpPalette.rose, size: 18),
                                        onPressed: () => _revoke(u['achievement_id'].toString(), u['recipient_id'].toString(), u['achievement_name']?.toString() ?? ''),
                                      )
                                    : XpStatusPill(status: u['status']?.toString() ?? 'UNLOCKED'),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );

              final rightCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (featured != null) ...[
                    XpFeaturedHeroCard(
                      badge: 'FEATURED • ${(featured['rarity'] ?? 'COMMON').toString().toUpperCase()}',
                      title: featured['name']?.toString() ?? '',
                      subtitle: featured['criteria']?.toString() ?? featured['description']?.toString() ?? '',
                      meta: '${featured['recipients_count'] ?? 0} recipients • +${featured['xp_reward'] ?? 0} XP',
                      ctaLabel: widget.canManage ? 'Award / Nominate →' : 'View Criteria',
                      emoji: xpSafeEmoji(featured['icon']?.toString(), '🏅'),
                      onPressed: () {
                        if (widget.canManage) {
                          showDialog(
                            context: context,
                            builder: (_) => NominateAwardAchievementDialog(
                              achievementId: featured['id'].toString(),
                              achievementName: featured['name']?.toString() ?? '',
                              recipientType: featured['recipient_type']?.toString() ?? 'STUDENT',
                              onAwarded: widget.onChanged,
                            ),
                          );
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                  ],
                  XpSectionCard(
                    title: 'Achievement Summary',
                    titleIcon: Icons.pie_chart_rounded,
                    child: XpDonutChart(
                      centerValue: '${stats['total_unlocked'] ?? 0}',
                      centerLabel: 'Unlocked',
                      slices: List.generate(catsDist.length, (i) {
                        final r = catsDist[i] as Map;
                        return (
                          label: state.options.labelFor('ACHIEVEMENT_CATEGORY', r['category_code']?.toString()),
                          value: (r['unlocked_count'] as num?)?.toDouble() ?? 0.0,
                          color: XpPalette.chartColors[i % XpPalette.chartColors.length],
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'Achievement Trend',
                    titleIcon: Icons.show_chart_rounded,
                    child: XpTrendAreaChart(
                      color: XpPalette.purple,
                      points: trends.map((t) => (label: (t['label'] ?? '').toString(), value: (t['xp_issued'] as num?)?.toDouble() ?? 0.0)).toList(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'Top Achievers (This Term)',
                    titleIcon: Icons.emoji_events_outlined,
                    child: topAchievers.isEmpty
                        ? Text('No achievers ranked yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: topAchievers.take(5).map((p) {
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Text('#${p['rank'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w800, color: XpPalette.primary)),
                                title: Text(p['full_name']?.toString() ?? p['name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                                trailing: Text('${formatXpNumber(p['total_xp'] as num?)} XP', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: XpPalette.indigo)),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              );

              if (!wide) return Column(children: [leftMain, const SizedBox(height: 16), rightCol]);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: leftMain),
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
}
