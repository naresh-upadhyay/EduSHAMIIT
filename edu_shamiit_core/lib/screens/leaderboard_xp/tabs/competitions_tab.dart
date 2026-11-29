import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../services/leaderboard_xp_api_service.dart';
import '../widgets/xp_dialogs_and_drawers.dart';
import '../widgets/xp_theme_and_header.dart';

class CompetitionsTab extends ConsumerStatefulWidget {
  final bool canManage;
  final VoidCallback onChanged;

  const CompetitionsTab({super.key, required this.canManage, required this.onChanged});

  @override
  ConsumerState<CompetitionsTab> createState() => _CompetitionsTabState();
}

class _CompetitionsTabState extends ConsumerState<CompetitionsTab> {
  final _searchCtrl = TextEditingController();
  bool _gridView = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _joinComp(String compId) async {
    try {
      await LeaderboardXpApiService.instance.joinCompetition(compId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enrolled in competition!')));
        widget.onChanged();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not join: $e')));
    }
  }

  Future<void> _deleteComp(String compId, String title) async {
    final ok = await showXpConfirmReasonDialog(
      context,
      title: 'Delete Competition',
      message: 'Archive and delete "$title"? Active scores and submissions for this event will be hidden.',
      confirmLabel: 'Delete Competition',
      icon: Icons.delete_forever_rounded,
    );
    if (ok != null) {
      await LeaderboardXpApiService.instance.deleteCompetition(compId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Competition deleted.')));
        widget.onChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final data = state.competitionsData;
    final items = (data['items'] as List?) ?? [];
    final totalRecords = (data['total_records'] as num?)?.toInt() ?? items.length;
    final stats = Map<String, dynamic>.from((data['stats'] as Map?) ?? {});
    if (state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) _searchCtrl.clear();
      });
    }
    final featured = items.isNotEmpty ? Map<String, dynamic>.from(items.first as Map) : null;
    final liveLeaders = (state.leaderboardData['items'] as List?) ?? [];
    final trends = (state.analyticsData['trends'] as List?) ?? [];

    final compCats = state.options.lookup('COMPETITION_CATEGORY');
    final compStatuses = state.options.lookup('COMPETITION_STATUS');

    final pad = MediaQuery.sizeOf(context).width < 680 ? 12.0 : 18.0;
    return SingleChildScrollView(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Compact 5-KPI Executive Strip (Single sleek 78px row on Desktop — no oversized empty slabs)
          XpResponsiveKpiGrid(
            desktopCols: 5,
            tabletCols: 3,
            mobileCols: 2,
            cardHeight: 78,
            children: [
              XpKpiCard(label: 'Active Competitions', value: '${stats['active_count'] ?? 0}', icon: Icons.workspace_premium_rounded, accentColor: XpPalette.primary),
              XpKpiCard(label: 'Total Participants', value: '${stats['total_participants'] ?? 0}', icon: Icons.groups_rounded, accentColor: XpPalette.indigo),
              XpKpiCard(label: 'Total XP Prize Pool', value: formatXpNumber(stats['total_xp_pool'] as num?), icon: Icons.bolt_rounded, accentColor: XpPalette.amber),
              XpKpiCard(label: 'Completed Events', value: '${stats['completed_count'] ?? 0}', icon: Icons.emoji_events_rounded, accentColor: XpPalette.emerald),
              XpKpiCard(label: 'Drafts & Upcoming', value: '${(stats['upcoming_count'] as num? ?? 0) + (stats['draft_count'] as num? ?? 0)}', icon: Icons.schedule_rounded, accentColor: XpPalette.purple),
            ],
          ),
          const SizedBox(height: 14),

          // Filter & Action Controls Row
          XpSectionCard(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                XpPillToggle(
                  label: 'My Competitions',
                  icon: Icons.person_outline_rounded,
                  selected: state.myCompetitionsOnly,
                  onTap: () => notifier.updateFilters(myCompetitionsOnly: !state.myCompetitionsOnly),
                ),
                XpPillToggle(label: 'All', selected: state.statusFilter == 'ALL', onTap: () => notifier.updateFilters(statusFilter: 'ALL')),
                ...compStatuses.map((s) => XpPillToggle(label: s.label, selected: state.statusFilter.toUpperCase() == s.code.toUpperCase(), onTap: () => notifier.updateFilters(statusFilter: s.code))),
                if (compCats.isNotEmpty)
                  XpFilterDropdown<String>(
                    label: 'Category',
                    icon: Icons.category_outlined,
                    value: state.categoryCode,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('All Categories')),
                      ...compCats.map((ct) => DropdownMenuItem(value: ct.code, child: Text(ct.label))),
                    ],
                    onChanged: (v) => notifier.updateFilters(categoryCode: v, clearCategory: v == null),
                  ),
                XpSearchField(
                  controller: _searchCtrl,
                  hintText: 'Search competitions...',
                  onSubmitted: (v) => notifier.updateFilters(searchQuery: v.trim()),
                ),
                XpFilterDropdown<String>(
                  label: 'Sort By',
                  icon: Icons.sort_rounded,
                  value: ['featured', 'title', 'max_xp', 'participants', 'progress', 'status', 'created_at'].contains(state.sortBy)
                      ? state.sortBy
                      : 'featured',
                  items: const [
                    DropdownMenuItem(value: 'featured', child: Text('Featured First')),
                    DropdownMenuItem(value: 'title', child: Text('Title')),
                    DropdownMenuItem(value: 'max_xp', child: Text('XP Prize Pool')),
                    DropdownMenuItem(value: 'participants', child: Text('Participants')),
                    DropdownMenuItem(value: 'progress', child: Text('Avg Progress')),
                    DropdownMenuItem(value: 'status', child: Text('Status')),
                    DropdownMenuItem(value: 'created_at', child: Text('Newest')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      notifier.updateFilters(sortBy: v, sortOrder: v == 'title' || v == 'status' ? 'ASC' : 'DESC');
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
                IconButton(
                  tooltip: _gridView ? 'Switch to List View' : 'Switch to Card View',
                  icon: Icon(_gridView ? Icons.view_list_rounded : Icons.grid_view_rounded, color: XpPalette.primary),
                  onPressed: () => setState(() => _gridView = !_gridView),
                ),
                if (widget.canManage)
                  ElevatedButton.icon(
                    onPressed: () => showDialog(
                      context: context,
                      builder: (_) => CreateCompetitionWizardDialog(
                        options: state.options,
                        initialRecipientType: state.recipientSubTab,
                        onCreated: widget.onChanged,
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Create Competition'),
                    style: ElevatedButton.styleFrom(backgroundColor: XpPalette.purple, foregroundColor: Colors.white),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Main 2-Column Competitions Table/Grid + Live Sidebar
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1020;
              final leftMain = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (items.isEmpty)
                    XpSectionCard(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: Text('No competitions found for these filters.', style: TextStyle(color: c.textMuted))),
                      ),
                    )
                  else if (_gridView)
                    GridView.builder(
                      itemCount: items.length,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: constraints.maxWidth >= 700 ? 2 : 1,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 14,
                        mainAxisExtent: 235,
                      ),
                      itemBuilder: (_, idx) => _compCard(context, c, items[idx] as Map),
                    )
                  else
                    XpSectionCard(
                      title: 'Competitions ($totalRecords)',
                      titleIcon: Icons.workspace_premium_rounded,
                      child: Column(
                        children: items.map((item) => _compListRow(context, c, item as Map)).toList(),
                      ),
                    ),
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
                  XpSectionCard(
                    title: 'Competition Participation & Trend Analytics',
                    titleIcon: Icons.analytics_rounded,
                    child: XpTrendAreaChart(
                      color: XpPalette.purple,
                      points: trends.map((t) => (label: (t['label'] ?? '').toString(), value: (t['xp_issued'] as num?)?.toDouble() ?? 0.0)).toList(),
                    ),
                  ),
                ],
              );

              final rightCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (featured != null) ...[
                    XpFeaturedHeroCard(
                      badge: 'FEATURED • ${featured['category_code'] ?? ''}',
                      title: featured['title']?.toString() ?? '',
                      subtitle: featured['description']?.toString() ?? '',
                      meta: '${featured['participants_count'] ?? 0} participants • Up to ${featured['max_xp'] ?? 0} XP',
                      ctaLabel: featured['is_joined'] == true ? 'Open Competition →' : 'Participate Now →',
                      emoji: xpSafeEmoji(featured['icon']?.toString(), '🏆'),
                      onPressed: () {
                        if (featured['is_joined'] == true || widget.canManage) {
                          showDialog(
                            context: context,
                            builder: (_) => CompetitionDetailDialog(competitionId: featured['id'].toString(), canManage: widget.canManage, onChanged: widget.onChanged),
                          );
                        } else {
                          _joinComp(featured['id'].toString());
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                  ],
                  XpSectionCard(
                    title: 'Live Standings',
                    titleIcon: Icons.leaderboard_rounded,
                    trailing: TextButton(onPressed: () => notifier.setTab(1), child: const Text('View Full →', style: TextStyle(fontSize: 11))),
                    child: liveLeaders.isEmpty
                        ? Text('No participant scores yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: liveLeaders.take(5).map((l) {
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(radius: 13, backgroundColor: c.paleSurface, child: Text('${l['rank'] ?? '-'}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.primary))),
                                title: Text(l['full_name']?.toString() ?? l['name']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                                trailing: Text('${formatXpNumber(l['total_xp'] as num?)} XP', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: XpPalette.indigo)),
                              );
                            }).toList(),
                          ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'Competition Rewards Showcase',
                    titleIcon: Icons.card_giftcard_rounded,
                    trailing: TextButton(onPressed: () => notifier.setTab(5), child: const Text('View All →', style: TextStyle(fontSize: 11))),
                    child: GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 1.25,
                      children: [
                        _rewardTile(c, '🏆', 'XP Points', 'Up to +1,000 XP', XpPalette.amber),
                        _rewardTile(c, '🎖️', 'Badges', 'Verified Honors', XpPalette.rose),
                        _rewardTile(c, '📜', 'Certificates', 'Digital Records', XpPalette.primary),
                        _rewardTile(c, '🎁', 'Recognitions', 'Public Spotlight', XpPalette.purple),
                      ],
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

  Widget _compListRow(BuildContext context, XpThemeColors c, Map item) {
    final pct = (item['avg_progress'] as num?)?.toDouble() ?? 0.0;
    final st = item['status']?.toString() ?? 'ACTIVE';
    final joined = item['is_joined'] == true;
    final canJoin = !joined && (st == 'ACTIVE' || st == 'REGISTRATION_OPEN');

    final actions = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        XpStatusPill(status: st),
        OutlinedButton(
          onPressed: () => showDialog(
            context: context,
            builder: (_) => CompetitionDetailDialog(competitionId: item['id'].toString(), canManage: widget.canManage, onChanged: widget.onChanged),
          ),
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), minimumSize: const Size(0, 32)),
          child: const Text('View', style: TextStyle(fontSize: 11)),
        ),
        if (canJoin)
          ElevatedButton(
            onPressed: () => _joinComp(item['id'].toString()),
            style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), minimumSize: const Size(0, 32)),
            child: const Text('Join', style: TextStyle(fontSize: 11)),
          ),
        if (widget.canManage)
          PopupMenuButton<String>(
            color: c.surface,
            padding: EdgeInsets.zero,
            onSelected: (act) {
              if (act == 'edit') {
                showDialog(
                  context: context,
                  builder: (_) => CreateCompetitionWizardDialog(
                    options: ref.read(leaderboardXpProvider).options,
                    initialRecipientType: item['recipient_type_code']?.toString() ?? 'STUDENT',
                    existingCompetition: Map<String, dynamic>.from(item),
                    onCreated: widget.onChanged,
                  ),
                );
              } else if (act == 'delete') {
                _deleteComp(item['id'].toString(), item['title']?.toString() ?? '');
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'edit', child: Text('Edit Competition', style: TextStyle(color: c.textPrimary))),
              const PopupMenuItem(value: 'delete', child: Text('Delete Competition', style: TextStyle(color: XpPalette.rose))),
            ],
          ),
      ],
    );

    return LayoutBuilder(
      builder: (ctx, cons) {
        final compact = cons.maxWidth < 680;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.paleSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.blueBorder),
          ),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
                          child: Center(child: Text(xpSafeEmoji(item['icon']?.toString(), '🏆'), style: const TextStyle(fontSize: 19))),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item['title']?.toString() ?? '', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 13.5, fontWeight: FontWeight.w800, color: c.textPrimary)),
                              Text('${item['participants_count'] ?? 0} joined • +${item['max_xp'] ?? 0} XP', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.textSecondary)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    XpProgressBar(pct: pct, color: XpPalette.emerald, height: 5),
                    const SizedBox(height: 8),
                    actions,
                  ],
                )
              : Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.border)),
                      child: Center(child: Text(xpSafeEmoji(item['icon']?.toString(), '🏆'), style: const TextStyle(fontSize: 20))),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item['title']?.toString() ?? '', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 13.5, fontWeight: FontWeight.w800, color: c.textPrimary)),
                          Text(item['description']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.textSecondary)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${item['participants_count'] ?? 0} joined • +${item['max_xp'] ?? 0} XP', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.textPrimary)),
                        const SizedBox(height: 4),
                        SizedBox(width: 105, child: XpProgressBar(pct: pct, color: XpPalette.emerald, height: 6)),
                      ],
                    ),
                    const SizedBox(width: 10),
                    actions,
                  ],
                ),
        );
      },
    );
  }

  Widget _compCard(BuildContext context, XpThemeColors c, Map item) {
    final pct = (item['avg_progress'] as num?)?.toDouble() ?? 0.0;
    final st = item['status']?.toString() ?? 'ACTIVE';
    final joined = item['is_joined'] == true;
    final canJoin = !joined && (st == 'ACTIVE' || st == 'REGISTRATION_OPEN');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: c.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(xpSafeEmoji(item['icon']?.toString(), '🏆'), style: const TextStyle(fontSize: 26)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(item['title']?.toString() ?? '', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 14.5, fontWeight: FontWeight.w800, color: c.textPrimary), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              XpStatusPill(status: st),
            ],
          ),
          const SizedBox(height: 6),
          Text(item['description']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.textSecondary)),
          const Spacer(),
          Row(
            children: [
              Expanded(child: Text('${item['participants_count'] ?? 0} participants • ${item['recipient_type_code'] ?? ''}', style: TextStyle(fontSize: 11, color: c.textSecondary))),
              Text('+${item['max_xp'] ?? 0} XP', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: XpPalette.primary)),
            ],
          ),
          const SizedBox(height: 6),
          XpProgressBar(pct: pct, color: XpPalette.indigo, height: 6),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => CompetitionDetailDialog(competitionId: item['id'].toString(), canManage: widget.canManage, onChanged: widget.onChanged),
                  ),
                  child: const Text('View', style: TextStyle(fontSize: 11.5)),
                ),
              ),
              if (canJoin) ...[
                const SizedBox(width: 6),
                ElevatedButton(
                  onPressed: () => _joinComp(item['id'].toString()),
                  style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                  child: const Text('Join', style: TextStyle(fontSize: 11.5)),
                ),
              ],
              if (widget.canManage)
                IconButton(
                  tooltip: 'Edit',
                  icon: Icon(Icons.edit_outlined, size: 17, color: c.textSecondary),
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => CreateCompetitionWizardDialog(
                      options: ref.read(leaderboardXpProvider).options,
                      initialRecipientType: item['recipient_type_code']?.toString() ?? 'STUDENT',
                      existingCompetition: Map<String, dynamic>.from(item),
                      onCreated: widget.onChanged,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rewardTile(XpThemeColors c, String emoji, String title, String sub, Color accent) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: accent.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: accent.withValues(alpha: 0.25))),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 18)),
          const SizedBox(height: 3),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: c.textPrimary)),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, color: c.textSecondary)),
        ],
      ),
    );
  }
}
