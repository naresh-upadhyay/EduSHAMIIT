import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_academic/app_router.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:edu_shamiit_core/constants/app_fonts.dart';
import 'package:edu_shamiit_core/constants/app_gradients.dart';
import 'package:edu_shamiit_academic/shared/widgets/student_bottom_nav.dart';
import 'package:edu_shamiit_core/widgets/ai_fab.dart';
import 'package:edu_shamiit_core/widgets/in_app_notification_overlay.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';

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

  // Full sidebar items (all devices) — all routes with proper icons
  static const _sidebarItems = [
    _NavItem(
        icon: Icons.dashboard_rounded,
        emoji: '🏠',
        label: 'Dashboard',
        route: '/student/dashboard'),
    _NavItem(
        icon: Icons.auto_stories_rounded,
        emoji: '🎓',
        label: 'LMS (Learning)',
        route: '/student/lms'),
    _NavItem(
        icon: Icons.calendar_month_rounded,
        emoji: '📅',
        label: 'Calendar',
        route: '/student/calendar'),
    _NavItem(
        icon: Icons.bar_chart_rounded,
        emoji: '📊',
        label: 'Results',
        route: '/student/results'),
    _NavItem(
        icon: Icons.assignment_rounded,
        emoji: '📝',
        label: 'Work Assignments',
        route: '/student/homework'),
    _NavItem(
        icon: Icons.fact_check_rounded,
        emoji: '📋',
        label: 'Attendance',
        route: '/student/attendance'),
    _NavItem(
        icon: Icons.quiz_rounded,
        emoji: '✍️',
        label: 'Exams',
        route: '/student/exams'),
    _NavItem(
        icon: Icons.payment_rounded,
        emoji: '💳',
        label: 'Fees',
        route: '/student/fees'),
    _NavItem(
        icon: Icons.campaign_rounded,
        emoji: '📢',
        label: 'Notices',
        route: '/student/notices'),
    _NavItem(
        icon: Icons.notifications_active_rounded,
        emoji: '🔔',
        label: 'Alerts & Notifications',
        route: '/student/alerts-notifications'),
    _NavItem(
        icon: Icons.local_library_rounded,
        emoji: '📖',
        label: 'Library',
        route: '/student/library'),
    _NavItem(
        icon: Icons.directions_bus_rounded,
        emoji: '🚌',
        label: 'Transport',
        route: '/student/transport'),

    _NavItem(
        icon: Icons.emoji_events_rounded,
        emoji: '🏆',
        label: 'Leaderboard & XP',
        route: '/student/achievements'),
    _NavItem(
        icon: Icons.videocam_rounded,
        emoji: '🔴',
        label: 'Live Classes',
        route: '/student/live-classes'),
    _NavItem(
        icon: Icons.mail_rounded,
        emoji: '✉️',
        label: 'Leave',
        route: '/student/leave-application'),
    _NavItem(
        icon: Icons.chat_rounded,
        emoji: '💬',
        label: 'Messages',
        route: '/student/messaging'),
    _NavItem(
        icon: Icons.smart_toy_rounded,
        emoji: '🤖',
        label: 'AI Chat',
        route: '/student/ai-chat'),
    _NavItem(
        icon: Icons.folder_special_rounded,
        emoji: '📁',
        label: 'Documents',
        route: '/student/documents'),
    _NavItem(
        icon: Icons.person_rounded,
        emoji: '👤',
        label: 'Profile',
        route: '/student/profile'),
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
    final bool isTopLevelDrawerRoute = !hasFromOverlayParam &&
        (StudentShellScaffold._sidebarItems.any((i) => i.route == currentPath) ||
            topLevelAliases.contains(currentPath));

    final isAiChat = currentLoc.contains('/ai-chat');
    final isMessaging = currentLoc.contains('/messaging');
    final isExam = currentLoc.contains('/student/exams');
    final isDesktop = Responsive.isDesktop(context);
    final showDockedSidebar = isDesktop;
    final isSidebarExtended = _desktopMode == _SidebarMode.expanded;

    final drawerWidget = Drawer(
      width: 268,
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      child: SafeArea(
        child: _DesktopSidebar(
          items: visibleItems,
          selectedIndex: selected,
          isExtended: true,
          isDrawer: true,
          onToggle: () => _scaffoldKey.currentState?.closeDrawer(),
          onItemTap: _navigateTo,
        ),
      ),
    );

    final scopedChild = AppShellNavigationScope(
      hasLeftDrawer: true,
      isTopLevelDrawerRoute: isTopLevelDrawerRoute,
      showShellTopBar: !showDockedSidebar,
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
                  onItemTap: _navigateTo,
                ),
              ),
              const VerticalDivider(
                thickness: 1,
                width: 1,
                color: Color(0xFFE2E8F0),
              ),
              Expanded(child: scopedChild),
            ],
          )
        : Column(
            children: [
              _TopCornerNavBar(
                currentLabel: currentLabel,
                showPinSidebarButton: false,
                onMenuTap: () => _scaffoldKey.currentState?.openDrawer(),
                onPinSidebar: null,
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

    final Widget shell = Scaffold(
      key: _scaffoldKey,
      drawer: drawerWidget,
      drawerEdgeDragWidth: 52,
      drawerEnableOpenDragGesture: true,
      body: bodyContent,
      bottomNavigationBar: isDesktop ? null : StudentBottomNav(currentLocation: currentLoc),
      floatingActionButton: (isAiChat || isMessaging || isExam)
          ? null
          : AiFab(
              gradient: AppGradients.studentPrimary,
              onPressed: () =>
                  context.push('/student/ai-chat?from=${Uri.encodeComponent(currentLoc)}'),
            ),
    );

    if (userId.isEmpty) return shell;
    return InAppNotificationOverlay(
      userId: userId,
      userRole: 'student',
      child: shell,
    );
  }
}

class _TopCornerNavBar extends StatelessWidget {
  final String currentLabel;
  final bool showPinSidebarButton;
  final VoidCallback onMenuTap;
  final VoidCallback? onPinSidebar;

  const _TopCornerNavBar({
    required this.currentLabel,
    required this.showPinSidebarButton,
    required this.onMenuTap,
    this.onPinSidebar,
  });

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    return Container(
      padding: EdgeInsets.fromLTRB(8, topPad + 4, 12, 4),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.menu_rounded, color: Color(0xFF0F172A), size: 22),
              tooltip: 'Open Navigation Sidebar',
              onPressed: onMenuTap,
              visualDensity: VisualDensity.compact,
            ),
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF4F46E5), Color(0xFF6366F1)],
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Center(
                child: Text('📖', style: TextStyle(fontSize: 14)),
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'EduSHAMIIT',
              style: TextStyle(
                fontFamily: AppFonts.heading,
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  currentLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4F46E5),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (showPinSidebarButton && onPinSidebar != null) ...[
              const Spacer(),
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
          ],
        ),
      ),
    );
  }
}

/// A flexible sidebar widget supporting expanded desktop, compact icon rail, and slide drawer.
class _DesktopSidebar extends StatelessWidget {
  final List<_NavItem> items;
  final int selectedIndex;
  final bool isExtended;
  final bool isDrawer;
  final VoidCallback? onToggle;
  final void Function(_NavItem) onItemTap;

  const _DesktopSidebar({
    required this.items,
    required this.selectedIndex,
    required this.isExtended,
    this.isDrawer = false,
    this.onToggle,
    required this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: isDrawer ? double.infinity : (isExtended ? 236 : 72),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        boxShadow: isDrawer
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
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
              final canShowLabel = (isExtended || isDrawer) && constraints.maxWidth > 160;
              return Padding(
                padding: EdgeInsets.symmetric(
                  vertical: 14,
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
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF4F46E5), Color(0xFF6366F1)],
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Center(
                                child: Text('📖', style: TextStyle(fontSize: 18)),
                              ),
                            ),
                            const SizedBox(width: 10),
                            const Flexible(
                              child: Text(
                                'EduSHAMIIT',
                                style: TextStyle(
                                  fontFamily: AppFonts.heading,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (onToggle != null)
                          IconButton(
                            onPressed: onToggle,
                            visualDensity: VisualDensity.compact,
                            tooltip: isDrawer
                                ? 'Close Menu'
                                : (isExtended ? 'Collapse to Icon Rail' : 'Expand Sidebar'),
                            icon: Icon(
                              isDrawer
                                  ? Icons.close_rounded
                                  : (isExtended
                                      ? Icons.menu_open_rounded
                                      : Icons.menu_rounded),
                              size: 20,
                              color: const Color(0xFF475569),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 6),
          // Nav items (scrollable)
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final isSelected = index == selectedIndex;
                return _SidebarItem(
                  item: item,
                  isSelected: isSelected,
                  isExtended: isExtended || isDrawer,
                  onTap: () => onItemTap(item),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final _NavItem item;
  final bool isSelected;
  final bool isExtended;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.item,
    required this.isSelected,
    required this.isExtended,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: EdgeInsets.symmetric(
              horizontal: isExtended ? 14 : 0,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFFEEF2FF) : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: isExtended
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Icon(
                  item.icon,
                  size: 20,
                  color: isSelected
                      ? const Color(0xFF4F46E5)
                      : const Color(0xFF94A3B8),
                ),
                if (isExtended) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      item.label,
                      style: TextStyle(
                        fontFamily: AppFonts.body,
                        fontSize: 13,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected
                            ? const Color(0xFF4F46E5)
                            : const Color(0xFF64748B),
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
    );
  }
}

class _NavItem {
  final IconData icon;
  final String emoji;
  final String label;
  final String route;
  const _NavItem(
      {required this.icon,
      required this.emoji,
      required this.label,
      required this.route});
}
