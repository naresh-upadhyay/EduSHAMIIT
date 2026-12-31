import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_admin/screens/admin_search_catalog.dart';
import 'package:edu_shamiit_admin/student/core/providers/student_providers.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/student/shared/providers/shell_topbar_provider.dart';

/// Shell scaffold that wraps all student screens.
/// Supports flexible navigation across Mobile, Tablet, and Desktop:
/// - Slide-from-left edge Drawer on every device
/// - Top-left corner toggle / menu button accessible on every screen
/// - Collapsible Desktop sidebar (Expanded 228px / Compact Rail 72px / Hidden)
enum _SidebarMode { expanded, rail }

class StudentShellScaffold extends ConsumerStatefulWidget {
  final Widget child;
  final String? location;

  const StudentShellScaffold({super.key, required this.child, this.location});

  // Organized Student / Parent Portal Navigation (5 Logical Domains)
  static const _sidebarItems = [
    // 1. WORKSPACE & LEARNING
    _NavItem(
      icon: Icons.dashboard_rounded,
      emoji: '🏠',
      label: 'Dashboard',
      route: '/student/dashboard',
      section: _StudentNavSection.workspaceLearning,
      keywords: 'home overview summary kpi',
    ),
    _NavItem(
      icon: Icons.auto_stories_rounded,
      emoji: '🎓',
      label: 'LMS (Learning)',
      route: '/student/lms',
      section: _StudentNavSection.workspaceLearning,
      keywords: 'courses lectures videos notes study',
    ),
    _NavItem(
      icon: Icons.videocam_rounded,
      emoji: '🔴',
      label: 'Live Classes',
      route: '/student/live-classes',
      section: _StudentNavSection.workspaceLearning,
      keywords: 'join stream class meeting video',
    ),
    _NavItem(
      icon: Icons.assignment_rounded,
      emoji: '📝',
      label: 'Work Assignments',
      route: '/student/homework',
      section: _StudentNavSection.workspaceLearning,
      keywords: 'homework tasks projects submit',
    ),
    _NavItem(
      icon: Icons.smart_toy_rounded,
      emoji: '🤖',
      label: 'AI Chat',
      route: '/student/ai-chat',
      section: _StudentNavSection.workspaceLearning,
      keywords: 'tutor assistant help copilot',
    ),

    // 2. EXAMS & PROGRESS
    _NavItem(
      icon: Icons.calendar_month_rounded,
      emoji: '📅',
      label: 'Calendar',
      route: '/student/calendar',
      section: _StudentNavSection.examsProgress,
      keywords: 'schedule timetable events dates',
    ),
    _NavItem(
      icon: Icons.fact_check_rounded,
      emoji: '📋',
      label: 'Attendance',
      route: '/student/attendance',
      section: _StudentNavSection.examsProgress,
      keywords: 'present absent register percentage',
    ),
    _NavItem(
      icon: Icons.quiz_rounded,
      emoji: '✍️',
      label: 'Exams',
      route: '/student/exams',
      section: _StudentNavSection.examsProgress,
      keywords: 'test quiz mock assessment schedule',
    ),
    _NavItem(
      icon: Icons.bar_chart_rounded,
      emoji: '📊',
      label: 'Results',
      route: '/student/results',
      section: _StudentNavSection.examsProgress,
      keywords: 'marks grades report card gpa',
    ),
    _NavItem(
      icon: Icons.emoji_events_rounded,
      emoji: '🏆',
      label: 'Leaderboard & XP',
      route: '/student/achievements',
      section: _StudentNavSection.examsProgress,
      keywords: 'badges rewards xp rank streaks',
    ),

    // 3. FEES & CAMPUS LIFE
    _NavItem(
      icon: Icons.payment_rounded,
      emoji: '💳',
      label: 'Fees',
      route: '/student/fees',
      section: _StudentNavSection.feesCampus,
      keywords: 'dues receipts invoices pay online',
    ),
    _NavItem(
      icon: Icons.local_library_rounded,
      emoji: '📖',
      label: 'Library',
      route: '/student/library',
      section: _StudentNavSection.feesCampus,
      keywords: 'books issue return catalog',
    ),
    _NavItem(
      icon: Icons.directions_bus_rounded,
      emoji: '🚌',
      label: 'Transport',
      route: '/student/transport',
      section: _StudentNavSection.feesCampus,
      keywords: 'bus route stop live tracking',
    ),
    _NavItem(
      icon: Icons.mail_rounded,
      emoji: '✉️',
      label: 'Leave',
      route: '/student/leave-application',
      section: _StudentNavSection.feesCampus,
      keywords: 'absence request permission approval',
    ),
    _NavItem(
      icon: Icons.night_shelter_rounded,
      emoji: '🏨',
      label: 'Hostel & Outings',
      route: '/student/hostel',
      section: _StudentNavSection.feesCampus,
      keywords: 'hostel outing leave gate pass warden',
    ),

    // 4. COMMUNICATION
    _NavItem(
      icon: Icons.chat_rounded,
      emoji: '💬',
      label: 'Messages',
      route: '/student/messaging',
      section: _StudentNavSection.communication,
      keywords: 'chat teachers peers inbox',
    ),
    _NavItem(
      icon: Icons.campaign_rounded,
      emoji: '📢',
      label: 'Notices',
      route: '/student/notices',
      section: _StudentNavSection.communication,
      keywords: 'circulars announcements board',
    ),
    _NavItem(
      icon: Icons.notifications_active_rounded,
      emoji: '🔔',
      label: 'Alerts & Notifications',
      route: '/student/alerts-notifications',
      section: _StudentNavSection.communication,
      keywords: 'alerts updates reminders',
    ),

    // 5. DOCUMENTS & ACCOUNT
    _NavItem(
      icon: Icons.assignment_turned_in_rounded,
      emoji: '📬',
      label: 'My Requests',
      route: '/student/my-requests',
      section: _StudentNavSection.documentsAccount,
      keywords: 'status approvals leave outing revaluation tracking',
    ),
    _NavItem(
      icon: Icons.folder_special_rounded,
      emoji: '📁',
      label: 'Documents',
      route: '/student/documents',
      section: _StudentNavSection.documentsAccount,
      keywords: 'certificates id card downloads files',
    ),
    _NavItem(
      icon: Icons.person_rounded,
      emoji: '👤',
      label: 'Profile',
      route: '/student/profile',
      section: _StudentNavSection.documentsAccount,
      keywords: 'account settings password theme',
    ),
  ];

  static int _selectedIndex(String location, List<_NavItem> items) {
    for (int i = 0; i < items.length; i++) {
      if (location == items[i].route) return i;
    }
    final locPath = Uri.parse(location).path;
    final locSegments = Uri.parse(locPath).pathSegments;
    int bestMatchIndex = 0;
    int maxMatchedSegments = -1;
    for (int i = 0; i < items.length; i++) {
      final routePath = Uri.parse(items[i].route).path;
      final routeSegments = Uri.parse(routePath).pathSegments;
      if (routeSegments.length <= locSegments.length) {
        bool match = true;
        for (int j = 0; j < routeSegments.length; j++) {
          if (routeSegments[j] != locSegments[j]) {
            match = false;
            break;
          }
        }
        if (match && routeSegments.length > maxMatchedSegments) {
          maxMatchedSegments = routeSegments.length;
          bestMatchIndex = i;
        }
      }
    }
    return bestMatchIndex;
  }

  @override
  ConsumerState<StudentShellScaffold> createState() => _StudentShellScaffoldState();
}

class _StudentShellScaffoldState extends ConsumerState<StudentShellScaffold> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  _SidebarMode _desktopMode = _SidebarMode.expanded;
  bool _desktopInitialized = false;
  bool _globalSearchOpen = false;
  StreamSubscription? _ctrlKSub;
  StreamSubscription<Map<String, dynamic>>? _realtimeNotifSub;
  StreamSubscription<bool>? _visibilitySub;
  DateTime _lastAlertsFetchAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _alertsTimer;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _ctrlKSub = interceptAdminCtrlK();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _lastAlertsFetchAt = DateTime.now();
        ref.read(notificationsProvider.notifier).fetchNotifications();
      } catch (_) {}
      unawaited(RealtimeEventService.instance.ensureConnected());
      _realtimeNotifSub?.cancel();
      _realtimeNotifSub =
          RealtimeEventService.instance.onPrefix('notification.').listen((_) {
        if (!mounted) return;
        try {
          _lastAlertsFetchAt = DateTime.now();
          ref.read(notificationsProvider.notifier).fetchNotifications();
        } catch (_) {}
      });
      _visibilitySub?.cancel();
      _visibilitySub =
          PageVisibilityService.instance.onVisibilityChanged.listen((visible) {
        if (!mounted ||
            !visible ||
            RealtimeEventService.instance.isConnected ||
            DateTime.now().difference(_lastAlertsFetchAt).inSeconds < 60) {
          return;
        }
        try {
          _lastAlertsFetchAt = DateTime.now();
          ref.read(notificationsProvider.notifier).fetchNotifications();
        } catch (_) {}
      });
      _alertsTimer?.cancel();
      _alertsTimer = Timer.periodic(const Duration(seconds: 180), (_) {
        if (!mounted ||
            RealtimeEventService.instance.isConnected ||
            !PageVisibilityService.instance.isVisible) {
          return;
        }
        try {
          _lastAlertsFetchAt = DateTime.now();
          ref.read(notificationsProvider.notifier).fetchNotifications();
        } catch (_) {}
      });
    });
  }

  @override
  void dispose() {
    _alertsTimer?.cancel();
    _realtimeNotifSub?.cancel();
    _visibilitySub?.cancel();
    _ctrlKSub?.cancel();
    super.dispose();
  }

  Future<void> _saveStudentDisplayPreferences({
    String? themeMode,
    double? zoomScale,
    bool? hideHorizontalScrollbar,
  }) async {
    final patch = <String, dynamic>{
      if (themeMode != null) 'preferred_theme': normalizeVisualMode(themeMode),
      if (zoomScale != null) 'preferred_zoom_scale': normalizeZoomScale(zoomScale),
      if (hideHorizontalScrollbar != null)
        'preferred_hide_horizontal_scrollbar': hideHorizontalScrollbar,
    };
    if (patch.isNotEmpty) {
      await ref.read(authProvider.notifier).updateUserData(patch);
    }
    try {
      await ApiService().post('/admin/institutes/my-profile/preferences', {
        if (themeMode != null) 'preferredTheme': normalizeVisualMode(themeMode),
        if (zoomScale != null) 'preferredZoomScale': normalizeZoomScale(zoomScale),
        if (hideHorizontalScrollbar != null)
          'preferredHideHorizontalScrollbar': hideHorizontalScrollbar,
      });
    } catch (_) {}
  }

  Future<void> _openStudentGlobalSearch() async {
    if (_globalSearchOpen || !mounted) return;
    _globalSearchOpen = true;
    final perm = ref.read(permissionProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    try {
      await showDialog(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => GlobalSearchPaletteDialog(
          catalog: buildStudentSearchCatalog(),
          quickCommands: [
            GlobalSearchEntry(
              id: 'stu_cmd_theme',
              title: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
              breadcrumb: 'Command • Toggle theme immediately',
              route: '',
              kind: 'Command',
              category: 'Quick Actions',
              icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              onAction: () {
                final next = isDark ? 'Light' : 'Dark';
                ref.read(userAppearanceProvider.notifier).setThemeMode(next);
                _saveStudentDisplayPreferences(themeMode: next);
              },
            ),
            GlobalSearchEntry(
              id: 'stu_cmd_zoom_100',
              title: 'Reset Desktop Zoom to 100%',
              breadcrumb: 'Command • Restore default 100% viewport zoom',
              route: '',
              kind: 'Command',
              category: 'Quick Actions',
              icon: Icons.refresh_rounded,
              onAction: () {
                ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(1.0);
                _saveStudentDisplayPreferences(zoomScale: 1.0);
              },
            ),
          ],
          defaultPinnedIds: const [
            'stu_dash',
            'stu_lms',
            'stu_exams',
            'stu_fees',
            'stu_profile',
          ],
          historyPrefsKey: 'student_global_search_recent_v1',
          pinnedPrefsKey: 'student_global_search_pinned_v1',
          canAccessPermission: (route) =>
              route == null || !perm.isLoaded || perm.canAccessRoute(route),
          liveSearch: queryStudentLiveSearch,
          searchHint: 'Search portal modules, courses, notices...',
          onNavigate: (route) {
            if (mounted) context.go(route);
          },
        ),
      );
    } finally {
      _globalSearchOpen = false;
    }
  }

  void _navigateTo(_NavItem item) {
    final shellNav = studentShellKey.currentState;
    if (shellNav != null) {
      while (shellNav.canPop()) {
        shellNav.pop();
      }
    }
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      _scaffoldKey.currentState?.closeDrawer();
    }
    context.go(item.route);
  }

  void _toggleExpandRail() {
    setState(() {
      _desktopMode = _desktopMode == _SidebarMode.expanded
          ? _SidebarMode.rail
          : _SidebarMode.expanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final userId = ref.watch(authProvider).userData?['id'] as String? ?? '';
    String currentLoc = widget.location ?? '';
    if (currentLoc.isEmpty) {
      try {
        currentLoc = GoRouterState.of(context).uri.toString();
      } catch (_) {
        try {
          currentLoc = GoRouter.of(context).routeInformationProvider.value.uri.toString();
        } catch (_) {}
      }
    }

    final width = MediaQuery.sizeOf(context).width;
    if (!_desktopInitialized) {
      _desktopInitialized = true;
      _desktopMode = width >= 1200 ? _SidebarMode.expanded : _SidebarMode.rail;
    }

    final perm = ref.watch(permissionProvider);
    final visibleItems = perm.isLoaded
        ? StudentShellScaffold._sidebarItems
            .where((item) => perm.canAccessRoute(item.route))
            .toList()
        : StudentShellScaffold._sidebarItems;
    final selected = StudentShellScaffold._selectedIndex(currentLoc, visibleItems);
    final currentLabel = (selected >= 0 && selected < visibleItems.length)
        ? visibleItems[selected].label
        : 'Student Portal';

    final parsedLoc = Uri.tryParse(currentLoc);
    final currentPath = (parsedLoc?.path ?? currentLoc).isEmpty ? '/' : (parsedLoc?.path ?? currentLoc);
    final hasFromOverlayParam = (parsedLoc?.queryParameters['from'] ?? '').isNotEmpty;
    const topLevelAliases = <String>{
      '/student/work',
      '/student/notifications',
      '/student/leaderboard',
      '/student/live-classes/recordings',
      '/student/live-classes/whiteboard',
    };
    final bool isTopLevelDrawerRoute = !(hasFromOverlayParam && canPopRoute(context)) &&
        (StudentShellScaffold._sidebarItems.any((i) => i.route == currentPath) ||
            topLevelAliases.contains(currentPath));

    final isAiChat = currentLoc.contains('/ai-chat');
    final isMessaging = currentLoc.contains('/messaging');
    final isExam = currentLoc.contains('/student/exams');
    final isLiveRoom = currentLoc.contains('/live-classes/room') ||
        currentLoc.contains('/meet/');
    final isDesktop = Responsive.isDesktop(context);
    final showDockedSidebar = isDesktop;
    final isSidebarExtended = _desktopMode == _SidebarMode.expanded;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final drawerWidget = Drawer(
      width: 278,
      backgroundColor: theme.cardColor,
      surfaceTintColor: Colors.transparent,
      child: SafeArea(
        child: _DesktopSidebar(
          items: visibleItems,
          selectedIndex: selected,
          isExtended: true,
          isDrawer: true,
          onToggle: () => _scaffoldKey.currentState?.closeDrawer(),
          onOpenGlobalSearch: _openStudentGlobalSearch,
          onItemTap: _navigateTo,
        ),
      ),
    );

    final scopedChild = AppShellNavigationScope(
      hasLeftDrawer: true,
      isTopLevelDrawerRoute: isTopLevelDrawerRoute,
      showShellTopBar: true,
      activeScreenLabel: currentLabel,
      child: widget.child,
    );

    final Widget bodyContent = showDockedSidebar
        ? Row(
            children: [
              GestureDetector(
                onHorizontalDragEnd: (details) {
                  final vx = details.primaryVelocity ?? 0;
                  if (vx < -220 && _desktopMode == _SidebarMode.expanded) {
                    setState(() => _desktopMode = _SidebarMode.rail);
                  } else if (vx > 220 && _desktopMode == _SidebarMode.rail) {
                    setState(() => _desktopMode = _SidebarMode.expanded);
                  }
                },
                child: _DesktopSidebar(
                  items: visibleItems,
                  selectedIndex: selected,
                  isExtended: isSidebarExtended,
                  onToggle: _toggleExpandRail,
                  onOpenGlobalSearch: _openStudentGlobalSearch,
                  onItemTap: _navigateTo,
                ),
              ),
              VerticalDivider(
                thickness: 1,
                width: 1,
                color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildDesktopStudentTopBar(
                      context,
                      isDark,
                      theme,
                      currentLabel,
                    ),
                    Expanded(child: scopedChild),
                  ],
                ),
              ),
            ],
          )
        : Column(
            children: [
              _TopCornerNavBar(
                currentLabel: currentLabel,
                currentPath: currentPath,
                showPinSidebarButton: false,
                onMenuTap: () => _scaffoldKey.currentState?.openDrawer(),
                onPinSidebar: null,
                onSearchTap: _openStudentGlobalSearch,
                onSaveDisplayPreferences: _saveStudentDisplayPreferences,
              ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: scopedChild,
                ),
              ),
            ],
          );

    final Widget shell = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openStudentGlobalSearch,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _openStudentGlobalSearch,
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
          if (isDesktop) _toggleExpandRail();
        },
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () {
          final next = normalizeZoomScale(ref.read(userAppearanceProvider).desktopZoomScale + 0.05);
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(next);
          _saveStudentDisplayPreferences(zoomScale: next);
        },
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () {
          final next = normalizeZoomScale(ref.read(userAppearanceProvider).desktopZoomScale - 0.05);
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(next);
          _saveStudentDisplayPreferences(zoomScale: next);
        },
        const SingleActivator(LogicalKeyboardKey.digit0, control: true): () {
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(1.0);
          _saveStudentDisplayPreferences(zoomScale: 1.0);
        },
      },
      child: Scaffold(
      key: _scaffoldKey,
      resizeToAvoidBottomInset: false,
      drawer: drawerWidget,
      drawerEdgeDragWidth: 52,
      drawerEnableOpenDragGesture: true,
      body: bodyContent,
      floatingActionButton: (isAiChat || isMessaging || isExam || isLiveRoom)
          ? null
          : AiFab(
              gradient: AppGradients.studentPrimary,
              onPressed: () =>
                  context.push('/student/ai-chat?from=${Uri.encodeComponent(currentLoc)}'),
            ),
      ),
    );

    if (userId.isEmpty) return shell;
    final instId = (ref.watch(authProvider).userData?['institute_id'] ?? '').toString();
    return InAppNotificationOverlay(
      userId: userId,
      userRole: 'student',
      instituteId: instId.isNotEmpty ? instId : null,
      onNotificationReceived: (_) {
        try {
          ref.read(notificationsProvider.notifier).fetchNotifications();
        } catch (_) {}
      },
      onNavigate: (r) => shamiitSmartNavigate(context, r),
      child: shell,
    );
  }

  Widget _buildDesktopStudentTopBar(
    BuildContext context,
    bool isDark,
    ThemeData theme,
    String currentLabel,
  ) {
    final user = ref.watch(authProvider).userData;
    final fullName = (user?['full_name'] ?? 'Student').toString();
    final initials = fullName.trim().isNotEmpty ? fullName.trim()[0].toUpperCase() : 'S';
    final primary = theme.colorScheme.primary;
    return Container(
      height: 58,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0B1120) : Colors.white,
        border: Border(
          bottom: BorderSide(color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: primary.withValues(alpha: isDark ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: primary.withValues(alpha: 0.28)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.school_rounded, size: 14, color: primary),
                const SizedBox(width: 6),
                Text(
                  currentLabel,
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: Alignment.center,
              child: TopHeaderGlobalSearchTrigger(
                onTap: _openStudentGlobalSearch,
                placeholder: 'Search courses, exams, fees, notices...',
              ),
            ),
          ),
          const SizedBox(width: 12),
          TopBarNotificationPopoverButton(
            compact: true,
            portalPrefix: '/student',
            unreadCount: ref.watch(notificationsProvider).unreadCount,
            alerts: [
              for (final n in ref.watch(notificationsProvider).notifications.take(12))
                TopBarAlertItem(
                  id: n.id,
                  title: n.title,
                  subtitle: n.message,
                  severity: n.type,
                  timeLabel: DateFormatter.formatDateTime(n.createdAt.toIso8601String(), fallback: ''),
                  isRead: n.isRead,
                  actionUrl: n.actionUrl,
                  referenceType: n.referenceType,
                  referenceId: n.referenceId,
                  category: n.category,
                  metadata: n.metadata,
                  route: n.actionUrl ?? '/student/alerts-notifications',
                ),
            ],
            onRefresh: () => ref.read(notificationsProvider.notifier).fetchNotifications(),
            onMarkAllRead: () => ref.read(notificationsProvider.notifier).markAllAsRead(),
            onAlertTap: (alert) {
              if (alert.id.isNotEmpty && !alert.isRead) {
                ref.read(notificationsProvider.notifier).markAsRead(alert.id);
              }
              shamiitSmartNavigate(context, alert.resolvedRoute('/student'));
            },
            onOpenAll: (route) => shamiitSmartNavigate(
              context,
              route ?? '/student/alerts-notifications',
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Keyboard Shortcuts (?)',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const TopBarShortcutsDialog(),
            ),
            icon: const Icon(Icons.keyboard_rounded, size: 19),
          ),
          const SizedBox(width: 4),
          TopBarDisplayMenuButton(
            onSavePreferences: _saveStudentDisplayPreferences,
            onOpenProfilePreferences: () => context.go('/student/profile'),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
            onPressed: () async {
              final next = isDark ? 'Light' : 'Dark';
              await ref.read(userAppearanceProvider.notifier).setThemeMode(next);
              await _saveStudentDisplayPreferences(themeMode: next);
            },
            icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 20),
          ),
          const SizedBox(width: 6),
          ShamiitRouteLink(
            route: '/student/profile',
            onTapOverride: () => shamiitSmartNavigate(context, '/student/profile'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: primary,
                    child: Text(
                      initials,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    fullName,
                    style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopCornerNavBar extends ConsumerWidget {
  final String currentLabel;
  final String currentPath;
  final bool showPinSidebarButton;
  final VoidCallback onMenuTap;
  final VoidCallback? onPinSidebar;
  final VoidCallback? onSearchTap;
  final SaveDisplayPreferencesCallback? onSaveDisplayPreferences;

  const _TopCornerNavBar({
    required this.currentLabel,
    required this.currentPath,
    required this.showPinSidebarButton,
    required this.onMenuTap,
    this.onPinSidebar,
    this.onSearchTap,
    this.onSaveDisplayPreferences,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final topPad = MediaQuery.paddingOf(context).top;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = Responsive.isMobile(context);
    final isTablet = Responsive.isTablet(context);

    final rawCtx = ref.watch(shellTopBarContextProvider);
    final activeCtx = (rawCtx != null && currentPath.startsWith(rawCtx.routePrefix))
        ? rawCtx
        : null;

    final wards = activeCtx?.wards ?? const <WardSummary>[];
    final showWardPicker = activeCtx != null &&
        (wards.length > 1 ||
            (activeCtx.requesterRole == 'parent' && wards.isNotEmpty));
    final WardSummary? activeWard = wards.isEmpty
        ? null
        : wards.firstWhere(
            (w) => w.id == activeCtx?.selectedWardId,
            orElse: () => wards.first,
          );

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final double barHeight = isTablet ? 48.0 : 42.0;
    final double hPadRight = isTablet ? 16.0 : 8.0;
    final double hPadLeft = isTablet ? 12.0 : 6.0;
    final double vPad = isTablet ? 6.0 : 4.0;

    return Container(
      padding: EdgeInsets.fromLTRB(hPadLeft, topPad + vPad, hPadRight, vPad),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      child: SizedBox(
        height: barHeight,
        child: Row(
          children: [
            IconButton(
              icon: Icon(
                Icons.menu_rounded,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                size: 22,
              ),
              tooltip: 'Open Navigation Sidebar',
              onPressed: onMenuTap,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            Container(
              width: isTablet ? 30 : 28,
              height: isTablet ? 30 : 28,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF4F46E5), Color(0xFF6366F1)],
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(
                child: Text('📖', style: TextStyle(fontSize: isTablet ? 15 : 14)),
              ),
            ),
            if (!isMobile || width >= 380 || !showWardPicker) ...[
              const SizedBox(width: 8),
              Text(
                'EduSHAMIIT',
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: isTablet ? 15 : 14,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
            const SizedBox(width: 7),
            Flexible(
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isTablet ? 10 : 8,
                  vertical: isTablet ? 4 : 3,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF4F46E5).withValues(alpha: 0.22)
                      : const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  currentLabel,
                  style: TextStyle(
                    fontSize: isTablet ? 11.5 : 11,
                    fontWeight: FontWeight.w700,
                    color: isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4F46E5),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (isTablet && (activeCtx?.subtitle ?? '').isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '• ${activeCtx!.subtitle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                ),
              ),
            ],
            if (activeCtx != null || (showPinSidebarButton && onPinSidebar != null))
              const Spacer(),
            if (showWardPicker && activeWard != null)
              Padding(
                padding: EdgeInsets.only(right: isTablet ? 6 : 2),
                child: PopupMenuButton<String>(
                  tooltip: 'Switch Ward',
                  onSelected: (val) => activeCtx.onSelectWard?.call(val),
                  itemBuilder: (ctx) => wards
                      .map(
                        (w) => PopupMenuItem<String>(
                          value: w.id,
                          child: Row(
                            children: [
                              Icon(
                                w.id == activeWard.id
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_off,
                                size: 16,
                                color: const Color(0xFF4F46E5),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${w.fullName}${w.className.isNotEmpty ? ' (${w.className})' : ''}',
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTablet ? 10 : 8,
                      vertical: isTablet ? 5 : 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFE0E7FF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.person_outline_rounded,
                          size: 13.5,
                          color: Color(0xFF4F46E5),
                        ),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: isTablet ? 160 : (width < 390 ? 78 : 104),
                          ),
                          child: Text(
                            activeWard.fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: isTablet ? 12 : 11,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF4F46E5),
                            ),
                          ),
                        ),
                        if (wards.length > 1)
                          const Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 16,
                            color: Color(0xFF4F46E5),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (activeCtx?.onRefresh != null)
              isTablet && width >= 760
                  ? TextButton.icon(
                      onPressed: activeCtx!.isRefreshing ? null : activeCtx.onRefresh,
                      icon: activeCtx.isRefreshing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF4F46E5),
                              ),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Refresh', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF475569),
                        visualDensity: VisualDensity.compact,
                      ),
                    )
                  : IconButton(
                      tooltip: 'Refresh',
                      onPressed: activeCtx!.isRefreshing ? null : activeCtx.onRefresh,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(6),
                      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      icon: activeCtx.isRefreshing
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF4F46E5),
                              ),
                            )
                          : const Icon(
                              Icons.refresh_rounded,
                              color: Color(0xFF64748B),
                              size: 19,
                            ),
                    ),
            if (activeCtx == null && !(showPinSidebarButton && onPinSidebar != null))
              const Spacer(),
            if (onSearchTap != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TopHeaderGlobalSearchTrigger(
                  compact: true,
                  onTap: onSearchTap!,
                ),
              ),
            if (onSaveDisplayPreferences != null && width >= 430) ...[
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: IconButton(
                  tooltip: 'Keyboard Shortcuts (?)',
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const TopBarShortcutsDialog(),
                  ),
                  icon: const Icon(Icons.keyboard_rounded, size: 18),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TopBarDisplayMenuButton(
                  compact: true,
                  onSavePreferences: onSaveDisplayPreferences!,
                  onOpenProfilePreferences: () => context.go('/student/profile'),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: TopBarNotificationPopoverButton(
                compact: true,
                portalPrefix: '/student',
                unreadCount: ref.watch(notificationsProvider).unreadCount,
                alerts: [
                  for (final n in ref.watch(notificationsProvider).notifications.take(12))
                    TopBarAlertItem(
                      id: n.id,
                      title: n.title,
                      subtitle: n.message,
                      severity: n.type,
                      timeLabel: DateFormatter.formatDateTime(n.createdAt.toIso8601String(), fallback: ''),
                      isRead: n.isRead,
                      actionUrl: n.actionUrl,
                      referenceType: n.referenceType,
                      referenceId: n.referenceId,
                      category: n.category,
                      metadata: n.metadata,
                      route: n.actionUrl ?? '/student/alerts-notifications',
                    ),
                ],
                onRefresh: () => ref.read(notificationsProvider.notifier).fetchNotifications(),
                onMarkAllRead: () => ref.read(notificationsProvider.notifier).markAllAsRead(),
                onAlertTap: (alert) {
                  if (alert.id.isNotEmpty && !alert.isRead) {
                    ref.read(notificationsProvider.notifier).markAsRead(alert.id);
                  }
                  shamiitSmartNavigate(context, alert.resolvedRoute('/student'));
                },
                onOpenAll: (route) => shamiitSmartNavigate(
                  context,
                  route ?? '/student/alerts-notifications',
                ),
              ),
            ),
            if (isTablet && activeCtx?.onBellTap != null)
              IconButton(
                tooltip: 'Transport Alerts',
                onPressed: activeCtx!.onBellTap,
                visualDensity: VisualDensity.compact,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(
                      Icons.notifications_none_rounded,
                      color: Color(0xFF0F172A),
                      size: 21,
                    ),
                    if (activeCtx.unreadAlertsCount > 0)
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (showPinSidebarButton && onPinSidebar != null)
              TextButton.icon(
                onPressed: onPinSidebar,
                icon: const Icon(Icons.view_sidebar_rounded, size: 16),
                label: const Text('Pin Sidebar', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF4F46E5),
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A flexible customizable sidebar widget supporting expanded desktop, compact icon rail,
/// instant search filtering, pinned shortcuts, and foldable sections.
class _DesktopSidebar extends StatefulWidget {
  final List<_NavItem> items;
  final int selectedIndex;
  final bool isExtended;
  final bool isDrawer;
  final VoidCallback? onToggle;
  final VoidCallback? onOpenGlobalSearch;
  final void Function(_NavItem) onItemTap;

  const _DesktopSidebar({
    required this.items,
    required this.selectedIndex,
    required this.isExtended,
    this.isDrawer = false,
    this.onToggle,
    this.onOpenGlobalSearch,
    required this.onItemTap,
  });

  @override
  State<_DesktopSidebar> createState() => _DesktopSidebarState();
}

class _DesktopSidebarState extends State<_DesktopSidebar> {
  static const String _pinnedPrefsKey = 'edu_student_sidebar_pinned_routes_v1';
  static const String _collapsedSecPrefsKey =
      'edu_student_sidebar_collapsed_sections_v1';

  final TextEditingController _searchCtrl = TextEditingController();
  final List<String> _pinnedRoutes = [];
  final Set<String> _collapsedSections = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadSidebarPrefs();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSidebarPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pinned = prefs.getStringList(_pinnedPrefsKey);
      final collapsed = prefs.getStringList(_collapsedSecPrefsKey);
      if (!mounted) return;
      setState(() {
        if (pinned != null) {
          _pinnedRoutes
            ..clear()
            ..addAll(pinned);
        }
        if (collapsed != null) {
          _collapsedSections
            ..clear()
            ..addAll(collapsed);
        }
      });
    } catch (_) {}
  }

  Future<void> _togglePinnedRoute(String route) async {
    setState(() {
      if (_pinnedRoutes.contains(route)) {
        _pinnedRoutes.remove(route);
      } else {
        _pinnedRoutes.add(route);
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinnedPrefsKey, _pinnedRoutes);
    } catch (_) {}
  }

  Future<void> _saveCollapsedSections() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_collapsedSecPrefsKey, _collapsedSections.toList());
    } catch (_) {}
  }

  static String _sectionLabel(_StudentNavSection section) {
    switch (section) {
      case _StudentNavSection.workspaceLearning:
        return 'WORKSPACE & LEARNING';
      case _StudentNavSection.examsProgress:
        return 'EXAMS & PROGRESS';
      case _StudentNavSection.feesCampus:
        return 'FEES & CAMPUS LIFE';
      case _StudentNavSection.communication:
        return 'COMMUNICATION';
      case _StudentNavSection.documentsAccount:
        return 'DOCUMENTS & ACCOUNT';
    }
  }

  static IconData _sectionIcon(_StudentNavSection section) {
    switch (section) {
      case _StudentNavSection.workspaceLearning:
        return Icons.auto_stories_rounded;
      case _StudentNavSection.examsProgress:
        return Icons.school_rounded;
      case _StudentNavSection.feesCampus:
        return Icons.account_balance_wallet_rounded;
      case _StudentNavSection.communication:
        return Icons.campaign_rounded;
      case _StudentNavSection.documentsAccount:
        return Icons.manage_accounts_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final showExpanded = widget.isExtended || widget.isDrawer;
    final q = _query.trim().toLowerCase();

    final selectedItem = (widget.selectedIndex >= 0 &&
            widget.selectedIndex < widget.items.length)
        ? widget.items[widget.selectedIndex]
        : null;
    final activeRoute = selectedItem?.route;
    final activeSection = selectedItem?.section;

    final filteredItems = widget.items.where((it) {
      if (q.isEmpty) return true;
      return it.label.toLowerCase().contains(q) ||
          it.keywords.toLowerCase().contains(q) ||
          _sectionLabel(it.section).toLowerCase().contains(q);
    }).toList();

    final byRoute = <String, _NavItem>{
      for (final it in filteredItems) it.route: it,
    };
    final pinnedItems = <_NavItem>[];
    if (q.isEmpty && _pinnedRoutes.isNotEmpty) {
      for (final pr in _pinnedRoutes) {
        final match = byRoute[pr];
        if (match != null) pinnedItems.add(match);
      }
    }

    final grouped = <_StudentNavSection, List<_NavItem>>{};
    for (final it in filteredItems) {
      grouped.putIfAbsent(it.section, () => []).add(it);
    }
    final collapsibleKeys = grouped.keys.map((s) => s.name).toList(growable: false);
    final allSectionsFolded = collapsibleKeys.isNotEmpty &&
        collapsibleKeys.every((k) => _collapsedSections.contains(k));

    Widget buildSectionHeader({
      required String title,
      required IconData icon,
      required int count,
      required bool isPinnedSec,
      required bool isSectionActive,
      required bool sectionCollapsed,
      VoidCallback? onTap,
    }) {
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(top: 10, bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
          decoration: BoxDecoration(
            color: isPinnedSec
                ? const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.1)
                : isSectionActive
                    ? primary.withValues(alpha: isDark ? 0.12 : 0.07)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 13,
                color: isPinnedSec
                    ? const Color(0xFFF59E0B)
                    : isSectionActive
                        ? primary
                        : (isDark
                            ? const Color(0xFF64748B)
                            : const Color(0xFF94A3B8)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                    color: isPinnedSec
                        ? const Color(0xFFD97706)
                        : isSectionActive
                            ? primary
                            : (isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.dmSans(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                isPinnedSec
                    ? Icons.star_rounded
                    : (sectionCollapsed
                        ? Icons.keyboard_arrow_right_rounded
                        : Icons.keyboard_arrow_down_rounded),
                size: 14,
                color: isPinnedSec
                    ? const Color(0xFFF59E0B)
                    : (isDark
                        ? const Color(0xFF64748B)
                        : const Color(0xFF94A3B8)),
              ),
            ],
          ),
        ),
      );
    }

    final navWidgets = <Widget>[];
    if (filteredItems.isEmpty && showExpanded) {
      navWidgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
          child: Column(
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 28,
                color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
              ),
              const SizedBox(height: 8),
              Text(
                'No modules match "$_query"',
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (pinnedItems.isNotEmpty) {
      if (showExpanded) {
        navWidgets.add(
          buildSectionHeader(
            title: 'PINNED',
            icon: Icons.push_pin_rounded,
            count: pinnedItems.length,
            isPinnedSec: true,
            isSectionActive: false,
            sectionCollapsed: false,
          ),
        );
      }
      for (final item in pinnedItems) {
        navWidgets.add(
          _SidebarItem(
            item: item,
            sectionTitle: _sectionLabel(item.section),
            isSelected: item.route == activeRoute,
            isExtended: showExpanded,
            isPinned: true,
            onTogglePin: () => _togglePinnedRoute(item.route),
            onTap: () => widget.onItemTap(item),
          ),
        );
      }
    }
    for (final entry in grouped.entries) {
      final isSectionActive = entry.key == activeSection;
      final sectionCollapsed = q.isEmpty &&
          !isSectionActive &&
          _collapsedSections.contains(entry.key.name);
      if (showExpanded) {
        navWidgets.add(
          buildSectionHeader(
            title: _sectionLabel(entry.key),
            icon: _sectionIcon(entry.key),
            count: entry.value.length,
            isPinnedSec: false,
            isSectionActive: isSectionActive,
            sectionCollapsed: sectionCollapsed,
            onTap: () {
              setState(() {
                if (_collapsedSections.contains(entry.key.name)) {
                  _collapsedSections.remove(entry.key.name);
                } else {
                  _collapsedSections.add(entry.key.name);
                }
              });
              _saveCollapsedSections();
            },
          ),
        );
      } else {
        navWidgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
            child: Divider(
              height: 1,
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
            ),
          ),
        );
      }
      if (!showExpanded || !sectionCollapsed) {
        for (final item in entry.value) {
          navWidgets.add(
            _SidebarItem(
              item: item,
              sectionTitle: _sectionLabel(item.section),
              isSelected: item.route == activeRoute,
              isExtended: showExpanded,
              isPinned: _pinnedRoutes.contains(item.route),
              onTogglePin: () => _togglePinnedRoute(item.route),
              onTap: () => widget.onItemTap(item),
            ),
          );
        }
      }
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: widget.isDrawer ? double.infinity : (widget.isExtended ? 258 : 74),
      decoration: BoxDecoration(
        color: theme.cardColor,
        boxShadow: widget.isDrawer
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.06),
                  blurRadius: 12,
                  offset: const Offset(2, 0),
                ),
              ],
      ),
      child: Column(
        children: [
          // App logo / brand + top-left corner flexible sidebar toggle
          LayoutBuilder(
            builder: (context, constraints) {
              final canShowLabel = showExpanded && constraints.maxWidth > 160;
              return Padding(
                padding: EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: canShowLabel ? 12 : 8,
                ),
                child: Row(
                  mainAxisAlignment: canShowLabel
                      ? MainAxisAlignment.spaceBetween
                      : MainAxisAlignment.center,
                  children: [
                    if (canShowLabel)
                      Expanded(
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF4F46E5), Color(0xFF6366F1)],
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Center(
                                child: Text('📖', style: TextStyle(fontSize: 17)),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                'EduSHAMIIT',
                                style: TextStyle(
                                  fontFamily: AppFonts.heading,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (widget.onToggle != null)
                      IconButton(
                        onPressed: widget.onToggle,
                        visualDensity: VisualDensity.compact,
                        tooltip: widget.isDrawer
                            ? 'Close Menu'
                            : (widget.isExtended ? 'Collapse to Icon Rail' : 'Expand Sidebar'),
                        icon: Icon(
                          widget.isDrawer
                              ? Icons.close_rounded
                              : (widget.isExtended
                                  ? Icons.menu_open_rounded
                                  : Icons.menu_rounded),
                          size: 20,
                          color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          Divider(height: 1, color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
          if (showExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Column(
                children: [
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    style: GoogleFonts.dmSans(fontSize: 12.5),
                    decoration: InputDecoration(
                      hintText: 'Search modules...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 16),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_query.isNotEmpty)
                            IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close_rounded, size: 14),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                          if (widget.onOpenGlobalSearch != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: widget.onOpenGlobalSearch,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1E293B)
                                        : const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Ctrl+K',
                                    style: GoogleFonts.jetBrainsMono(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 9),
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF111827)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isDark
                                    ? const Color(0xFF1E293B)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(
                              '${filteredItems.length} modules',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                          if (collapsibleKeys.isNotEmpty)
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                setState(() {
                                  if (allSectionsFolded) {
                                    _collapsedSections.clear();
                                  } else {
                                    _collapsedSections
                                      ..clear()
                                      ..addAll(collapsibleKeys);
                                  }
                                });
                                _saveCollapsedSections();
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 3),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      allSectionsFolded
                                          ? Icons
                                              .keyboard_double_arrow_down_rounded
                                          : Icons
                                              .keyboard_double_arrow_up_rounded,
                                      size: 13,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B),
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      allSectionsFolded
                                          ? 'Open Sections'
                                          : 'Fold Sections',
                                      style: GoogleFonts.dmSans(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? const Color(0xFF94A3B8)
                                            : const Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          // Nav items (scrollable)
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              children: navWidgets,
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatefulWidget {
  final _NavItem item;
  final String sectionTitle;
  final bool isSelected;
  final bool isExtended;
  final bool isPinned;
  final VoidCallback onTogglePin;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.item,
    required this.sectionTitle,
    required this.isSelected,
    required this.isExtended,
    required this.isPinned,
    required this.onTogglePin,
    required this.onTap,
  });

  @override
  State<_SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<_SidebarItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final isSelected = widget.isSelected;
    final isExtended = widget.isExtended;
    final showPin = isExtended;

    return Tooltip(
      message: isExtended ? '' : '${widget.sectionTitle} → ${widget.item.label}',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Material(
            type: MaterialType.transparency,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              decoration: BoxDecoration(
                gradient: isSelected
                    ? LinearGradient(
                        colors: [
                          primary.withValues(alpha: isDark ? 0.25 : 0.13),
                          primary.withValues(alpha: isDark ? 0.12 : 0.05),
                        ],
                      )
                    : null,
                color: !isSelected && _hovered
                    ? (isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : const Color(0xFFF8FAFC))
                    : null,
                borderRadius: BorderRadius.circular(10),
                border: isSelected
                    ? Border.all(color: primary.withValues(alpha: 0.4))
                    : (_hovered
                        ? Border.all(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFE2E8F0),
                          )
                        : null),
              ),
              child: Row(
                mainAxisAlignment: isExtended
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: ShamiitRouteLink(
                      route: widget.item.route,
                      onTapOverride: widget.onTap,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isExtended ? 10 : 0,
                          vertical: isExtended ? 8 : 10,
                        ),
                        child: Row(
                          mainAxisAlignment: isExtended
                              ? MainAxisAlignment.start
                              : MainAxisAlignment.center,
                          children: [
                            if (isExtended && isSelected)
                              Container(
                                width: 3,
                                height: 16,
                                margin: const EdgeInsets.only(right: 8),
                                decoration: BoxDecoration(
                                  color: primary,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            Icon(
                              widget.item.icon,
                              size: 19,
                              color: isSelected
                                  ? primary
                                  : (_hovered
                                      ? (isDark
                                          ? Colors.white
                                          : const Color(0xFF1E293B))
                                      : (isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B))),
                            ),
                            if (isExtended) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  widget.item.label,
                                  style: GoogleFonts.dmSans(
                                    fontSize: 12.8,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? (isDark
                                            ? Colors.white
                                            : Color.lerp(
                                                primary, Colors.black, 0.35))
                                        : (isDark
                                            ? const Color(0xFFCBD5E1)
                                            : const Color(0xFF334155)),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (showPin)
                    Tooltip(
                      message: widget.isPinned
                          ? 'Remove from top favorites'
                          : 'Favorite / pin to top',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: widget.onTogglePin,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 5),
                          child: Icon(
                            widget.isPinned
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            size: 15,
                            color: widget.isPinned
                                ? const Color(0xFFF59E0B)
                                : (isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B))
                                    .withValues(alpha: _hovered ? 0.92 : 0.45),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _StudentNavSection {
  workspaceLearning,
  examsProgress,
  feesCampus,
  communication,
  documentsAccount,
}

class _NavItem {
  final IconData icon;
  final String emoji;
  final String label;
  final String route;
  final _StudentNavSection section;
  final String keywords;
  const _NavItem({
    required this.icon,
    required this.emoji,
    required this.label,
    required this.route,
    required this.section,
    this.keywords = '',
  });
}
