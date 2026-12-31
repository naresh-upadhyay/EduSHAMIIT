import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import '../../utils/download_helper.dart';
import '../../utils/tab_url_sync.dart';
import 'providers/leaderboard_xp_provider.dart';
import 'services/leaderboard_xp_api_service.dart';
import 'tabs/achievements_tab.dart';
import 'tabs/analytics_tab.dart';
import 'tabs/competitions_tab.dart';
import 'tabs/goals_okrs_tab.dart';
import 'tabs/leaderboard_tab.dart';
import 'tabs/overview_tab.dart';
import 'tabs/rewards_tab.dart';
import 'tabs/settings_tab.dart';
import 'widgets/xp_dialogs_and_drawers.dart';
import 'widgets/xp_goal_reward_dialogs.dart';
import 'widgets/xp_theme_and_header.dart';

int parseXpTabIndex(String? raw) {
  if (raw == null || raw.isEmpty) return 0;
  final asInt = int.tryParse(raw);
  if (asInt != null) return asInt.clamp(0, 7);
  switch (raw.toLowerCase().trim()) {
    case 'overview':
      return 0;
    case 'leaderboard':
    case 'rankings':
      return 1;
    case 'competitions':
      return 2;
    case 'goals':
    case 'okrs':
    case 'goals-okrs':
      return 3;
    case 'achievements':
    case 'badges':
      return 4;
    case 'rewards':
      return 5;
    case 'analytics':
      return 6;
    case 'settings':
    case 'approvals':
      return 7;
    default:
      return 0;
  }
}

class LeaderboardXpScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;
  final String? initialRecipientType;
  final String? currentUserId;
  final String? currentUserRole;
  final String? routeBasePath;

  const LeaderboardXpScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialRecipientType,
    this.currentUserId,
    this.currentUserRole,
    this.routeBasePath,
  });

  @override
  ConsumerState<LeaderboardXpScreen> createState() => _LeaderboardXpScreenState();
}

class _LeaderboardXpScreenState extends ConsumerState<LeaderboardXpScreen> {
  StreamSubscription<TabSyncEvent>? _tabSyncSub;
  static const _adminRoles = {
    'super_admin',
    'superadmin',
    'admin',
    'institute_admin',
    'director',
    'principal',
    'department_head',
    'hr',
  };

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (widget.routeBasePath != null) {
        updateTabUrl(widget.routeBasePath!, widget.initialTabIndex);
      }
      ref.read(leaderboardXpProvider.notifier).initialize(
            initialTab: widget.initialTabIndex,
            initialRecipient: widget.initialRecipientType,
            userId: widget.currentUserId,
          );
    });
    if (widget.routeBasePath != null) {
      _tabSyncSub = listenTabSyncForPath(widget.routeBasePath!, (tab) {
        if (!mounted) return;
        if (ref.read(leaderboardXpProvider).activeTab != tab) {
          ref.read(leaderboardXpProvider.notifier).setTab(
                tab,
                userId: widget.currentUserId,
              );
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant LeaderboardXpScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabIndex != widget.initialTabIndex) {
      Future.microtask(() {
        if (!mounted) return;
        if (ref.read(leaderboardXpProvider).activeTab != widget.initialTabIndex) {
          ref.read(leaderboardXpProvider.notifier).setTab(
                widget.initialTabIndex,
                userId: widget.currentUserId,
              );
        }
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    super.dispose();
  }

  bool get _canManage {
    final perm = ref.watch(permissionProvider);
    if (perm.isLoaded) {
      return perm.isSystemRoot ||
          perm.hasAnyPermission(const [
            'leaderboard_xp.feature.award_xp',
            'leaderboard_xp.screen.main.create',
            'leaderboard_xp.screen.main.update',
            'academic_teacher_portal.feature.award_xp',
          ]);
    }
    final role = (widget.currentUserRole ?? '').toLowerCase();
    return _adminRoles.contains(role) || role == 'teacher';
  }

  bool get _canManageSettings {
    final perm = ref.watch(permissionProvider);
    if (perm.isLoaded) {
      return perm.isSystemRoot ||
          perm.hasAnyPermission(const [
            'leaderboard_xp.feature.manage_rules',
            'leaderboard_xp.feature.approve_rewards',
            'leaderboard_xp.screen.main.tab.settings.view',
          ]);
    }
    final role = (widget.currentUserRole ?? '').toLowerCase();
    return _adminRoles.contains(role);
  }

  Future<void> _handleExport(String format) async {
    final state = ref.read(leaderboardXpProvider);
    final rType = (state.recipientSubTab == 'ALL' || state.recipientSubTab == 'STAFF_ALL')
        ? 'STUDENT'
        : state.recipientSubTab;
    try {
      final bytes = await LeaderboardXpApiService.instance.exportReportBytes(format, recipientType: rType);
      await getDownloadHelper().downloadBytes(bytes, 'edushamiit_xp_report_${rType.toLowerCase()}.$format');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported $format report (${bytes.length} bytes).')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  void _reloadCurrent() {
    ref.read(leaderboardXpProvider.notifier).loadCurrentTab(userId: widget.currentUserId);
  }

  void _onTabChanged(int idx) {
    ref.read(leaderboardXpProvider.notifier).setTab(idx, userId: widget.currentUserId);
    if (widget.routeBasePath != null) {
      updateTabUrl(widget.routeBasePath!, idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(leaderboardXpProvider);
    final notifier = ref.read(leaderboardXpProvider.notifier);
    final perm = ref.watch(permissionProvider);
    final visibleTabs = perm.isLoaded
        ? <int>[
            for (int i = 0; i < kXpTabPermissionKeys.length; i++)
              if (perm.canViewTab(kXpTabPermissionKeys[i])) i,
          ]
        : [for (int i = 0; i < kXpTabPermissionKeys.length; i++) i];
    final effectiveTab =
        visibleTabs.isNotEmpty && !visibleTabs.contains(state.activeTab)
            ? visibleTabs.first
            : state.activeTab;
    if (visibleTabs.isNotEmpty && !visibleTabs.contains(state.activeTab)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _onTabChanged(effectiveTab);
      });
    }

    final c = XpThemeColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: Column(
        children: [
          XpHeaderAndTabs(
            activeTab: effectiveTab,
            recipientSubTab: state.recipientSubTab,
            options: state.options,
            financialYear: state.financialYear,
            canManage: _canManage,
            onTabChanged: _onTabChanged,
            onRecipientChanged: (sub) => notifier.setRecipientSubTab(sub, userId: widget.currentUserId),
            onFinancialYearChanged: (fy) => notifier.updateFilters(financialYear: fy, userId: widget.currentUserId),
            onExport: _handleExport,
            onRefresh: () => notifier.refreshOptionsAndTab(userId: widget.currentUserId),
            onAwardXp: _canManage
                ? () => showDialog(
                      context: context,
                      builder: (_) => ManualAwardXpDialog(
                        options: state.options,
                        onSaved: _reloadCurrent,
                      ),
                    )
                : null,
            onOpenWallet: widget.currentUserId != null
                ? () => showDialog(
                      context: context,
                      builder: (_) => Align(
                        alignment: Alignment.centerRight,
                        child: Material(
                          child: RewardWalletDrawer(
                            recipientId: widget.currentUserId!,
                            canApprove: _canManageSettings,
                            onChanged: _reloadCurrent,
                          ),
                        ),
                      ),
                    )
                : null,
          ),
          if (state.errorMessage != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
              decoration: BoxDecoration(
                color: c.isDark ? const Color(0xFF3B1522) : const Color(0xFFFEE2E2),
                border: Border(bottom: BorderSide(color: XpPalette.rose.withValues(alpha: 0.4))),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, color: XpPalette.rose, size: 17),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.errorMessage!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.isDark ? const Color(0xFFFDA4AF) : XpPalette.rose, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(onPressed: _reloadCurrent, child: const Text('Retry')),
                ],
              ),
            ),
          if (state.isLoadingTab && state.hasDataForActiveTab)
            const LinearProgressIndicator(minHeight: 2.5)
          else
            const SizedBox(height: 2.5),
          Expanded(
            child: (state.isLoadingTab && !state.hasDataForActiveTab)
                ? const Center(child: CircularProgressIndicator())
                : _buildBody(effectiveTab),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(int activeTab) {
    switch (activeTab) {
      case 0:
        return OverviewTab(canManage: _canManage, onChanged: _reloadCurrent);
      case 1:
        return LeaderboardTab(canManage: _canManage, onChanged: _reloadCurrent);
      case 2:
        return CompetitionsTab(canManage: _canManage, onChanged: _reloadCurrent);
      case 3:
        return GoalsOkrsTab(canManage: _canManage, onChanged: _reloadCurrent);
      case 4:
        return AchievementsTab(canManage: _canManage, onChanged: _reloadCurrent);
      case 5:
        return RewardsTab(currentUserId: widget.currentUserId, canManage: _canManageSettings, onChanged: _reloadCurrent);
      case 6:
        return AnalyticsTab(onExport: _handleExport);
      case 7:
        return SettingsTab(
          canManageSettings: _canManageSettings,
          canApprove: _canManageSettings,
          onChanged: () => ref.read(leaderboardXpProvider.notifier).refreshOptionsAndTab(userId: widget.currentUserId),
        );
      default:
        return OverviewTab(canManage: _canManage, onChanged: _reloadCurrent);
    }
  }
}
