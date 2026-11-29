import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../services/leaderboard_xp_api_service.dart';
import '../widgets/xp_goal_reward_dialogs.dart';
import '../widgets/xp_theme_and_header.dart';

class RewardsTab extends ConsumerStatefulWidget {
  final String? currentUserId;
  final bool canManage;
  final VoidCallback onChanged;

  const RewardsTab({super.key, this.currentUserId, required this.canManage, required this.onChanged});

  @override
  ConsumerState<RewardsTab> createState() => _RewardsTabState();
}

class _RewardsTabState extends ConsumerState<RewardsTab> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _redeem(Map reward, int availableXp) async {
    final cost = (reward['xp_cost'] as num?)?.toInt() ?? 0;
    final title = reward['title']?.toString() ?? '';
    if (availableXp < cost) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Insufficient available XP. Need $cost XP, wallet has $availableXp XP.')),
      );
      return;
    }

    final confirm = await showXpConfirmReasonDialog(
      context,
      title: 'Confirm Reward Redemption',
      subtitle: 'XP Wallet Debit & Fulfillment',
      message: 'Redeem "$title" for $cost XP?\nRemaining wallet balance after reservation: ${availableXp - cost} XP.',
      confirmLabel: 'Confirm Redeem',
      icon: Icons.card_giftcard_rounded,
      isDanger: false,
    );
    if (confirm != null) {
      try {
        await LeaderboardXpApiService.instance.redeemReward(reward['id'].toString());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Redeemed "$title" successfully!')));
          widget.onChanged();
        }
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Redemption failed: $e')));
      }
    }
  }

  Future<void> _deleteReward(String rewardId, String title) async {
    final ok = await showXpConfirmReasonDialog(
      context,
      title: 'Delete Reward',
      message: 'Remove "$title" from the active reward store catalogue?',
      confirmLabel: 'Remove Reward',
      icon: Icons.delete_forever_rounded,
    );
    if (ok != null) {
      await LeaderboardXpApiService.instance.deleteReward(rewardId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reward removed.')));
        widget.onChanged();
      }
    }
  }

  Future<void> _redemptionAction(String id, String action) async {
    try {
      await LeaderboardXpApiService.instance.handleRedemptionAction(id, action);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Redemption ${action}ed.')));
        widget.onChanged();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Action failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final data = state.rewardsData;
    final catalogue = (data['catalogue'] as List?) ?? [];
    final totalRecords = (data['total_records'] as num?)?.toInt() ?? catalogue.length;
    final stats = Map<String, dynamic>.from((data['stats'] as Map?) ?? {});
    if (state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && state.searchQuery.isEmpty && _searchCtrl.text.isNotEmpty) _searchCtrl.clear();
      });
    }
    final recentRedemptions = state.redemptionsList.isNotEmpty
        ? state.redemptionsList
        : ((data['recent_redemptions'] as List?) ?? []);
    final wallet = Map<String, dynamic>.from((state.walletData['wallet'] as Map?) ?? {});
    final availableXp = (wallet['available_xp'] as num?)?.toInt() ?? 0;
    final trends = (state.analyticsData['trends'] as List?) ?? [];

    final featured = catalogue.isNotEmpty ? Map<String, dynamic>.from(catalogue.first as Map) : null;
    final rewCats = state.options.lookup('REWARD_CATEGORY');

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
              XpKpiCard(
                label: 'My Available Wallet',
                value: '${formatXpNumber(availableXp)} XP',
                subText: 'Tap to inspect wallet',
                icon: Icons.account_balance_wallet_rounded,
                accentColor: XpPalette.primary,
                onTap: widget.currentUserId != null
                    ? () => showDialog(
                          context: context,
                          builder: (_) => Align(
                            alignment: Alignment.centerRight,
                            child: Material(
                              child: RewardWalletDrawer(
                                recipientId: widget.currentUserId!,
                                canApprove: widget.canManage,
                                onChanged: widget.onChanged,
                              ),
                            ),
                          ),
                        )
                    : null,
              ),
              XpKpiCard(label: 'Rewards Issued', value: '${stats['total_issued'] ?? 0}', icon: Icons.card_giftcard_rounded, accentColor: XpPalette.emerald),
              XpKpiCard(label: 'XP Redeemed', value: formatXpNumber(stats['xp_converted'] as num?), icon: Icons.redeem_rounded, accentColor: XpPalette.purple),
              XpKpiCard(label: 'Active Catalogue', value: '${stats['active_rewards'] ?? 0}', icon: Icons.storefront_rounded, accentColor: XpPalette.indigo),
              XpKpiCard(label: 'Pending Approvals', value: '${stats['pending_approvals'] ?? 0}', icon: Icons.hourglass_top_rounded, accentColor: XpPalette.amber),
            ],
          ),
          const SizedBox(height: 14),

          // Filter & Create Bar
          XpSectionCard(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                XpPillToggle(label: 'All Rewards', selected: state.categoryCode == null, onTap: () => notifier.updateFilters(clearCategory: true)),
                ...rewCats.map((ct) => XpPillToggle(
                      label: ct.label,
                      selected: state.categoryCode == ct.code,
                      onTap: () => notifier.updateFilters(categoryCode: ct.code),
                    )),
                XpSearchField(
                  controller: _searchCtrl,
                  hintText: 'Search rewards...',
                  onSubmitted: (v) => notifier.updateFilters(searchQuery: v.trim()),
                ),
                XpFilterDropdown<String>(
                  label: 'Sort By',
                  icon: Icons.sort_rounded,
                  value: ['featured', 'title', 'xp_cost', 'redeemed', 'stock'].contains(state.sortBy) ? state.sortBy : 'featured',
                  items: const [
                    DropdownMenuItem(value: 'featured', child: Text('Featured First')),
                    DropdownMenuItem(value: 'title', child: Text('Reward Name')),
                    DropdownMenuItem(value: 'xp_cost', child: Text('XP Cost')),
                    DropdownMenuItem(value: 'redeemed', child: Text('Most Redeemed')),
                    DropdownMenuItem(value: 'stock', child: Text('Available Stock')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      notifier.updateFilters(sortBy: v, sortOrder: (v == 'title' || v == 'xp_cost') ? 'ASC' : 'DESC');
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
                      builder: (_) => CreateRewardDialog(
                        options: state.options,
                        initialRecipientType: state.recipientSubTab,
                        onCreated: widget.onChanged,
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Reward'),
                    style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Main 2-Column Rewards Store + Recipient Analytics & Fulfillment Queue
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1020;
              final leftMain = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (catalogue.isEmpty)
                    XpSectionCard(child: Center(child: Text('No rewards match your filter.', style: TextStyle(color: c.textMuted))))
                  else
                    GridView.builder(
                      itemCount: catalogue.length,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: constraints.maxWidth >= 700 ? 2 : 1,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 14,
                        mainAxisExtent: 205,
                      ),
                      itemBuilder: (_, idx) {
                        final rw = catalogue[idx] as Map;
                        final cost = (rw['xp_cost'] as num?)?.toInt() ?? 0;
                        final stock = rw['available_stock'];
                        final outOfStock = stock != null && (stock as num).toInt() <= 0;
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
                                    child: Center(child: Text(xpSafeEmoji(rw['icon']?.toString(), '🎁'), style: const TextStyle(fontSize: 24))),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(rw['title']?.toString() ?? '', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 14, fontWeight: FontWeight.w800, color: c.textPrimary), overflow: TextOverflow.ellipsis),
                                        Text('${rw['recipient_type_code'] ?? ''} • ${stock == null ? 'Unlimited stock' : '$stock left'}',
                                            style: TextStyle(fontSize: 10, color: outOfStock ? XpPalette.rose : c.textSecondary)),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(color: XpPalette.emerald.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
                                    child: Text('${formatXpNumber(cost)} XP', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: XpPalette.emerald)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(rw['description']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.textSecondary)),
                              const Spacer(),
                              Row(
                                children: [
                                  Expanded(child: Text('${rw['redeemed_count'] ?? 0} redeemed ${rw['rating_avg'] != null ? '• ★${rw['rating_avg']}' : ''}', style: TextStyle(fontSize: 11, color: c.textMuted))),
                                  if (widget.canManage) ...[
                                    IconButton(
                                      tooltip: 'Edit Reward',
                                      icon: Icon(Icons.edit_outlined, size: 17, color: c.textSecondary),
                                      onPressed: () => showDialog(
                                        context: context,
                                        builder: (_) => CreateRewardDialog(
                                          options: state.options,
                                          initialRecipientType: rw['recipient_type_code']?.toString() ?? 'STUDENT',
                                          existingReward: Map<String, dynamic>.from(rw),
                                          onCreated: widget.onChanged,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete Reward',
                                      icon: const Icon(Icons.delete_outline, size: 17, color: XpPalette.rose),
                                      onPressed: () => _deleteReward(rw['id'].toString(), rw['title']?.toString() ?? ''),
                                    ),
                                  ],
                                  ElevatedButton(
                                    onPressed: outOfStock ? null : () => _redeem(rw, availableXp),
                                    style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                                    child: Text(outOfStock ? 'Out of Stock' : 'Redeem', style: const TextStyle(fontSize: 11)),
                                  ),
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
                    currentItemCount: catalogue.length,
                    totalRecords: totalRecords,
                    isLoading: state.isLoadingTab,
                    onPageChanged: (p) => notifier.updateFilters(page: p),
                    onPageSizeChanged: (sz) => notifier.updateFilters(pageSize: sz, page: 1),
                  ),
                  const SizedBox(height: 16),
                  XpSectionCard(
                    title: 'Redemption & Fulfillment Queue (${recentRedemptions.length})',
                    titleIcon: Icons.local_shipping_outlined,
                    child: recentRedemptions.isEmpty
                        ? Text('No reward redemptions recorded yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                        : Column(
                            children: recentRedemptions.map((r) {
                              final st = r['status_code']?.toString() ?? 'PENDING_APPROVAL';
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Text(xpSafeEmoji(r['icon']?.toString(), '🎁'), style: const TextStyle(fontSize: 22)),
                                title: Text('${r['recipient_name'] ?? 'Recipient'} — ${r['reward_title'] ?? ''}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Text('-${r['xp_cost_total'] ?? 0} XP • x${r['quantity'] ?? 1}', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    XpStatusPill(status: st),
                                    if (widget.canManage && st == 'PENDING_APPROVAL') ...[
                                      IconButton(tooltip: 'Approve', icon: const Icon(Icons.check_circle_outline, color: XpPalette.emerald, size: 18), onPressed: () => _redemptionAction(r['id'].toString(), 'approve')),
                                      IconButton(tooltip: 'Reject & Refund', icon: const Icon(Icons.cancel_outlined, color: XpPalette.rose, size: 18), onPressed: () => _redemptionAction(r['id'].toString(), 'reject')),
                                    ] else if (widget.canManage && st == 'APPROVED')
                                      IconButton(tooltip: 'Mark Delivered', icon: const Icon(Icons.local_shipping_outlined, color: XpPalette.primary, size: 18), onPressed: () => _redemptionAction(r['id'].toString(), 'deliver')),
                                  ],
                                ),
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
                      badge: 'FEATURED REWARD • ${featured['category_code'] ?? ''}',
                      title: featured['title']?.toString() ?? '',
                      subtitle: featured['description']?.toString() ?? '',
                      meta: '${formatXpNumber(featured['xp_cost'] as num?)} XP • ${featured['available_stock'] ?? 'Unlimited'} left',
                      ctaLabel: 'Redeem Reward →',
                      emoji: xpSafeEmoji(featured['icon']?.toString(), '🎁'),
                      onPressed: () => _redeem(featured, availableXp),
                    ),
                    const SizedBox(height: 14),
                  ],
                  XpSectionCard(
                    title: 'Rewards by Recipient',
                    titleIcon: Icons.pie_chart_rounded,
                    child: XpDonutChart(
                      centerValue: '${stats['total_issued'] ?? 0}',
                      centerLabel: 'Issued',
                      slices: [
                        (label: 'Students', value: (stats['student_rewards'] as num?)?.toDouble() ?? 0.0, color: XpPalette.primary),
                        (label: 'Teachers & Staff', value: (stats['staff_rewards'] as num?)?.toDouble() ?? 0.0, color: XpPalette.purple),
                        (label: 'Institutions', value: (stats['institution_rewards'] as num?)?.toDouble() ?? 0.0, color: XpPalette.emerald),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  XpSectionCard(
                    title: 'Reward Redemption Trend',
                    titleIcon: Icons.show_chart_rounded,
                    child: XpTrendAreaChart(
                      color: XpPalette.purple,
                      points: trends.map((t) => (label: (t['label'] ?? '').toString(), value: (t['xp_issued'] as num?)?.toDouble() ?? 0.0)).toList(),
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
