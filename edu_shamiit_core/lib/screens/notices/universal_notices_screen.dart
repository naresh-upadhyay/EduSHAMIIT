import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../screens/library/widgets/dialogs/premium_date_range_dialog.dart';
import '../../utils/tab_url_sync.dart';
import 'providers/notice_provider.dart';
import 'message_queue/message_queue_screen.dart';
import 'message_queue/providers/message_queue_provider.dart';
import 'widgets/notice_header_bar.dart';
import 'widgets/notice_tabs_bar.dart';
import 'widgets/notice_filter_bar.dart';
import 'widgets/notice_active_filter_chips.dart';
import 'widgets/notice_table_view.dart';
import 'widgets/notice_card_view.dart';
import 'widgets/notice_analytics_sidebar.dart';
import 'widgets/notice_pagination_bar.dart';
import 'widgets/dialogs/notice_detail_dialog.dart';

class UniversalNoticesScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialNoticeId;
  const UniversalNoticesScreen({super.key, this.initialTab = 0, this.initialNoticeId});

  @override
  ConsumerState<UniversalNoticesScreen> createState() => _UniversalNoticesScreenState();
}

class _UniversalNoticesScreenState extends ConsumerState<UniversalNoticesScreen> {
  static const List<String> _tabIds = [
    'all',
    'my',
    'institute',
    'department',
    'drafts',
    'scheduled',
    'pending_approval',
    'expired',
    'archived',
  ];

  static const Map<String, int> _tabIdToIndex = {
    'all': 0,
    'my': 1,
    'institute': 2,
    'department': 3,
    'drafts': 4,
    'scheduled': 5,
    'pending_approval': 6,
    'expired': 7,
    'archived': 8,
    'message_queue': 9,
  };

  bool _isMessageQueueMode = false;
  StreamSubscription<TabSyncEvent>? _tabSyncSub;
  String? _openedNoticeId;

  @override
  void initState() {
    super.initState();
    _isMessageQueueMode = widget.initialTab == 9;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      updateTabUrl('/admin/announcements', widget.initialTab);
      if (!_isMessageQueueMode && widget.initialTab >= 0 && widget.initialTab < _tabIds.length) {
        ref.read(noticeProvider.notifier).setTab(_tabIds[widget.initialTab]);
      }
      await ref.read(noticeProvider.notifier).refreshAll();
      final nid = widget.initialNoticeId?.trim() ??
          GoRouter.maybeOf(context)?.routeInformationProvider.value.uri.queryParameters['notice_id']?.trim() ??
          '';
      if (mounted && nid.isNotEmpty && _openedNoticeId != nid) {
        _openedNoticeId = nid;
        final u = ref.read(authProvider).userData ?? const {};
        showDialog(
          context: context,
          builder: (_) => NoticeDetailDialog(
            noticeId: nid,
            userRole: (u['role'] ?? 'admin').toString(),
            currentUserId: (u['id'] ?? '').toString(),
          ),
        );
      }
    });
    _tabSyncSub = listenTabSyncForPath('/admin/announcements', (tab) {
      if (!mounted) return;
      if (tab == 9) {
        if (!_isMessageQueueMode) setState(() => _isMessageQueueMode = true);
      } else if (tab >= 0 && tab < _tabIds.length) {
        if (_isMessageQueueMode) setState(() => _isMessageQueueMode = false);
        if (ref.read(noticeProvider).activeTab != _tabIds[tab]) {
          ref.read(noticeProvider.notifier).setTab(_tabIds[tab]);
        }
      }
    });
  }

  void _syncRouteAndSidebar(String tabId) {
    final tabIndex = _tabIdToIndex[tabId] ?? 0;
    final isMq = tabIndex == 9;
    setState(() => _isMessageQueueMode = isMq);
    if (!isMq) {
      ref.read(noticeProvider.notifier).setTab(tabId);
    }

    String currentPath = '/admin/announcements';
    try {
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        final uriPath = router.routeInformationProvider.value.uri.path;
        if (uriPath.isNotEmpty) currentPath = uriPath;
        router.go('$currentPath?tab=$tabIndex');
      }
    } catch (_) {}

    updateTabUrl(currentPath, tabIndex);
    Future.microtask(dispatchTabChanged);
  }

  @override
  void didUpdateWidget(covariant UniversalNoticesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.initialTab == 9) {
          setState(() => _isMessageQueueMode = true);
        } else {
          setState(() => _isMessageQueueMode = false);
          if (widget.initialTab >= 0 && widget.initialTab < _tabIds.length) {
            ref.read(noticeProvider.notifier).setTab(_tabIds[widget.initialTab]);
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    super.dispose();
  }

  void _openAdvancedFiltersDrawer(BuildContext context) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final state = ref.watch(noticeProvider);
        final notifier = ref.read(noticeProvider.notifier);

        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Advanced Filters', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Date Range Picker Button
              OutlinedButton.icon(
                onPressed: () async {
                  final res = await PremiumDateRangeDialog.show(
                    context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                    initialDateRange: (state.fromDate != null && state.toDate != null)
                        ? DateTimeRange(start: state.fromDate!, end: state.toDate!)
                        : null,
                    title: 'Filter Notices by Date Range',
                  );
                  if (res == null) return;
                  if (res.isCleared) {
                    notifier.setDateRange(null, null);
                    return;
                  }
                  final range = res.toDateTimeRange();
                  if (range != null) {
                    notifier.setDateRange(range.start, range.end);
                  }
                },
                icon: const Icon(Icons.date_range_rounded, size: 16),
                label: Text(
                  state.fromDate != null
                      ? 'Date Range Selected'
                      : 'Filter by Date Range',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),

              // Reset All Action
              ElevatedButton(
                onPressed: () {
                  notifier.resetFilters();
                  Navigator.of(ctx).pop();
                },
                style: ElevatedButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, foregroundColor: Colors.white),
                child: const Text('Apply & Reset Filters'),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final state = ref.watch(noticeProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final userRole = authState.userData?['role']?.toString() ?? authState.role.name;
    final currentUserId = authState.userData?['id']?.toString() ?? '';
    final rLower = userRole.toLowerCase();
    final canViewMessageQueue = ['super_admin', 'admin', 'principal', 'vice_principal', 'director', 'accountant', 'hr'].contains(rLower);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isExtraWideDesktop = constraints.maxWidth >= 1400;
            final isMobile = constraints.maxWidth < 768;

            return RefreshIndicator(
              onRefresh: () async {
                if (_isMessageQueueMode) {
                  await ref.read(messageQueueProvider.notifier).refreshAll();
                } else {
                  await ref.read(noticeProvider.notifier).refreshAll();
                }
              },
              color: Theme.of(context).colorScheme.primary,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: isMobile ? 12 : 20,
                  vertical: isMobile ? 12 : 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. Header Bar
                    NoticeHeaderBar(
                      userRole: userRole,
                      onRefresh: () {
                        if (_isMessageQueueMode) {
                          ref.read(messageQueueProvider.notifier).refreshAll();
                        } else {
                          ref.read(noticeProvider.notifier).refreshAll();
                        }
                      },
                    ),

                    // 2. Role-adapted Tabs Bar (with Message Queue left of Archived)
                    NoticeTabsBar(
                      userRole: userRole,
                      isMessageQueueActive: _isMessageQueueMode,
                      onTabSelected: _syncRouteAndSidebar,
                      onOpenMessageQueue: canViewMessageQueue
                          ? () => _syncRouteAndSidebar('message_queue')
                          : null,
                      onSelectNoticeTab: () {},
                    ),
                    const SizedBox(height: 14),

                    if (_isMessageQueueMode) ...[
                      MessageQueueScreen(userRole: userRole),
                    ] else ...[

                    // 3. Search & Filter Bar
                    NoticeFilterBar(
                      onOpenAdvancedFilters: () => _openAdvancedFiltersDrawer(context),
                    ),

                    // 4. Active Filters Chips
                    const NoticeActiveFilterChips(),
                    const SizedBox(height: 14),

                    // 5. Main Content Area (2-column layout only when screen width >= 1400px, otherwise full-width for perfect readability)
                    if (isExtraWideDesktop)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Left Column: Table / Cards + Pagination
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildNoticeListContent(state, isDark, userRole, currentUserId),
                                const SizedBox(height: 16),
                                const NoticePaginationBar(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 20),

                          // Right Column: Analytics & Quick Actions Panel (320px)
                          SizedBox(
                            width: 320,
                            child: NoticeAnalyticsSidebar(userRole: userRole),
                          ),
                        ],
                      )
                    else
                      // Standard Desktop, Laptop, Tablet & Mobile Layout (Full Width Data Grid)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildNoticeListContent(state, isDark, userRole, currentUserId),
                          const SizedBox(height: 16),
                          const NoticePaginationBar(),
                          const SizedBox(height: 24),
                          NoticeAnalyticsSidebar(userRole: userRole),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildNoticeListContent(NoticeState state, bool isDark, String userRole, String currentUserId) {
    if (state.isLoading) {
      return Container(
        height: 280,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        child: Center(
          child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary),
        ),
      );
    }

    if (state.error != null) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 36, color: Colors.red),
            const SizedBox(height: 8),
            Text('Error loading notices: ${state.error}', style: const TextStyle(color: Colors.red, fontSize: 13)),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => ref.read(noticeProvider.notifier).fetchNotices(),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (state.notices.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(40),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.notifications_off_outlined, size: 28, color: Theme.of(context).colorScheme.primary),
            ),
            const SizedBox(height: 14),
            Text(
              'No notices found',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              state.hasActiveFilters
                  ? 'Try adjusting your search or active filters.'
                  : 'There are no active notices published in this category yet.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              ),
              textAlign: TextAlign.center,
            ),
            if (state.hasActiveFilters) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => ref.read(noticeProvider.notifier).resetFilters(),
                child: const Text('Clear Filters'),
              ),
            ],
          ],
        ),
      );
    }

    if (state.isTableView) {
      return NoticeTableView(
        notices: state.notices,
        userRole: userRole,
        currentUserId: currentUserId,
      );
    } else {
      return NoticeCardView(
        notices: state.notices,
        userRole: userRole,
        currentUserId: currentUserId,
      );
    }
  }
}
