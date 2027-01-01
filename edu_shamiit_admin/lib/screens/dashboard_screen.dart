import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:edu_shamiit_admin/screens/admin_search_catalog.dart';
import 'dart:async';

class AdminDashboardScreen extends ConsumerStatefulWidget {
  final Widget child;
  const AdminDashboardScreen({super.key, required this.child});

  @override
  ConsumerState<AdminDashboardScreen> createState() =>
      _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends ConsumerState<AdminDashboardScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  StreamSubscription? _tabChangeSubscription;
  StreamSubscription? _ctrlKSubscription;
  StreamSubscription<TabSyncEvent>? _tabSyncSubscription;
  StreamSubscription<Map<String, dynamic>>? _realtimeNotifSub;
  StreamSubscription<bool>? _visibilitySub;
  DateTime _lastAlertsFetchAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _alertsTimer;
  final TextEditingController _searchController = TextEditingController();
  String _navSearchQuery = "";
  bool _globalSearchOpen = false;
  int _unreadAlertsCount = 0;
  List<TopBarAlertItem> _recentAlerts = const [];

  // By default, nested navigation options are NOT expanded
  bool _isWorkExpanded = false;
  bool _isFleetExpanded = false;
  bool _isDriverExpanded = false;
  bool _isRouteExpanded = false;
  bool _isHrExpanded = false;
  bool _isClassesExpanded = false;
  bool _isLibraryExpanded = false;
  bool _isHostelExpanded = false;
  bool _isRolesExpanded = false;
  bool _isAttendanceExpanded = false;
  bool _isLiveClassExpanded = false;
  bool _isLmsExpanded = false;
  bool _isVisitorsExpanded = false;
  bool _isInventoryExpanded = false;
  bool _isCampusExpanded = false;
  bool _isExamsExpanded = false;
  bool _isResultsAssessmentExpanded = false;
  bool _isLeaderboardXpExpanded = false;
  bool _isAnnouncementsExpanded = false;
  bool _isLiveChatExpanded = false;
  bool _isContactManagementExpanded = false;
  bool _isSystemConfigExpanded = false;
  bool _isWebsiteCmsExpanded = false;
  bool _isFinanceExpanded = false;
  bool _isSidebarCollapsed = false;
  final Set<String> _collapsedSections = {};
  final List<String> _pinnedRoutes = [];
  String? _lastNavPath;
  String? _lastFullUri;

  static const String _pinnedPrefsKey = 'edu_admin_sidebar_pinned_routes_v1';
  static const String _collapsedSecPrefsKey = 'edu_admin_sidebar_collapsed_sections_v1';

  List<dynamic> _modules = [];
  Map<String, dynamic> _instituteToggles = {};
  bool _isLoadingModules = true;

  @override
  void initState() {
    super.initState();
    _fetchModules();
    _fetchAdminAlerts();
    unawaited(RealtimeEventService.instance.ensureConnected());
    _realtimeNotifSub =
        RealtimeEventService.instance.onPrefix('notification.').listen((ev) {
      if (mounted) _handleAdminRealtimeNotification(ev);
    });
    _visibilitySub =
        PageVisibilityService.instance.onVisibilityChanged.listen((visible) {
      if (mounted &&
          visible &&
          !RealtimeEventService.instance.isConnected &&
          DateTime.now().difference(_lastAlertsFetchAt).inSeconds >= 300) {
        _fetchAdminAlerts();
      }
    });
    _alertsTimer = Timer.periodic(const Duration(seconds: 600), (_) {
      if (!mounted ||
          RealtimeEventService.instance.isConnected ||
          !PageVisibilityService.instance.isVisible) {
        return;
      }
      _fetchAdminAlerts();
    });
    if (kIsWeb) {
      _ctrlKSubscription = interceptAdminCtrlK();
      _tabChangeSubscription = listenAdminTabChanged(() {
        if (mounted) setState(() {});
      });
    }
    _tabSyncSubscription = tabSyncStream.listen((_) {
      if (mounted) setState(() {});
    });
    _loadSidebarPreferences();
  }

  void _handleAdminRealtimeNotification(Map<String, dynamic> event) {
    final evType = (event['type'] ?? '').toString().toLowerCase();
    final rawPayload = event['payload'];
    final data = rawPayload is Map
        ? Map<String, dynamic>.from(rawPayload)
        : Map<String, dynamic>.from(event);

    if (evType == 'notification.updated') {
      final nid = (data['id'] ?? '').toString();
      if (nid.isEmpty) return;
      final markRead = data['is_read'] == true;
      setState(() {
        bool decremented = false;
        _recentAlerts = [
          for (final a in _recentAlerts)
            if (a.id == nid)
              () {
                if (markRead && !a.isRead) decremented = true;
                return TopBarAlertItem(
                  id: a.id,
                  title: a.title,
                  subtitle: a.subtitle,
                  severity: a.severity,
                  timeLabel: a.timeLabel,
                  isRead: markRead ? true : a.isRead,
                  route: a.route,
                  actionUrl: a.actionUrl,
                  referenceType: a.referenceType,
                  referenceId: a.referenceId,
                  category: a.category,
                  metadata: a.metadata,
                );
              }()
            else
              a,
        ];
        if (decremented) {
          _unreadAlertsCount = (_unreadAlertsCount - 1).clamp(0, 999999);
        }
      });
      return;
    }

    final title = (data['title'] ?? '').toString().trim();
    if (title.isEmpty) {
      if (DateTime.now().difference(_lastAlertsFetchAt).inSeconds >= 30) {
        _fetchAdminAlerts();
      }
      return;
    }

    final nid = (data['id'] ?? '').toString().trim();
    if (nid.isNotEmpty && _recentAlerts.any((a) => a.id == nid)) {
      return;
    }

    final metaRaw = data['metadata'];
    final pushed = TopBarAlertItem(
      id: nid,
      title: title,
      subtitle: (data['message'] ?? data['body'] ?? '').toString(),
      severity: (data['priority'] ?? data['severity'] ?? 'info').toString(),
      timeLabel: data['created_at'] != null
          ? DateFormatter.formatDateTime(data['created_at'], fallback: 'Just now')
          : 'Just now',
      isRead: data['is_read'] == true,
      route: '/admin/alerts-notifications',
      actionUrl: data['action_url']?.toString(),
      referenceType: data['reference_type']?.toString(),
      referenceId: data['reference_id']?.toString(),
      category: data['category']?.toString(),
      metadata: metaRaw is Map ? Map<String, dynamic>.from(metaRaw) : null,
    );

    setState(() {
      _recentAlerts = [pushed, ..._recentAlerts].take(8).toList();
      if (!pushed.isRead) {
        _unreadAlertsCount = _unreadAlertsCount + 1;
      }
    });
  }

  Future<void> _loadSidebarPreferences() async {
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

  Future<void> _fetchAdminAlerts() async {
    _lastAlertsFetchAt = DateTime.now();
    try {
      final res = await ApiService().get(
        '/admin/system-alerts',
        query: {'page': 1, 'page_size': 8},
        useCache: false,
      );
      if (!mounted) return;
      if (res['success'] == true && res['data'] is Map) {
        final data = res['data'] as Map<String, dynamic>;
        final stats = data['stats'] as Map<String, dynamic>? ?? {};
        final unread = (stats['unread_alerts'] as num?)?.toInt() ?? 0;
        final rawList = data['alerts'] as List<dynamic>? ?? const [];
        final parsed = <TopBarAlertItem>[];
        for (final raw in rawList.take(8)) {
          if (raw is! Map) continue;
          final metaRaw = raw['metadata'];
          parsed.add(
            TopBarAlertItem(
              id: (raw['id'] ?? '').toString(),
              title: (raw['title'] ?? raw['action'] ?? 'System Alert').toString(),
              subtitle: (raw['message'] ?? raw['description'] ?? '').toString(),
              severity: (raw['severity'] ?? raw['priority'] ?? 'info').toString(),
              timeLabel: raw['created_at'] != null
                  ? DateFormatter.formatDateTime(raw['created_at'], fallback: '')
                  : '',
              isRead: raw['is_read'] == true,
              route: '/admin/alerts-notifications',
              actionUrl: raw['action_url']?.toString(),
              referenceType: raw['reference_type']?.toString(),
              referenceId: raw['reference_id']?.toString(),
              category: raw['category']?.toString(),
              metadata: metaRaw is Map ? Map<String, dynamic>.from(metaRaw) : null,
            ),
          );
        }
        setState(() {
          _unreadAlertsCount = unread;
          _recentAlerts = parsed;
        });
      }
    } catch (_) {}
  }

  Future<void> _handleAdminAlertTap(TopBarAlertItem alert) async {
    final target = alert.resolvedRoute('/admin');
    if (alert.id.isNotEmpty && !alert.isRead) {
      if (mounted) {
        setState(() {
          _unreadAlertsCount = (_unreadAlertsCount - 1).clamp(0, 999999);
          _recentAlerts = [
            for (final a in _recentAlerts)
              a.id == alert.id
                  ? TopBarAlertItem(
                      id: a.id,
                      title: a.title,
                      subtitle: a.subtitle,
                      severity: a.severity,
                      timeLabel: a.timeLabel,
                      isRead: true,
                      route: a.route,
                      actionUrl: a.actionUrl,
                      referenceType: a.referenceType,
                      referenceId: a.referenceId,
                      category: a.category,
                      metadata: a.metadata,
                    )
                  : a,
          ];
        });
      }
      ApiService()
          .put('/admin/system-alerts/${alert.id}', {'is_read': true})
          .catchError((_) => <String, dynamic>{});
    }
    if (mounted) {
      shamiitSmartNavigate(context, target);
    }
  }

  Future<void> _saveAdminQuickDisplayPreferences({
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

  List<GlobalSearchEntry> _buildAdminQuickCommands() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appearance = ref.read(userAppearanceProvider);
    return [
      GlobalSearchEntry(
        id: 'adm_cmd_theme',
        title: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
        breadcrumb: 'Command • Toggle workspace theme immediately',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
        keywords: 'theme dark light appearance mode',
        onAction: () {
          final next = isDark ? 'Light' : 'Dark';
          ref.read(userAppearanceProvider.notifier).setThemeMode(next);
          _saveAdminQuickDisplayPreferences(themeMode: next);
        },
      ),
      GlobalSearchEntry(
        id: 'adm_cmd_zoom_75',
        title: 'Set Desktop Zoom to 75% (High Density)',
        breadcrumb: 'Command • Fit more grid columns on desktop screens',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.zoom_out_map_rounded,
        keywords: 'zoom 75% compact scale density',
        onAction: () {
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(0.75);
          _saveAdminQuickDisplayPreferences(zoomScale: 0.75);
        },
      ),
      GlobalSearchEntry(
        id: 'adm_cmd_zoom_100',
        title: 'Reset Desktop Zoom to 100% (Default)',
        breadcrumb: 'Command • Restore standard 100% viewport zoom',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.refresh_rounded,
        keywords: 'zoom reset 100% default',
        onAction: () {
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(1.0);
          _saveAdminQuickDisplayPreferences(zoomScale: 1.0);
        },
      ),
      GlobalSearchEntry(
        id: 'adm_cmd_hbar',
        title: appearance.hideHorizontalScrollbar
            ? 'Show Horizontal Scrollbars Globally'
            : 'Hide Horizontal Scrollbars Globally',
        breadcrumb: 'Command • Toggle horizontal scrollbar chrome across tables',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.swap_horiz_rounded,
        keywords: 'scrollbar hide show horizontal',
        onAction: () {
          final next = !ref.read(userAppearanceProvider).hideHorizontalScrollbar;
          ref.read(userAppearanceProvider.notifier).setHideHorizontalScrollbar(next);
          _saveAdminQuickDisplayPreferences(hideHorizontalScrollbar: next);
        },
      ),
      GlobalSearchEntry(
        id: 'adm_cmd_shortcuts',
        title: 'View Keyboard Shortcuts Reference',
        breadcrumb: 'Command • Show global shortcuts',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.keyboard_rounded,
        keywords: 'shortcuts keys hotkeys ?',
        onAction: () {
          showDialog(
            context: context,
            builder: (_) => const TopBarShortcutsDialog(),
          );
        },
      ),
    ];
  }

  Future<void> _openAdminGlobalSearch() async {
    if (_globalSearchOpen || !mounted) return;
    _globalSearchOpen = true;
    final perm = ref.read(permissionProvider);
    final canSearchLive = !perm.isLoaded || perm.canAccessRoute('/admin/users');
    try {
      await showDialog(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => GlobalSearchPaletteDialog(
          catalog: buildAdminSearchCatalog(),
          quickCommands: _buildAdminQuickCommands(),
          defaultPinnedIds: const [
            'adm_dashboard',
            'adm_users',
            'adm_fees',
            'adm_work_board',
            'adm_profile',
          ],
          historyPrefsKey: 'admin_global_search_recent_v1',
          pinnedPrefsKey: 'admin_global_search_pinned_v1',
          canAccessPermission: (routePerm) {
            if (routePerm == null || !perm.isLoaded || perm.isSystemRoot) {
              return true;
            }
            if (routePerm.startsWith('/')) {
              return perm.canAccessRoute(routePerm);
            }
            return perm.hasPermission(routePerm) ||
                perm.canViewTab(routePerm) ||
                perm.canViewScreen(routePerm);
          },
          liveSearch: canSearchLive ? queryAdminLiveSearch : null,
          searchHint:
              'Search modules, tabs, students, staff, tickets, or type > for commands...',
          onNavigate: (route) {
            if (!mounted) return;
            if (route.contains('?tab=')) {
              final u = Uri.parse(route);
              final tIdx = int.tryParse(u.queryParameters['tab'] ?? '0') ?? 0;
              syncAdminTabUrl(u.path, tIdx);
            }
            context.go(route);
          },
        ),
      );
    } finally {
      _globalSearchOpen = false;
    }
  }

  @override
  void dispose() {
    _alertsTimer?.cancel();
    _realtimeNotifSub?.cancel();
    _visibilitySub?.cancel();
    _ctrlKSubscription?.cancel();
    _tabChangeSubscription?.cancel();
    _tabSyncSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  static const Map<String, String> _roleLabels = {
    'super_admin': 'Super Admin',
    'admin': 'Institute Admin',
    'teacher': 'Teacher',
    'student': 'Student',
    'parent': 'Parent',
    'director': 'Director',
    'principal': 'Principal',
    'finance': 'Finance Staff',
    'hr': 'HR Manager',
    'transport': 'Transport Mgr',
    'library': 'Librarian',
    'security': 'Security Head',
    'sports': 'Sports Coach',
    'support': 'Support Staff',
    'driver': 'Bus Driver',
    'hostel': 'Hostel Warden',
    'exam_ctrl': 'Exam Controller',
  };

  // Enterprise ERP Navigation Architecture (Organized in 9 Logical Domains)
  static const _sidebarItems = [
    // 1. WORKSPACE & COMMAND
    _NavItem(
        icon: Icons.dashboard_rounded,
        label: 'Dashboard',
        route: '/admin/dashboard',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.approval_rounded,
        label: 'My Approvals',
        route: '/admin/approvals',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.smart_toy_outlined,
        label: 'AI Chat',
        route: '/admin/ai-chat',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.view_kanban_rounded,
        label: 'Work Management',
        route: '/admin/work',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.calendar_month_rounded,
        label: 'Calendar & Schedules',
        route: '/admin/calendar',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.chat_bubble_outline_rounded,
        label: 'Messages',
        route: '/admin/messaging',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.folder_shared_outlined,
        label: 'My Documents',
        route: '/admin/documents',
        section: NavSection.workspaceCommand),
    _NavItem(
        icon: Icons.shield_outlined,
        label: 'Emergency SOS Center',
        route: '/admin/emergency',
        section: NavSection.workspaceCommand),

    // 2. ACADEMICS & LEARNING
    _NavItem(
        icon: Icons.meeting_room_outlined,
        label: 'Classes & Facilities',
        route: '/admin/classes',
        section: NavSection.academicsLearning),
    _NavItem(
        icon: Icons.checklist_rounded,
        label: 'Attendance Hub',
        route: '/admin/attendance',
        section: NavSection.academicsLearning),
    _NavItem(
        icon: Icons.video_camera_front_rounded,
        label: 'Live Class Management',
        route: '/admin/live-classes',
        section: NavSection.academicsLearning),
    _NavItem(
        icon: Icons.auto_stories_rounded,
        label: 'LMS Management',
        route: '/admin/lms',
        section: NavSection.academicsLearning),
    _NavItem(
        icon: Icons.quiz_outlined,
        label: 'Exams Management',
        route: '/admin/exams',
        section: NavSection.academicsLearning),
    _NavItem(
        icon: Icons.fact_check_rounded,
        label: 'Results & Assessment',
        route: '/admin/results-assessment',
        section: NavSection.academicsLearning),
    _NavItem(
        icon: Icons.emoji_events_rounded,
        label: 'Leaderboard & XP',
        route: '/admin/leaderboard-xp',
        section: NavSection.academicsLearning),

    // 3. CAMPUS & FACILITIES
    _NavItem(
        icon: Icons.domain_rounded,
        label: 'Campus Management',
        route: '/admin/campus',
        section: NavSection.campusOperations),
    _NavItem(
        icon: Icons.local_library_outlined,
        label: 'Library Management',
        route: '/admin/library',
        section: NavSection.campusOperations),
    _NavItem(
        icon: Icons.apartment_rounded,
        label: 'Hostel Management',
        route: '/admin/hostel',
        section: NavSection.campusOperations),
    _NavItem(
        icon: Icons.inventory_2_rounded,
        label: 'Inventory Management',
        route: '/admin/inventory',
        section: NavSection.campusOperations),
    _NavItem(
        icon: Icons.person_pin_circle_outlined,
        label: 'Visitors Management',
        route: '/admin/visitors',
        section: NavSection.campusOperations),

    // 4. TRANSPORT & FLEET
    _NavItem(
        icon: Icons.insights_rounded,
        label: 'Live Tracking Dashboard',
        route: '/admin/vehicle-dashboard',
        section: NavSection.transportFleet),
    _NavItem(
        icon: Icons.directions_bus_rounded,
        label: 'Fleet Management',
        route: '/admin/fleet',
        section: NavSection.transportFleet),
    _NavItem(
        icon: Icons.airline_seat_recline_normal_rounded,
        label: 'Driver Management',
        route: '/admin/driver-management',
        section: NavSection.transportFleet),
    _NavItem(
        icon: Icons.map_outlined,
        label: 'Route Management',
        route: '/admin/route-management',
        section: NavSection.transportFleet),

    // 5. FINANCE & PAYROLL
    _NavItem(
        icon: Icons.account_balance_wallet_outlined,
        label: 'Financial Suite',
        route: '/admin/finance',
        section: NavSection.financePayroll),
    _NavItem(
        icon: Icons.receipt_long_rounded,
        label: 'Student Fee Management',
        route: '/admin/student-fees',
        section: NavSection.financePayroll),
    _NavItem(
        icon: Icons.payments_outlined,
        label: 'Staff Salary Management',
        route: '/admin/staff-salary',
        section: NavSection.financePayroll),

    // 6. PEOPLE & GOVERNANCE
    _NavItem(
        icon: Icons.manage_accounts_rounded,
        label: 'User Management',
        route: '/admin/users',
        section: NavSection.peopleAccess),
    _NavItem(
        icon: Icons.badge_outlined,
        label: 'HR Suite',
        route: '/admin/hr/overview',
        section: NavSection.peopleAccess),
    _NavItem(
        icon: Icons.admin_panel_settings_outlined,
        label: 'Roles & Permissions',
        route: '/admin/roles',
        section: NavSection.peopleAccess),
    _NavItem(
        icon: Icons.policy_outlined,
        label: 'Security Audit Logs',
        route: '/admin/audit-log',
        section: NavSection.peopleAccess),

    // 7. COMMUNICATION & WEBSITE
    _NavItem(
        icon: Icons.campaign_outlined,
        label: 'Announcements',
        route: '/admin/announcements',
        section: NavSection.commsWebsite),
    _NavItem(
        icon: Icons.forum_outlined,
        label: 'Live Chat & AI Support',
        route: '/admin/live-chat',
        section: NavSection.commsWebsite),
    _NavItem(
        icon: Icons.contact_mail_outlined,
        label: 'Contact Management',
        route: '/admin/contact-queries',
        section: NavSection.commsWebsite),
    _NavItem(
        icon: Icons.notifications_active_outlined,
        label: 'Alerts & Notifications',
        route: '/admin/alerts-notifications',
        section: NavSection.commsWebsite),
    _NavItem(
        icon: Icons.public_rounded,
        label: 'Website CMS',
        route: '/admin/website',
        section: NavSection.commsWebsite),

    // 8. SYSTEM & INTEGRATIONS
    _NavItem(
        icon: Icons.tune_rounded,
        label: 'Lookup Management',
        route: '/admin/lookups',
        section: NavSection.systemDeveloper),
    _NavItem(
        icon: Icons.settings_outlined,
        label: 'System Config',
        route: '/admin/config',
        section: NavSection.systemDeveloper),
    _NavItem(
        icon: Icons.lightbulb_outline,
        label: 'AI Smart Insights',
        route: '/admin/insights',
        section: NavSection.systemDeveloper),
    _NavItem(
        icon: Icons.vpn_key_outlined,
        label: 'Vault Secrets',
        route: '/admin/vault',
        section: NavSection.systemDeveloper),

    // 9. ACCOUNT
    _NavItem(
        icon: Icons.person_outline_rounded,
        label: 'My Profile',
        route: '/admin/my-profile',
        section: NavSection.account),
  ];

  Future<void> _fetchModules() async {
    try {
      final res =
          await ApiService().get('/admin/institutes/modules/all', useCache: false);
      if (res['success'] == true) {
        if (!mounted) return;
        setState(() {
          _modules = res['data'] as List<dynamic>? ?? [];
        });
      }

      final user = ref.read(authProvider).userData;
      final role = user?['role']?.toString().toLowerCase();
      final instituteId = user?['institute_id']?.toString();
      if (role != 'super_admin' &&
          role != 'superadmin' &&
          instituteId != null &&
          instituteId.isNotEmpty) {
        final instRes =
            await ApiService().get('/auth/my-institute', useCache: false);
        if (instRes['success'] == true && instRes['data'] is Map && mounted) {
          final currentInstitute = Map<String, dynamic>.from(instRes['data'] as Map);
          setState(() {
            _instituteToggles =
                currentInstitute['module_toggles'] as Map<String, dynamic>? ?? {};
          });
        }
      }

      if (mounted) {
        setState(() {
          _isLoadingModules = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingModules = false;
        });
      }
    }
  }

  int _selectedIndex(String location, List<_NavItem> items) {
    int bestMatchIndex = 0;
    int maxLen = 0;
    for (int i = 0; i < items.length; i++) {
      final route = items[i].route;
      if (location == route ||
          (location == '/driver/dashboard' && route == '/admin/dashboard') ||
          (location == '/driver/dashboard' && route == '/driver/dashboard') ||
          (location == '/driver/timetable' && route == '/admin/calendar')) {
        return i;
      }
      if ((location.startsWith('/admin/messaging') ||
              location.startsWith('/admin/messages')) &&
          route == '/admin/messaging') {
        return i;
      }
      if (location.startsWith('/admin/ai-chat') && route == '/admin/ai-chat') {
        return i;
      }
      if (location.startsWith('/admin/documents') &&
          route == '/admin/documents') {
        return i;
      }
      if (location.startsWith('/admin/hr') &&
          (route.startsWith('/admin/hr') || items[i].label == 'HR Suite')) {
        return i;
      }
      if ((location.startsWith('/admin/classes') ||
              location.startsWith('/classes')) &&
          (route.startsWith('/admin/classes') ||
              items[i].label == 'Classes & Facilities')) {
        return i;
      }
      if ((location.startsWith('/admin/library') ||
              location.startsWith('/library')) &&
          (route.startsWith('/admin/library') ||
              items[i].label == 'Library Management')) {
        return i;
      }
      if ((location.startsWith('/admin/hostel') ||
              location.startsWith('/hostel')) &&
          (route.startsWith('/admin/hostel') ||
              items[i].label == 'Hostel Management')) {
        return i;
      }
      if (location.startsWith('/admin/roles') &&
          (route.startsWith('/admin/roles') ||
              items[i].label == 'Roles & Permissions')) {
        return i;
      }
      if (location.startsWith('/admin/fleet') &&
          (route.startsWith('/admin/fleet') ||
              items[i].label == 'Fleet Management')) {
        return i;
      }
      if (location.startsWith('/admin/driver-management') &&
          (route.startsWith('/admin/driver-management') ||
              items[i].label == 'Driver Management')) {
        return i;
      }
      if (location.startsWith('/admin/route-management') &&
          (route.startsWith('/admin/route-management') ||
              items[i].label == 'Route Management')) {
        return i;
      }
      if ((location.startsWith('/admin/attendance') ||
              location.startsWith('/attendance')) &&
          (route.startsWith('/admin/attendance') ||
              items[i].label == 'Attendance Hub')) {
        return i;
      }
      if ((location.startsWith('/admin/live-classes') ||
              location.startsWith('/live-classes')) &&
          (route.startsWith('/admin/live-classes') ||
              items[i].label == 'Live Class Management')) {
        return i;
      }
      if ((location.startsWith('/admin/visitors') ||
              location.startsWith('/visitors')) &&
          (route.startsWith('/admin/visitors') ||
              items[i].label == 'Visitors Management')) {
        return i;
      }
      if ((location.startsWith('/admin/inventory') ||
              location.startsWith('/inventory')) &&
          (route.startsWith('/admin/inventory') ||
              items[i].label == 'Inventory Management')) {
        return i;
      }
      if ((location.startsWith('/admin/campus') ||
              location.startsWith('/campus')) &&
          (route.startsWith('/admin/campus') ||
              items[i].label == 'Campus Management')) {
        return i;
      }
      if ((location.startsWith('/admin/lms') ||
              location.startsWith('/lms')) &&
          (route.startsWith('/admin/lms') ||
              items[i].label == 'LMS Management')) {
        return i;
      }
      if ((location.startsWith('/admin/exams') ||
              location.startsWith('/exams')) &&
          (route.startsWith('/admin/exams') ||
              items[i].label == 'Exams Management')) {
        return i;
      }
      if ((location.startsWith('/admin/leaderboard-xp') ||
              location.startsWith('/leaderboard-xp')) &&
          (route.startsWith('/admin/leaderboard-xp') ||
              items[i].label == 'Leaderboard & XP')) {
        return i;
      }
      if ((location.startsWith('/admin/announcements') ||
              location.startsWith('/admin/notices') ||
              location.startsWith('/notices')) &&
          (route.startsWith('/admin/announcements') ||
              items[i].label == 'Announcements')) {
        return i;
      }
      if (location.startsWith('/admin/live-chat') &&
          (route.startsWith('/admin/live-chat') ||
              items[i].label == 'Live Chat & AI Support')) {
        return i;
      }
      if (location.startsWith('/admin/contact-queries') &&
          (route.startsWith('/admin/contact-queries') ||
              items[i].label == 'Contact Management')) {
        return i;
      }
      if ((location.startsWith('/admin/student-fees') ||
              location.startsWith('/student-fees')) &&
          (route.startsWith('/admin/student-fees') ||
              items[i].label == 'Student Fee Management')) {
        return i;
      }
      if ((location.startsWith('/admin/staff-salary') ||
              location.startsWith('/staff-salary')) &&
          (route.startsWith('/admin/staff-salary') ||
              items[i].label == 'Staff Salary Management')) {
        return i;
      }
      if (location.startsWith('/admin/finance') &&
          (route.startsWith('/admin/finance') ||
              items[i].label == 'Financial Suite')) {
        return i;
      }
      if (location.startsWith('/admin/config') &&
          (route.startsWith('/admin/config') ||
              items[i].label == 'System Config')) {
        return i;
      }
      if (location.startsWith(route) && route.length > maxLen) {
        maxLen = route.length;
        bestMatchIndex = i;
      }
    }
    return bestMatchIndex;
  }

  String _getSectionHeader(NavSection section) {
    switch (section) {
      case NavSection.workspaceCommand:
        return 'WORKSPACE & COMMAND';
      case NavSection.academicsLearning:
        return 'ACADEMICS & LEARNING';
      case NavSection.campusOperations:
        return 'CAMPUS & FACILITIES';
      case NavSection.transportFleet:
        return 'TRANSPORT & FLEET';
      case NavSection.financePayroll:
        return 'FINANCE & PAYROLL';
      case NavSection.peopleAccess:
        return 'PEOPLE & GOVERNANCE';
      case NavSection.commsWebsite:
        return 'COMMUNICATION & WEBSITE';
      case NavSection.systemDeveloper:
        return 'SYSTEM & INTEGRATIONS';
      case NavSection.account:
        return 'ACCOUNT';
    }
  }

  IconData _getSectionIcon(NavSection section) {
    switch (section) {
      case NavSection.workspaceCommand:
        return Icons.space_dashboard_rounded;
      case NavSection.academicsLearning:
        return Icons.school_rounded;
      case NavSection.campusOperations:
        return Icons.domain_rounded;
      case NavSection.transportFleet:
        return Icons.directions_bus_rounded;
      case NavSection.financePayroll:
        return Icons.account_balance_wallet_rounded;
      case NavSection.peopleAccess:
        return Icons.groups_rounded;
      case NavSection.commsWebsite:
        return Icons.campaign_rounded;
      case NavSection.systemDeveloper:
        return Icons.settings_suggest_rounded;
      case NavSection.account:
        return Icons.manage_accounts_rounded;
    }
  }

  static const Map<String, List<String>> _routeSubtopics = {
    '/admin/fleet': ['Overview', 'Vehicles', 'Vehicle Categories', 'Vehicle Documents'],
    '/admin/driver-management': ['Driver List', 'License & Documents', 'Performance', 'Training', 'Violations'],
    '/admin/route-management': ['Overview', 'Live Tracking', 'Routes', 'Stops', 'Passenger Assignment', 'Reports'],
    '/admin/hr/overview': ['Overview', 'Recruitment', 'Onboarding', 'Training & Learning', 'Policies & Documents'],
    '/admin/classes': ['Classes', 'Sections', 'Subjects'],
    '/admin/work': ['Board', 'List', 'Backlog', 'Sprints', 'Team'],
    '/admin/library': ['Books', 'Members', 'Issue / Return', 'Requests'],
    '/admin/hostel': ['Overview', 'Rooms & Allocation', 'Hostel Students', 'Staff Management', 'Fees & Billing', 'Leave & Outing', 'Complaints', 'Reports'],
    '/admin/roles': ['Roles', 'Role Hierarchy', 'Assign Permissions', 'Drafted Permissions', 'User Overrides'],
    '/admin/attendance': ['Daily Attendance', 'Staff Attendance', 'Leave & Permissions', 'Students Leave', 'Corrections', 'Bulk Operations', 'Attendance Insights', 'Settings'],
    '/admin/live-classes': ['Join & Conduct', 'Recordings', 'White Board'],
    '/admin/lms': ['Course Catalog', 'Content Studio'],
    '/admin/exams': ['Scheduled Exams', 'Question Bank', 'Paper Builder'],
    '/admin/results-assessment': ['Evaluation', 'Gradebook', 'Moderation & Approval', 'Results & Reports', 'Publish Results', 'Revaluation / Appeal', 'Analysis & Insights', 'Settings', 'Reports & Templates'],
    '/admin/leaderboard-xp': ['Overview', 'Leaderboard', 'Competitions', 'Goals & OKRs', 'Achievements', 'Rewards', 'Analytics', 'Settings'],
    '/admin/campus': ['Buildings & Rooms', 'Facilities', 'Space Booking', 'Maintenance', 'Safety & Compliance', 'Device Management & Control', 'Utilities & Services', 'Reports'],
    '/admin/inventory': ['Stock Overview', 'Recent Transactions', 'Purchase Orders', 'Sales Orders'],
    '/admin/visitors': ['All Visitors', 'Scheduled Visitors', 'Blacklisted Visitors'],
    '/admin/finance': ['Overview', 'P&L Statement', 'General Ledger', 'Revenue & Dues', 'Expenses & Payroll', 'Budgets & Forecast'],
    '/admin/announcements': ['All Notices', 'My Notices', 'Institute Notices', 'Department Notices', 'Drafts', 'Scheduled', 'Pending Approval', 'Expired', 'Archived', 'Message Queue'],
    '/admin/live-chat': ['Conversations', 'Visitors', 'Chatbot (AI) Settings', 'Agents & Teams', 'Automation', 'Reports & Analytics', 'Widget & Setup', 'Auto Assignment', 'Canned Responses', 'Knowledge Base', 'Settings', 'Audit Log'],
    '/admin/contact-queries': ['Contact Inbox', 'Departments & Subjects', 'Contact Channels', 'Office Locations', 'Auto Replies', 'Help Center & Preview', 'Settings', 'Reports & Analytics', 'Audit Log'],
    '/admin/config': ['General Settings', 'Security', 'Email & SMS', 'Payments', 'Integrations', 'Backup & Restore', 'Advanced', 'Login Page', 'Footer Settings'],
    '/admin/website': [
      'CMS Dashboard',
      'Pages',
      'Page Builder',
      'Content Management',
      'News & Events: Announcements',
      'News & Events: Announcement Categories',
      'News & Events: Announcement Details',
      'News & Events: Achievements',
      'News & Events: Achievement Categories',
      'News & Events: Achievement Levels',
      'News & Events: Achievement Gallery',
      'News & Events: Achievement Settings',
      'Media Library',
      'Navigation & Menus',
      'Theme & Branding',
      'Forms & Enquiries',
      'SEO & Analytics',
      'Settings',
    ],
  };

  bool _matchesSubtopic(String route, String query) {
    final subs = _routeSubtopics[route];
    if (subs == null) return false;
    return subs.any((s) => s.toLowerCase().contains(query));
  }

  bool _shouldShowSubTile(String baseRoute, String subLabel) {
    final q = _navSearchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (subLabel.toLowerCase().contains(q)) return true;
    for (final item in _sidebarItems) {
      if (item.route == baseRoute) {
        if (item.label.toLowerCase().contains(q) ||
            _getSectionHeader(item.section).toLowerCase().contains(q)) {
          return true;
        }
      }
    }
    return false;
  }

  bool _isExpandedOrMatched(bool isExpanded, String baseRoute) {
    if (isExpanded) return true;
    final q = _navSearchQuery.trim().toLowerCase();
    if (q.isEmpty) return false;
    return _matchesSubtopic(baseRoute, q);
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final user = authState.userData;
    final role = user?['role']?.toString().toLowerCase() ?? 'super_admin';

    final userName = user?['full_name'] ?? 'System Administrator';
    final isDesktop = Responsive.isDesktop(context);
    final location = GoRouterState.of(context).uri.toString();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Auto-collapse inactive expandable sections using authoritative GoRouter path (not stale browser href)
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isWorkRoute = routePath.startsWith('/admin/work') ||
        routePath.startsWith('/work');
    final isFleetRoute = routePath.startsWith('/admin/fleet');
    final isDriverRoute = routePath.startsWith('/admin/driver-management');
    final isRouteRoute = routePath.startsWith('/admin/route-management');
    final isHrRoute = routePath.startsWith('/admin/hr') ||
        routePath.startsWith('/hr');
    final isClassesRoute = routePath.startsWith('/admin/classes') ||
        routePath.startsWith('/classes');
    final isLibraryRoute = routePath.startsWith('/admin/library') ||
        routePath.startsWith('/library');
    final isHostelRoute = routePath.startsWith('/admin/hostel') ||
        routePath.startsWith('/hostel');
    final isRolesRoute = routePath.startsWith('/admin/roles');
    final isAttendanceRoute = routePath.startsWith('/admin/attendance') ||
        routePath.startsWith('/attendance');
    final isLiveClassRoute = routePath.startsWith('/admin/live-classes') ||
        routePath.startsWith('/live-classes');
    final isLmsRoute = routePath.startsWith('/admin/lms') ||
        routePath.startsWith('/lms');
    final isVisitorsRoute = routePath.startsWith('/admin/visitors') ||
        routePath.startsWith('/visitors');
    final isInventoryRoute = routePath.startsWith('/admin/inventory') ||
        routePath.startsWith('/inventory');
    final isCampusRoute = routePath.startsWith('/admin/campus') ||
        routePath.startsWith('/campus');
    final isExamsRoute = routePath.startsWith('/admin/exams') ||
        routePath.startsWith('/exams');
    final isLeaderboardXpRoute = routePath.startsWith('/admin/leaderboard-xp') ||
        routePath.startsWith('/leaderboard-xp');
    final isResultsAssessmentRoute =
        routePath.startsWith('/admin/results-assessment') ||
            routePath.startsWith('/results-assessment');
    final isAnnouncementsRoute = routePath.startsWith('/admin/announcements') ||
        routePath.startsWith('/admin/notices') ||
        routePath.startsWith('/notices');
    final isLiveChatRoute = routePath.startsWith('/admin/live-chat');
    final isContactManagementRoute =
        routePath.startsWith('/admin/contact-queries');
    final isSystemConfigRoute = routePath.startsWith('/admin/config');
    final isWebsiteCmsRoute = routePath.startsWith('/admin/website');
    final isFinanceRoute = routePath.startsWith('/admin/finance');

    // Only auto-expand active sections when the route actually changes (Accordion style: only 1 section open)
    final locUri = Uri.tryParse(location);
    final currentRoutePath = location.split('?').first;
    if (_lastFullUri != location) {
      _lastFullUri = location;
      final qTab = int.tryParse(locUri?.queryParameters['tab'] ?? '');
      if (qTab != null && getLastSyncedTab(currentRoutePath) != qTab) {
        updateTabUrl(currentRoutePath, qTab);
      }
    }
    if (_lastNavPath != currentRoutePath) {
      _lastNavPath = currentRoutePath;
      clearSyncedTabsExcept(currentRoutePath);
      final initTab = int.tryParse(locUri?.queryParameters['tab'] ?? '');
      if (initTab != null) {
        updateTabUrl(currentRoutePath, initTab);
      }
      if (isWorkRoute) {
        _expandOnlySection('work');
      } else if (isFleetRoute) {
        _expandOnlySection('fleet');
      } else if (isDriverRoute) {
        _expandOnlySection('driver');
      } else if (isRouteRoute) {
        _expandOnlySection('route');
      } else if (isHrRoute) {
        _expandOnlySection('hr');
      } else if (isClassesRoute) {
        _expandOnlySection('classes');
      } else if (isLibraryRoute) {
        _expandOnlySection('library');
      } else if (isHostelRoute) {
        _expandOnlySection('hostel');
      } else if (isRolesRoute) {
        _expandOnlySection('roles');
      } else if (isAttendanceRoute) {
        _expandOnlySection('attendance');
      } else if (isLiveClassRoute) {
        _expandOnlySection('live_classes');
      } else if (isLmsRoute) {
        _expandOnlySection('lms');
      } else if (isVisitorsRoute) {
        _expandOnlySection('visitors');
      } else if (isInventoryRoute) {
        _expandOnlySection('inventory');
      } else if (isCampusRoute) {
        _expandOnlySection('campus');
      } else if (isExamsRoute) {
        _expandOnlySection('exams');
      } else if (isResultsAssessmentRoute) {
        _expandOnlySection('results_assessment');
      } else if (isLeaderboardXpRoute) {
        _expandOnlySection('leaderboard_xp');
      } else if (isAnnouncementsRoute) {
        _expandOnlySection('announcements');
      } else if (isLiveChatRoute) {
        _expandOnlySection('live_chat');
      } else if (isContactManagementRoute) {
        _expandOnlySection('contact_management');
      } else if (isFinanceRoute) {
        _expandOnlySection('finance');
      } else if (isSystemConfigRoute) {
        _expandOnlySection('config');
      } else if (isWebsiteCmsRoute) {
        _expandOnlySection('website');
      } else {
        _collapseAllSections();
      }
    }

    final perm = ref.watch(permissionProvider);
    final supportSess = ref.watch(supportSessionProvider);
    const platformOnlyRoutes = {
      '/admin/institutes',
      '/admin/infra',
      '/admin/apis',
      '/admin/vault',
    };
    final filteredItems = _sidebarItems.where((item) {
      // Strictly hide platform-only items from Institute Admin navigation
      if (platformOnlyRoutes.contains(item.route) && !perm.isSystemRoot) {
        return false;
      }
      if (supportSess.isActive && platformOnlyRoutes.contains(item.route)) {
        return false;
      }

      for (final m in _modules) {
        final screens = m['screens'] as List<dynamic>? ?? [];
        if (screens.contains(item.route)) {
          if (m['is_enabled'] == false) {
            return false;
          }
          if (!perm.hasCrossInstitutionAccess &&
              _instituteToggles.containsKey(m['id'])) {
            if (_instituteToggles[m['id']] == false) {
              return false;
            }
          }
        }
      }

      // Fast module & subtopic search filter
      if (_navSearchQuery.trim().isNotEmpty) {
        final query = _navSearchQuery.trim().toLowerCase();
        final matchesLabel = item.label.toLowerCase().contains(query);
        final matchesSection =
            _getSectionHeader(item.section).toLowerCase().contains(query);
        final matchesSubtopic = _matchesSubtopic(item.route, query);
        if (!matchesLabel && !matchesSection && !matchesSubtopic) {
          return false;
        }
      }

      if (supportSess.isActive) {
        return item.route == '/admin/dashboard' ||
            item.route == '/admin/classes' ||
            item.route == '/admin/attendance' ||
            item.route == '/admin/student-fees' ||
            item.route == '/admin/exams' ||
            item.route == '/admin/results-assessment' ||
            item.route == '/admin/config' ||
            item.route == '/admin/roles' ||
            item.route == '/admin/lookups' ||
            item.route == '/admin/users';
      }

      if (perm.isLoaded) {
        if (item.route == '/admin/lms') {
          return perm.canAccessRoute('/admin/lms') ||
              perm.canAccessRoute('/admin/lms/studio');
        }
        return perm.canAccessRoute(item.route);
      }

      // Minimal safe fallback only while initial permissions are loading
      return item.route == '/admin/dashboard' ||
          item.route == '/admin/calendar' ||
          item.route == '/admin/messaging' ||
          item.route == '/admin/alerts-notifications' ||
          item.route == '/admin/my-profile';
    }).toList();

    final selected = _selectedIndex(location, filteredItems);
    final locPath = Uri.tryParse(location)?.path ?? location;
    final bool isAdminTopLevelRoute = filteredItems.any((item) {
          final itemPath = Uri.tryParse(item.route)?.path ?? item.route;
          return itemPath == locPath;
        }) ||
        locPath == '/admin/dashboard' ||
        locPath == '/admin/ai-chat' ||
        locPath == '/admin/documents' ||
        locPath == '/admin/my-profile' ||
        locPath == '/admin/alerts-notifications' ||
        locPath == '/admin/calendar' ||
        locPath == '/admin/messaging' ||
        locPath == '/admin/insights' ||
        locPath == '/admin/smart-insights' ||
        locPath == '/admin/apis' ||
        locPath == '/admin/live-chat' ||
        locPath == '/admin/lms' ||
        locPath == '/admin/lms/studio' ||
        locPath == '/driver/dashboard' ||
        locPath == '/driver/timetable';
    final bool hideAiFab = locPath.contains('/ai-chat') ||
        locPath.contains('/messaging') ||
        locPath.contains('/live-chat') ||
        locPath.contains('/live-classes/room') ||
        locPath.contains('/meet/') ||
        MediaQuery.viewInsetsOf(context).bottom > 0;

    final String currentUserId = (user?['id'] ?? '').toString();
    final String currentInstId = (user?['effective_institute_id'] ?? user?['institute_id'] ?? '').toString();
    Widget wrapOverlay(Widget shell) {
      if (currentUserId.isEmpty) return shell;
      return InAppNotificationOverlay(
        userId: currentUserId,
        userRole: role.isNotEmpty ? role : 'admin',
        instituteId: currentInstId.isNotEmpty ? currentInstId : null,
        onNotificationReceived: (_) => _fetchAdminAlerts(),
        onNavigate: (r) => shamiitSmartNavigate(context, r),
        child: shell,
      );
    }

    if (isDesktop) {
      final desktopLabel = (selected >= 0 && selected < filteredItems.length)
          ? filteredItems[selected].label
          : 'Admin Portal';
      return wrapOverlay(CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openAdminGlobalSearch,
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _openAdminGlobalSearch,
          const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
            setState(() => _isSidebarCollapsed = !_isSidebarCollapsed);
          },
          const SingleActivator(LogicalKeyboardKey.equal, control: true): () {
            final next = normalizeZoomScale(ref.read(userAppearanceProvider).desktopZoomScale + 0.05);
            ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(next);
            _saveAdminQuickDisplayPreferences(zoomScale: next);
          },
          const SingleActivator(LogicalKeyboardKey.minus, control: true): () {
            final next = normalizeZoomScale(ref.read(userAppearanceProvider).desktopZoomScale - 0.05);
            ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(next);
            _saveAdminQuickDisplayPreferences(zoomScale: next);
          },
          const SingleActivator(LogicalKeyboardKey.digit0, control: true): () {
            ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(1.0);
            _saveAdminQuickDisplayPreferences(zoomScale: 1.0);
          },
          const SingleActivator(LogicalKeyboardKey.slash, shift: true): () {
            showDialog(context: context, builder: (_) => const TopBarShortcutsDialog());
          },
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: theme.scaffoldBackgroundColor,
          body: Column(
            children: [
              SupportSessionBanner(
                onEnded: () {
                  if (context.mounted) context.go('/admin/dashboard');
                },
              ),
              Expanded(
                child: Row(
                  children: [
                    // Permanent Sidebar (Desktop)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutQuad,
                      width: _isSidebarCollapsed ? 76 : 268,
                      decoration: BoxDecoration(
                        color: theme.cardColor,
                        boxShadow: [
                          BoxShadow(
                            color: isDark ? Colors.black12 : Colors.black.withValues(alpha: 0.02),
                            blurRadius: 10,
                            offset: const Offset(2, 0),
                          ),
                        ],
                        border: Border(
                          right: BorderSide(
                            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                            width: 1,
                          ),
                        ),
                      ),
                      child: _buildSidebarContent(
                        isDark: isDark,
                        showLabels: !_isSidebarCollapsed,
                        selected: selected,
                        filteredItems: filteredItems,
                        user: user,
                        userName: userName,
                        role: role,
                        location: location,
                        isDrawer: false,
                      ),
                    ),

                    // Main Content Area with Unified Common Top Bar
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildDesktopTopBar(
                            context: context,
                            isDark: isDark,
                            theme: theme,
                            currentLabel: desktopLabel,
                            user: user,
                            userName: userName,
                            role: role,
                            showAlerts: !perm.isLoaded || perm.canAccessRoute('/admin/alerts-notifications'),
                          ),
                          Expanded(
                            child: AppShellNavigationScope(
                              hasLeftDrawer: true,
                              isTopLevelDrawerRoute: isAdminTopLevelRoute,
                              showShellTopBar: true,
                              activeScreenLabel: desktopLabel,
                              defaultDashboardRoute: role.toLowerCase() == 'driver'
                                  ? '/driver/dashboard'
                                  : '/admin/dashboard',
                              child: widget.child,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          floatingActionButton: hideAiFab
              ? null
              : AiFab(
                  gradient: LinearGradient(
                    colors: [
                      Theme.of(context).colorScheme.primary,
                      Theme.of(context).colorScheme.primary.withValues(alpha: 0.8),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  onPressed: () => _showAiAssistantDialog(context),
                ),
        ),
      ));
    } else {
      String currentLabel = (selected >= 0 && selected < filteredItems.length)
          ? filteredItems[selected].label
          : 'Admin Portal';
      if (locPath == '/driver/dashboard') {
        currentLabel = 'Driver Console';
      } else if (locPath == '/driver/timetable') {
        currentLabel = 'Driver Timetable';
      } else if (locPath == '/admin/vehicle-dashboard') {
        currentLabel = 'Live Tracking';
      }

      // Mobile / Tablet Layout: Dynamic Shell Top Bar + Drawer + Bottom Bar
      return wrapOverlay(Scaffold(
        key: _scaffoldKey,
        backgroundColor: theme.scaffoldBackgroundColor,
        drawerEdgeDragWidth: 52,
        drawerEnableOpenDragGesture: true,
        drawer: Drawer(
          backgroundColor: theme.cardColor,
          width: 285,
          child: SafeArea(
            child: _buildSidebarContent(
              isDark: isDark,
              showLabels: true,
              selected: selected,
              filteredItems: filteredItems,
              user: user,
              userName: userName,
              role: role,
              location: location,
              isDrawer: true,
            ),
          ),
        ),
        body: Column(
          children: [
            SupportSessionBanner(
              onEnded: () {
                if (context.mounted) context.go('/admin/dashboard');
              },
            ),
            _buildMobileTopBar(
              context: context,
              isDark: isDark,
              theme: theme,
              currentLabel: currentLabel,
              user: user,
              userName: userName,
              role: role,
              showAlerts: !perm.isLoaded || perm.canAccessRoute('/admin/alerts-notifications'),
            ),
            Expanded(
              child: SafeArea(
                top: false,
                bottom: true,
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: AppShellNavigationScope(
                    hasLeftDrawer: true,
                    isTopLevelDrawerRoute: isAdminTopLevelRoute,
                    showShellTopBar: true,
                    activeScreenLabel: currentLabel,
                    defaultDashboardRoute: role.toLowerCase() == 'driver'
                        ? '/driver/dashboard'
                        : '/admin/dashboard',
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ],
        ),
        floatingActionButton: hideAiFab
            ? null
            : AiFab(
                gradient: LinearGradient(
                  colors: [
                    Theme.of(context).colorScheme.primary,
                    Theme.of(context).colorScheme.primary.withValues(alpha: 0.8),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                onPressed: () => _showAiAssistantDialog(context),
              ),
      ));
    }
  }

  Widget _buildDesktopTopBar({
    required BuildContext context,
    required bool isDark,
    required ThemeData theme,
    required String currentLabel,
    required Map<String, dynamic>? user,
    required String userName,
    required String role,
    required bool showAlerts,
  }) {
    final primaryColor = theme.colorScheme.primary;
    final avatarUrl = user?['avatar_url']?.toString();
    final instituteName = (user?['institute_name'] ?? '').toString().trim();
    final initials = userName
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((s) => s[0].toUpperCase())
        .join();

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth;
        final showInstituteChip = instituteName.isNotEmpty && availW >= 1060;
        final showShortcutBtn = availW >= 960;
        final showQuickChatBtns = availW >= 900;
        final showNameAndRole = availW >= 860;
        return Container(
          height: 60,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0B1120) : Colors.white,
            border: Border(
              bottom: BorderSide(
                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
              ),
            ),
          ),
          child: Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: availW >= 1060 ? 220 : 170),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: primaryColor.withValues(alpha: isDark ? 0.18 : 0.10),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: primaryColor.withValues(alpha: 0.28)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.apps_rounded, size: 14, color: primaryColor),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          currentLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (showInstituteChip) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 165),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.apartment_rounded,
                            size: 13,
                            color: isDark ? Colors.white70 : const Color(0xFF64748B)),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            instituteName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : const Color(0xFF334155),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: Alignment.center,
                  child: TopHeaderGlobalSearchTrigger(
                    onTap: _openAdminGlobalSearch,
                    placeholder:
                        'Search screens, tabs, students, staff, tickets...',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (showQuickChatBtns) ...[
                ShamiitRouteLink(
                  route: '/admin/ai-chat',
                  child: IconButton(
                    tooltip: 'AI Chat Assistant',
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                    onPressed: () => shamiitSmartNavigate(context, '/admin/ai-chat'),
                    icon: Icon(Icons.smart_toy_outlined, size: 19, color: primaryColor),
                  ),
                ),
                ShamiitRouteLink(
                  route: '/admin/messaging',
                  child: IconButton(
                    tooltip: 'Messages',
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                    onPressed: () => shamiitSmartNavigate(context, '/admin/messaging'),
                    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                  ),
                ),
              ],
              if (showShortcutBtn)
                IconButton(
                  tooltip: 'Keyboard Shortcuts (?)',
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const TopBarShortcutsDialog(),
                  ),
                  icon: const Icon(Icons.keyboard_rounded, size: 18),
                ),
              if (showAlerts)
                TopBarNotificationPopoverButton(
                  compact: true,
                  unreadCount: _unreadAlertsCount,
                  alerts: _recentAlerts,
                  portalPrefix: '/admin',
                  onRefresh: _fetchAdminAlerts,
                  onAlertTap: _handleAdminAlertTap,
                  onMarkAllRead: () async {
                    try {
                      await ApiService().post('/admin/system-alerts/read-all', {});
                    } catch (_) {}
                    if (mounted) {
                      setState(() {
                        _unreadAlertsCount = 0;
                        _recentAlerts = [
                          for (final a in _recentAlerts)
                            TopBarAlertItem(
                              id: a.id,
                              title: a.title,
                              subtitle: a.subtitle,
                              severity: a.severity,
                              timeLabel: a.timeLabel,
                              isRead: true,
                              route: a.route,
                              actionUrl: a.actionUrl,
                              referenceType: a.referenceType,
                              referenceId: a.referenceId,
                              category: a.category,
                              metadata: a.metadata,
                            ),
                        ];
                      });
                    }
                  },
                  onOpenAll: (route) =>
                      shamiitSmartNavigate(context, route ?? '/admin/alerts-notifications'),
                ),
              const SizedBox(width: 4),
              TopBarDisplayMenuButton(
                compact: availW < 960,
                onSavePreferences: _saveAdminQuickDisplayPreferences,
                onOpenProfilePreferences: () => context.go('/admin/my-profile'),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.all(6),
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: () async {
                  final next = isDark ? 'Light' : 'Dark';
                  await ref.read(userAppearanceProvider.notifier).setThemeMode(next);
                  await _saveAdminQuickDisplayPreferences(themeMode: next);
                },
                icon: Icon(
                  isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                  size: 19,
                ),
              ),
              const SizedBox(width: 6),
              ShamiitRouteLink(
                route: '/admin/my-profile',
                onTapOverride: () =>
                    shamiitSmartNavigate(context, '/admin/my-profile'),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color:
                        isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: primaryColor,
                        backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
                            ? NetworkImage(AppConfig.resolveUrl(avatarUrl))
                            : null,
                        child: (avatarUrl == null || avatarUrl.isEmpty)
                            ? Text(
                                initials.isEmpty ? 'A' : initials,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              )
                            : null,
                      ),
                      if (showNameAndRole) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 115),
                          child: Text(
                            userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: primaryColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _roleLabels[role] ?? role.toUpperCase(),
                            style: GoogleFonts.dmSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: primaryColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMobileTopBar({
    required BuildContext context,
    required bool isDark,
    required ThemeData theme,
    required String currentLabel,
    required Map<String, dynamic>? user,
    required String userName,
    required String role,
    required bool showAlerts,
  }) {
    final topPad = MediaQuery.paddingOf(context).top;
    final width = MediaQuery.sizeOf(context).width;
    final isTablet = width >= 600;
    final primaryColor = theme.colorScheme.primary;
    final avatarUrl = user?['avatar_url']?.toString();
    final initials = userName
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((s) => s[0].toUpperCase())
        .join();
    final config = ref.watch(systemConfigProvider);

    return Container(
      padding: EdgeInsets.fromLTRB(
        isTablet ? 12.0 : 6.0,
        topPad + (isTablet ? 6.0 : 4.0),
        isTablet ? 14.0 : 8.0,
        isTablet ? 6.0 : 4.0,
      ),
      decoration: BoxDecoration(
        color: theme.cardColor,
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black26 : Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      child: SizedBox(
        height: isTablet ? 46.0 : 42.0,
        child: Row(
          children: [
            IconButton(
              icon: Icon(
                Icons.menu_rounded,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                size: 22,
              ),
              tooltip: 'Open Navigation Sidebar',
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            Container(
              width: isTablet ? 30 : 28,
              height: isTablet ? 30 : 28,
              decoration: BoxDecoration(
                color: primaryColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: config?.systemLogo != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        AppConfig.resolveUrl(config!.systemLogo),
                        width: isTablet ? 30 : 28,
                        height: isTablet ? 30 : 28,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Icon(
                          Icons.admin_panel_settings_rounded,
                          color: primaryColor,
                          size: isTablet ? 18 : 16,
                        ),
                      ),
                    )
                  : Icon(
                      Icons.admin_panel_settings_rounded,
                      color: primaryColor,
                      size: isTablet ? 18 : 16,
                    ),
            ),
            if (width >= 480) ...[
              const SizedBox(width: 8),
              Text(
                'EduSHAMIIT',
                style: TextStyle(
                  fontSize: isTablet ? 15 : 14,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontFamily: 'Outfit',
                ),
              ),
            ],
            const SizedBox(width: 6),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isTablet ? 10 : 8,
                    vertical: isTablet ? 4 : 3,
                  ),
                  decoration: BoxDecoration(
                    color: primaryColor.withValues(alpha: isDark ? 0.18 : 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    currentLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isTablet ? 12 : 11,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : primaryColor,
                      fontFamily: 'Outfit',
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            TopHeaderGlobalSearchTrigger(
              compact: true,
              onTap: _openAdminGlobalSearch,
            ),
            if (width >= 420) ...[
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
                icon: const Icon(Icons.keyboard_rounded, size: 18),
              ),
              const SizedBox(width: 4),
              TopBarDisplayMenuButton(
                compact: true,
                onSavePreferences: _saveAdminQuickDisplayPreferences,
                onOpenProfilePreferences: () => context.go('/admin/my-profile'),
              ),
            ],
            if (showAlerts)
              TopBarNotificationPopoverButton(
                compact: true,
                unreadCount: _unreadAlertsCount,
                alerts: _recentAlerts,
                portalPrefix: '/admin',
                onRefresh: _fetchAdminAlerts,
                onAlertTap: _handleAdminAlertTap,
                onOpenAll: (route) =>
                    shamiitSmartNavigate(context, route ?? '/admin/alerts-notifications'),
              ),
            const SizedBox(width: 4),
            InkWell(
              onTap: () => context.go('/admin/my-profile'),
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: isTablet ? 15 : 13,
                      backgroundColor: primaryColor,
                      backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
                          ? NetworkImage(AppConfig.resolveUrl(avatarUrl))
                          : null,
                      child: (avatarUrl == null || avatarUrl.isEmpty)
                          ? Text(
                              initials.isEmpty ? 'A' : initials,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            )
                          : null,
                    ),
                    if (isTablet) ...[
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              userName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              _roleLabels[role] ?? role.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                color: isDark ? Colors.white60 : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Unified Reusable Sidebar Widget Shared across Desktop, Tablet & Mobile Drawer
  Widget _buildSidebarContent({
    required bool isDark,
    required bool showLabels,
    required int selected,
    required List<_NavItem> filteredItems,
    required Map<String, dynamic>? user,
    required String userName,
    required String role,
    required String location,
    required bool isDrawer,
  }) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    final query = _navSearchQuery.trim();
    final activeItem = (selected >= 0 && selected < filteredItems.length)
        ? filteredItems[selected]
        : null;
    final activeSection = activeItem?.section;

    final byRoute = <String, _NavItem>{
      for (final it in filteredItems) it.route: it,
    };
    final pinnedItems = <_NavItem>[];
    if (query.isEmpty && _pinnedRoutes.isNotEmpty) {
      for (final pr in _pinnedRoutes) {
        final match = byRoute[pr];
        if (match != null) pinnedItems.add(match);
      }
    }

    final grouped = <NavSection, List<_NavItem>>{};
    for (final it in filteredItems) {
      grouped.putIfAbsent(it.section, () => []).add(it);
    }
    final collapsibleSectionKeys =
        grouped.keys.map((s) => s.name).toList(growable: false);
    final allSectionsFolded = collapsibleSectionKeys.isNotEmpty &&
        collapsibleSectionKeys.every((k) => _collapsedSections.contains(k));
    final anyMenuExpanded = _anySubmenuExpanded();
    final hasAnyExpandableInFiltered =
        filteredItems.any((it) => _routeSubtopics.containsKey(it.route));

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
                    ? primaryColor.withValues(alpha: isDark ? 0.12 : 0.07)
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
                        ? primaryColor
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
                            ? primaryColor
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

    Widget buildItemTile(_NavItem item, {bool inPinnedSection = false}) {
      if (!inPinnedSection) {
        switch (item.label) {
          case 'Fleet Management':
            return _buildExpandableFleetTile(isDark, showLabels, location, isDrawer);
          case 'Driver Management':
            return _buildExpandableDriverTile(isDark, showLabels, location, isDrawer);
          case 'Route Management':
            return _buildExpandableRouteTile(isDark, showLabels, location, isDrawer);
          case 'Work Management':
            return _buildExpandableWorkTile(isDark, showLabels, location, isDrawer);
          case 'HR Suite':
            return _buildExpandableHrTile(isDark, showLabels, location, isDrawer);
          case 'Classes & Facilities':
            return _buildExpandableClassesTile(isDark, showLabels, location, isDrawer);
          case 'Library Management':
            return _buildExpandableLibraryTile(isDark, showLabels, location, isDrawer);
          case 'Hostel Management':
            return _buildExpandableHostelTile(isDark, showLabels, location, isDrawer);
          case 'Roles & Permissions':
            return _buildExpandableRolesTile(isDark, showLabels, location, isDrawer);
          case 'Attendance Hub':
            return _buildExpandableAttendanceTile(isDark, showLabels, location, isDrawer);
          case 'Live Class Management':
            return _buildExpandableLiveClassTile(isDark, showLabels, location, isDrawer);
          case 'LMS Management':
            return _buildExpandableLmsTile(isDark, showLabels, location, isDrawer);
          case 'Visitors Management':
            return _buildExpandableVisitorsTile(isDark, showLabels, location, isDrawer);
          case 'Inventory Management':
            return _buildExpandableInventoryTile(isDark, showLabels, location, isDrawer);
          case 'Campus Management':
            return _buildExpandableCampusTile(isDark, showLabels, location, isDrawer);
          case 'Exams Management':
            return _buildExpandableExamsTile(isDark, showLabels, location, isDrawer);
          case 'Results & Assessment':
            return _buildExpandableResultsAssessmentTile(isDark, showLabels, location, isDrawer);
          case 'Leaderboard & XP':
            return _buildExpandableLeaderboardXpTile(isDark, showLabels, location, isDrawer);
          case 'Announcements':
            return _buildExpandableAnnouncementsTile(isDark, showLabels, location, isDrawer);
          case 'Live Chat & AI Support':
            return _buildExpandableLiveChatTile(isDark, showLabels, location, isDrawer);
          case 'Contact Management':
            return _buildExpandableContactManagementTile(isDark, showLabels, location, isDrawer);
          case 'Financial Suite':
            return _buildExpandableFinanceTile(isDark, showLabels, location, isDrawer);
          case 'System Config':
            return _buildExpandableSystemConfigTile(isDark, showLabels, location, isDrawer);
          case 'Website CMS':
            return _buildExpandableWebsiteCmsTile(isDark, showLabels, location, isDrawer);
        }
      }
      final idxInFiltered = filteredItems.indexWhere((f) => f.route == item.route);
      final isSelected = idxInFiltered >= 0 && idxInFiltered == selected;
      return _buildSidebarTile(
        item: item,
        isSelected: isSelected,
        isDark: isDark,
        showLabels: showLabels,
        onTap: () {
          if (isDrawer) Navigator.of(context).pop();
          setState(() => _collapseAllSections());
          if (role == 'driver' && item.route == '/admin/dashboard') {
            context.go('/driver/dashboard');
          } else {
            context.go(item.route);
          }
        },
      );
    }

    final navWidgets = <Widget>[];
    if (filteredItems.isEmpty && showLabels) {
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
                'No modules match "$query"',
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
      if (showLabels) {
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
      for (final pItem in pinnedItems) {
        navWidgets.add(buildItemTile(pItem, inPinnedSection: true));
      }
    }
    for (final entry in grouped.entries) {
      final isSectionActive = entry.key == activeSection;
      final sectionCollapsed = query.isEmpty &&
          !isSectionActive &&
          _collapsedSections.contains(entry.key.name);
      if (showLabels) {
        navWidgets.add(
          buildSectionHeader(
            title: _getSectionHeader(entry.key),
            icon: _getSectionIcon(entry.key),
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
      if (!showLabels || !sectionCollapsed) {
        for (final item in entry.value) {
          navWidgets.add(buildItemTile(item));
        }
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: 14,
        horizontal: showLabels ? 12 : 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Brand Header Section
          _buildBrandHeader(isDark, showLabels, isDrawer),
          const SizedBox(height: 12),

          // Search Box & Section / Menu Controls (when expanded/drawer)
          if (showLabels) ...[
            TextField(
              controller: _searchController,
              onChanged: (val) {
                setState(() {
                  _navSearchQuery = val;
                });
              },
              style: GoogleFonts.dmSans(fontSize: 12.5),
              decoration: InputDecoration(
                hintText: 'Search modules...',
                hintStyle: GoogleFonts.dmSans(
                  fontSize: 12,
                  color: isDark
                      ? const Color(0xFF64748B)
                      : const Color(0xFF94A3B8),
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 16,
                  color: isDark
                      ? const Color(0xFF64748B)
                      : const Color(0xFF94A3B8),
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searchController.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 14),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _navSearchQuery = '');
                        },
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: _openAdminGlobalSearch,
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
                fillColor:
                    isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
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
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (collapsibleSectionKeys.isNotEmpty)
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              setState(() {
                                if (allSectionsFolded) {
                                  _collapsedSections.clear();
                                } else {
                                  _collapsedSections
                                    ..clear()
                                    ..addAll(collapsibleSectionKeys);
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
                        if (hasAnyExpandableInFiltered)
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              setState(() {
                                if (anyMenuExpanded) {
                                  _collapseAllSections();
                                } else {
                                  _expandAllSubmenus();
                                }
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 3),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    anyMenuExpanded
                                        ? Icons.unfold_less_rounded
                                        : Icons.unfold_more_rounded,
                                    size: 13,
                                    color: primaryColor,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    anyMenuExpanded
                                        ? 'Collapse menus'
                                        : 'Expand menus',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: primaryColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_isLoadingModules)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                      minHeight: 2, color: primaryColor),
                ),
              ),
            const SizedBox(height: 6),
          ],

          // Navigation Items List
          Expanded(
            child: ListView(
              children: navWidgets,
            ),
          ),

          // User Profile Section
          Divider(color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
          const SizedBox(height: 8),
          _buildProfileFooter(isDark, user, userName, showLabels, isDrawer),
        ],
      ),
    );
  }

  Widget _buildBrandHeader(bool isDark, bool showLabels, bool isDrawer) {
    if (!showLabels) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Consumer(
              builder: (context, ref, child) {
                final config = ref.watch(systemConfigProvider);
                return Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: config?.systemLogo != null
                      ? Image.network(
                          AppConfig.resolveUrl(config!.systemLogo),
                          width: 24,
                          height: 24,
                          errorBuilder: (_, __, ___) => Icon(
                            Icons.admin_panel_settings_rounded,
                            color: Theme.of(context).colorScheme.primary,
                            size: 24,
                          ),
                        )
                      : Icon(
                          Icons.admin_panel_settings_rounded,
                          color: Theme.of(context).colorScheme.primary,
                          size: 24,
                        ),
                );
              },
            ),
            const SizedBox(height: 8),
            IconButton(
              icon: const Icon(
                Icons.menu_rounded,
                color: Color(0xFF64748B),
                size: 20,
              ),
              onPressed: () {
                setState(() {
                  _isSidebarCollapsed = false;
                });
              },
            ),
          ],
        ),
      );
    } else {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Consumer(
              builder: (context, ref, child) {
                final config = ref.watch(systemConfigProvider);
                return Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: config?.systemLogo != null
                          ? Image.network(
                              AppConfig.resolveUrl(config!.systemLogo),
                              width: 24,
                              height: 24,
                              errorBuilder: (_, __, ___) => Icon(
                                Icons.admin_panel_settings_rounded,
                                color: Theme.of(context).colorScheme.primary,
                                size: 24,
                              ),
                            )
                          : Icon(
                              Icons.admin_panel_settings_rounded,
                              color: Theme.of(context).colorScheme.primary,
                              size: 24,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        config?.systemName ?? 'EduSHAMIIT ERP',
                        style: TextStyle(
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          fontFamily: 'Outfit',
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(
              isDrawer ? Icons.close_rounded : Icons.menu_open_rounded,
              color: isDark ? Colors.white70 : const Color(0xFF64748B),
              size: 20,
            ),
            onPressed: () {
              if (isDrawer) {
                Navigator.of(context).pop();
              } else {
                setState(() {
                  _isSidebarCollapsed = true;
                });
              }
            },
          ),
        ],
      );
    }
  }

  Widget _buildSidebarTile({
    required _NavItem item,
    required bool isSelected,
    required bool isDark,
    required bool showLabels,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    final isPinned = _pinnedRoutes.contains(item.route);
    return _AdminSidebarTile(
      item: item,
      sectionTitle: _getSectionHeader(item.section),
      isSelected: isSelected,
      isDark: isDark,
      showLabels: showLabels,
      isPinned: isPinned,
      onTogglePin: () => _togglePinnedRoute(item.route),
      onTap: onTap,
      trailing: trailing,
    );
  }

  bool _anySubmenuExpanded() {
    return _isWorkExpanded ||
        _isFleetExpanded ||
        _isDriverExpanded ||
        _isRouteExpanded ||
        _isHrExpanded ||
        _isClassesExpanded ||
        _isLibraryExpanded ||
        _isHostelExpanded ||
        _isRolesExpanded ||
        _isAttendanceExpanded ||
        _isLiveClassExpanded ||
        _isLmsExpanded ||
        _isVisitorsExpanded ||
        _isInventoryExpanded ||
        _isCampusExpanded ||
        _isExamsExpanded ||
        _isResultsAssessmentExpanded ||
        _isLeaderboardXpExpanded ||
        _isAnnouncementsExpanded ||
        _isLiveChatExpanded ||
        _isContactManagementExpanded ||
        _isSystemConfigExpanded ||
        _isWebsiteCmsExpanded ||
        _isFinanceExpanded;
  }

  void _expandAllSubmenus() {
    _isWorkExpanded = true;
    _isFleetExpanded = true;
    _isDriverExpanded = true;
    _isRouteExpanded = true;
    _isHrExpanded = true;
    _isClassesExpanded = true;
    _isLibraryExpanded = true;
    _isHostelExpanded = true;
    _isRolesExpanded = true;
    _isAttendanceExpanded = true;
    _isLiveClassExpanded = true;
    _isLmsExpanded = true;
    _isVisitorsExpanded = true;
    _isInventoryExpanded = true;
    _isCampusExpanded = true;
    _isExamsExpanded = true;
    _isResultsAssessmentExpanded = true;
    _isLeaderboardXpExpanded = true;
    _isAnnouncementsExpanded = true;
    _isLiveChatExpanded = true;
    _isContactManagementExpanded = true;
    _isSystemConfigExpanded = true;
    _isWebsiteCmsExpanded = true;
    _isFinanceExpanded = true;
  }

  void _collapseAllSections() {
    _isWorkExpanded = false;
    _isFleetExpanded = false;
    _isDriverExpanded = false;
    _isRouteExpanded = false;
    _isHrExpanded = false;
    _isClassesExpanded = false;
    _isLibraryExpanded = false;
    _isHostelExpanded = false;
    _isRolesExpanded = false;
    _isAttendanceExpanded = false;
    _isLiveClassExpanded = false;
    _isLmsExpanded = false;
    _isVisitorsExpanded = false;
    _isInventoryExpanded = false;
    _isCampusExpanded = false;
    _isExamsExpanded = false;
    _isResultsAssessmentExpanded = false;
    _isLeaderboardXpExpanded = false;
    _isAnnouncementsExpanded = false;
    _isLiveChatExpanded = false;
    _isContactManagementExpanded = false;
    _isSystemConfigExpanded = false;
    _isWebsiteCmsExpanded = false;
    _isFinanceExpanded = false;
  }

  void _expandOnlySection(String sectionKey) {
    _collapseAllSections();
    switch (sectionKey) {
      case 'work':
        _isWorkExpanded = true;
        break;
      case 'fleet':
        _isFleetExpanded = true;
        break;
      case 'driver':
        _isDriverExpanded = true;
        break;
      case 'route':
        _isRouteExpanded = true;
        break;
      case 'hr':
        _isHrExpanded = true;
        break;
      case 'classes':
        _isClassesExpanded = true;
        break;
      case 'library':
        _isLibraryExpanded = true;
        break;
      case 'hostel':
        _isHostelExpanded = true;
        break;
      case 'roles':
        _isRolesExpanded = true;
        break;
      case 'attendance':
        _isAttendanceExpanded = true;
        break;
      case 'live_classes':
        _isLiveClassExpanded = true;
        break;
      case 'lms':
        _isLmsExpanded = true;
        break;
      case 'visitors':
        _isVisitorsExpanded = true;
        break;
      case 'inventory':
        _isInventoryExpanded = true;
        break;
      case 'campus':
        _isCampusExpanded = true;
        break;
      case 'exams':
        _isExamsExpanded = true;
        break;
      case 'results_assessment':
        _isResultsAssessmentExpanded = true;
        break;
      case 'leaderboard_xp':
        _isLeaderboardXpExpanded = true;
        break;
      case 'announcements':
        _isAnnouncementsExpanded = true;
        break;
      case 'live_chat':
        _isLiveChatExpanded = true;
        break;
      case 'contact_management':
        _isContactManagementExpanded = true;
        break;
      case 'finance':
        _isFinanceExpanded = true;
        break;
      case 'config':
        _isSystemConfigExpanded = true;
        break;
      case 'website':
        _isWebsiteCmsExpanded = true;
        break;
    }
  }

  void _toggleSection(String sectionKey) {
    setState(() {
      bool isCurrentlyOpen = false;
      switch (sectionKey) {
        case 'work':
          isCurrentlyOpen = _isWorkExpanded;
          break;
        case 'fleet':
          isCurrentlyOpen = _isFleetExpanded;
          break;
        case 'driver':
          isCurrentlyOpen = _isDriverExpanded;
          break;
        case 'route':
          isCurrentlyOpen = _isRouteExpanded;
          break;
        case 'hr':
          isCurrentlyOpen = _isHrExpanded;
          break;
        case 'classes':
          isCurrentlyOpen = _isClassesExpanded;
          break;
        case 'library':
          isCurrentlyOpen = _isLibraryExpanded;
          break;
        case 'hostel':
          isCurrentlyOpen = _isHostelExpanded;
          break;
        case 'roles':
          isCurrentlyOpen = _isRolesExpanded;
          break;
        case 'attendance':
          isCurrentlyOpen = _isAttendanceExpanded;
          break;
        case 'live_classes':
          isCurrentlyOpen = _isLiveClassExpanded;
          break;
        case 'lms':
          isCurrentlyOpen = _isLmsExpanded;
          break;
        case 'visitors':
          isCurrentlyOpen = _isVisitorsExpanded;
          break;
        case 'inventory':
          isCurrentlyOpen = _isInventoryExpanded;
          break;
        case 'campus':
          isCurrentlyOpen = _isCampusExpanded;
          break;
        case 'exams':
          isCurrentlyOpen = _isExamsExpanded;
          break;
        case 'results_assessment':
          isCurrentlyOpen = _isResultsAssessmentExpanded;
          break;
        case 'leaderboard_xp':
          isCurrentlyOpen = _isLeaderboardXpExpanded;
          break;
        case 'announcements':
          isCurrentlyOpen = _isAnnouncementsExpanded;
          break;
        case 'live_chat':
          isCurrentlyOpen = _isLiveChatExpanded;
          break;
        case 'contact_management':
          isCurrentlyOpen = _isContactManagementExpanded;
          break;
        case 'finance':
          isCurrentlyOpen = _isFinanceExpanded;
          break;
        case 'config':
          isCurrentlyOpen = _isSystemConfigExpanded;
          break;
        case 'website':
          isCurrentlyOpen = _isWebsiteCmsExpanded;
          break;
      }

      if (isCurrentlyOpen) {
        _collapseAllSections();
      } else {
        _expandOnlySection(sectionKey);
      }
    });
  }

  Widget _buildChevronTrailing({
    required bool isExpanded,
    required bool isRouteActive,
    required bool isDark,
    required VoidCallback onToggle,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
          ),
          child: AnimatedRotation(
            turns: isExpanded ? 0.25 : 0.0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: Icon(
              Icons.chevron_right_rounded,
              color: isRouteActive
                  ? Theme.of(context).colorScheme.primary
                  : (isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B)),
              size: 18,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileFooter(bool isDark, Map<String, dynamic>? user,
      String userName, bool showLabels, bool isDrawer) {
    final role = user?['role']?.toString().toLowerCase() ?? 'super_admin';
    if (!showLabels) {
      return Tooltip(
        message:
            "$userName\n${_roleLabels[role] ?? role.toUpperCase().replaceAll('_', ' ')}",
        preferBelow: false,
        child: Center(
          child: InkWell(
            onTap: () {
              if (isDrawer) Navigator.of(context).pop();
              context.go('/admin/my-profile');
            },
            borderRadius: BorderRadius.circular(8),
            child: CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
              backgroundImage: user?['avatar_url'] != null &&
                      user!['avatar_url'].toString().trim().isNotEmpty
                  ? NetworkImage(AppConfig.resolveUrl(user['avatar_url'].toString()))
                  : null,
              child: (user?['avatar_url'] == null ||
                      user!['avatar_url'].toString().trim().isEmpty)
                  ? Icon(Icons.person, color: Theme.of(context).colorScheme.primary)
                  : null,
            ),
          ),
        ),
      );
    } else {
      return Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () {
                if (isDrawer) Navigator.of(context).pop();
                context.go('/admin/my-profile');
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 4.0, horizontal: 4.0),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor:
                          Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                      backgroundImage: user?['avatar_url'] != null &&
                              user!['avatar_url'].toString().trim().isNotEmpty
                          ? NetworkImage(AppConfig.resolveUrl(user['avatar_url'].toString()))
                          : null,
                      child: (user?['avatar_url'] == null ||
                              user!['avatar_url'].toString().trim().isEmpty)
                          ? Icon(Icons.person, color: Theme.of(context).colorScheme.primary)
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            userName,
                            style: TextStyle(
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A),
                                fontWeight: FontWeight.bold,
                                fontSize: 12),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            _roleLabels[role] ??
                                role.replaceAll('_', ' ').toUpperCase(),
                            style: const TextStyle(
                                color: Color(0xFF64748B), fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }
  }

  void _showAiAssistantDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        final textController = TextEditingController();
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor: const Color(0xFF13182C),
          title: Row(
            children: [
              Icon(Icons.assistant, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Shami — AI Admin Assistant',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'How can I help you customize or control institute operations today?',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: textController,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'e.g., Send notice to 10A, check collections...',
                      hintStyle:
                          const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                      filled: true,
                      fillColor: const Color(0xFF0B0D19),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close',
                  style: TextStyle(color: Color(0xFF64748B))),
            ),
            ElevatedButton(
              onPressed: () {
                final prompt = textController.text.trim();
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('AI processing request: "$prompt"')),
                );
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary),
              child: const Text('Execute Prompt',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  int _resolveActiveTabIndex(
      String baseRoute, String location, String currentUrl) {
    final synced = getLastSyncedTab(baseRoute);
    if (synced != null) return synced;
    final locUri = Uri.tryParse(location);
    final winUri = Uri.tryParse(currentUrl);
    final normBase = normalizeTabRoutePath(baseRoute);
    final normWinPath =
        winUri != null ? normalizeTabRoutePath(winUri.path) : '';
    final rawTab = (winUri != null &&
            normWinPath == normBase &&
            winUri.queryParameters['tab'] != null)
        ? winUri.queryParameters['tab']
        : locUri?.queryParameters['tab'];
    if (rawTab == null || rawTab.isEmpty) return 0;
    final match = RegExp(r'^(\d+)').firstMatch(rawTab.trim());
    return match != null ? (int.tryParse(match.group(1)!) ?? 0) : 0;
  }

  Widget _buildExpandableFleetTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isFleetRoute = routePath.startsWith('/admin/fleet');
    final activeTab =
        _resolveActiveTabIndex('/admin/fleet', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.directions_bus_rounded,
            label: 'Fleet Management',
            route: '/admin/fleet',
            section: NavSection.transportFleet,
          ),
          isSelected: isFleetRoute && !_isFleetExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isFleetRoute) {
              _toggleSection('fleet');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('fleet');
              context.go('/admin/fleet');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isFleetExpanded,
                  isRouteActive: isFleetRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('fleet'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isFleetExpanded, '/admin/fleet') && showLabels) ...[
          _buildSubTile('Overview', '/admin/fleet', 0,
              isFleetRoute && activeTab == 0, isDark, isDrawer, 'fleet'),
          _buildSubTile('Vehicles', '/admin/fleet', 1,
              isFleetRoute && activeTab == 1, isDark, isDrawer, 'fleet'),
          _buildSubTile('Vehicle Categories', '/admin/fleet', 2,
              isFleetRoute && activeTab == 2, isDark, isDrawer, 'fleet'),
          _buildSubTile('Vehicle Documents', '/admin/fleet', 3,
              isFleetRoute && activeTab == 3, isDark, isDrawer, 'fleet'),
        ],
      ],
    );
  }

  Widget _buildExpandableDriverTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isDriverRoute = routePath.startsWith('/admin/driver-management');
    final activeTab =
        _resolveActiveTabIndex('/admin/driver-management', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.airline_seat_recline_normal_rounded,
            label: 'Driver Management',
            route: '/admin/driver-management',
            section: NavSection.transportFleet,
          ),
          isSelected: isDriverRoute && !_isDriverExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isDriverRoute) {
              _toggleSection('driver');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('driver');
              context.go('/admin/driver-management');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isDriverExpanded,
                  isRouteActive: isDriverRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('driver'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isDriverExpanded, '/admin/driver-management') && showLabels) ...[
          _buildSubTile('Driver List', '/admin/driver-management', 0,
              isDriverRoute && activeTab == 0, isDark, isDrawer, 'driver'),
          _buildSubTile('License & Documents', '/admin/driver-management', 1,
              isDriverRoute && activeTab == 1, isDark, isDrawer, 'driver'),
          _buildSubTile('Performance', '/admin/driver-management', 2,
              isDriverRoute && activeTab == 2, isDark, isDrawer, 'driver'),
          _buildSubTile('Training', '/admin/driver-management', 3,
              isDriverRoute && activeTab == 3, isDark, isDrawer, 'driver'),
          _buildSubTile('Violations', '/admin/driver-management', 4,
              isDriverRoute && activeTab == 4, isDark, isDrawer, 'driver'),
        ],
      ],
    );
  }

  Widget _buildExpandableRouteTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isRouteRoute = routePath.startsWith('/admin/route-management');
    final activeTab =
        _resolveActiveTabIndex('/admin/route-management', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.map_outlined,
            label: 'Route Management',
            route: '/admin/route-management',
            section: NavSection.transportFleet,
          ),
          isSelected: isRouteRoute && !_isRouteExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isRouteRoute) {
              _toggleSection('route');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('route');
              context.go('/admin/route-management');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isRouteExpanded,
                  isRouteActive: isRouteRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('route'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isRouteExpanded, '/admin/route-management') && showLabels) ...[
          _buildSubTile('Overview', '/admin/route-management', 0,
              isRouteRoute && activeTab == 0, isDark, isDrawer, 'route'),
          _buildSubTile('Live Tracking', '/admin/route-management', 1,
              isRouteRoute && activeTab == 1, isDark, isDrawer, 'route'),
          _buildSubTile('Routes', '/admin/route-management', 2,
              isRouteRoute && activeTab == 2, isDark, isDrawer, 'route'),
          _buildSubTile('Stops', '/admin/route-management', 3,
              isRouteRoute && activeTab == 3, isDark, isDrawer, 'route'),
          _buildSubTile('Passenger Assignment', '/admin/route-management', 4,
              isRouteRoute && activeTab == 4, isDark, isDrawer, 'route'),
          _buildSubTile('Reports', '/admin/route-management', 5,
              isRouteRoute && activeTab == 5, isDark, isDrawer, 'route'),
        ],
      ],
    );
  }

  Widget _buildExpandableFinanceTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isFinanceRoute = routePath.startsWith('/admin/finance');
    final activeTab =
        _resolveActiveTabIndex('/admin/finance', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Financial Suite',
            route: '/admin/finance',
            section: NavSection.financePayroll,
          ),
          isSelected: isFinanceRoute && !_isFinanceExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isFinanceRoute) {
              _toggleSection('finance');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('finance');
              context.go('/admin/finance');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isFinanceExpanded,
                  isRouteActive: isFinanceRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('finance'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isFinanceExpanded, '/admin/finance') &&
            showLabels) ...[
          _buildSubTile('Overview', '/admin/finance', 0,
              isFinanceRoute && activeTab == 0, isDark, isDrawer, 'finance'),
          _buildSubTile('P&L Statement', '/admin/finance', 1,
              isFinanceRoute && activeTab == 1, isDark, isDrawer, 'finance'),
          _buildSubTile('General Ledger', '/admin/finance', 2,
              isFinanceRoute && activeTab == 2, isDark, isDrawer, 'finance'),
          _buildSubTile('Revenue & Dues', '/admin/finance', 3,
              isFinanceRoute && activeTab == 3, isDark, isDrawer, 'finance'),
          _buildSubTile('Expenses & Payroll', '/admin/finance', 4,
              isFinanceRoute && activeTab == 4, isDark, isDrawer, 'finance'),
          _buildSubTile('Budgets & Forecast', '/admin/finance', 5,
              isFinanceRoute && activeTab == 5, isDark, isDrawer, 'finance'),
        ],
      ],
    );
  }

  Widget _buildExpandableHrTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final cleanPath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isHrRoute =
        cleanPath.startsWith('/admin/hr') || cleanPath.startsWith('/hr');

    final String activeHrSub;
    if (cleanPath.startsWith('/admin/hr/recruitment') ||
        cleanPath.startsWith('/hr/recruitment')) {
      activeHrSub = 'recruitment';
    } else if (cleanPath.startsWith('/admin/hr/onboarding') ||
        cleanPath.startsWith('/hr/onboarding')) {
      activeHrSub = 'onboarding';
    } else if (cleanPath.startsWith('/admin/hr/training') ||
        cleanPath.startsWith('/hr/training')) {
      activeHrSub = 'training';
    } else if (cleanPath.startsWith('/admin/hr/policies') ||
        cleanPath.startsWith('/hr/policies')) {
      activeHrSub = 'policies';
    } else if (cleanPath.startsWith('/admin/hr') ||
        cleanPath.startsWith('/hr')) {
      activeHrSub = 'overview';
    } else {
      activeHrSub = '';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.badge_outlined,
            label: 'HR Suite',
            route: '/admin/hr/overview',
            section: NavSection.peopleAccess,
          ),
          isSelected: isHrRoute && !_isHrExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isHrRoute) {
              _toggleSection('hr');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('hr');
              context.go('/admin/hr/overview');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isHrExpanded,
                  isRouteActive: isHrRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('hr'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isHrExpanded, '/admin/hr/overview') && showLabels) ...[
          _buildHrRouteSubTile('Overview', '/admin/hr/overview',
              activeHrSub == 'overview', isDark, isDrawer),
          _buildHrRouteSubTile('Recruitment', '/admin/hr/recruitment',
              activeHrSub == 'recruitment', isDark, isDrawer),
          _buildHrRouteSubTile('Onboarding', '/admin/hr/onboarding',
              activeHrSub == 'onboarding', isDark, isDrawer),
          _buildHrRouteSubTile('Training & Learning', '/admin/hr/training',
              activeHrSub == 'training', isDark, isDrawer),
          _buildHrRouteSubTile('Policies & Documents', '/admin/hr/policies',
              activeHrSub == 'policies', isDark, isDrawer),
        ],
      ],
    );
  }

  Widget _buildExpandableClassesTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isClassesRoute = routePath.startsWith('/admin/classes') ||
        routePath.startsWith('/classes');
    final activeTab =
        _resolveActiveTabIndex('/admin/classes', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.meeting_room_outlined,
            label: 'Classes & Facilities',
            route: '/admin/classes',
            section: NavSection.academicsLearning,
          ),
          isSelected: isClassesRoute && !_isClassesExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isClassesRoute) {
              _toggleSection('classes');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('classes');
              context.go('/admin/classes');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isClassesExpanded,
                  isRouteActive: isClassesRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('classes'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isClassesExpanded, '/admin/classes') && showLabels) ...[
          _buildSubTile('Classes', '/admin/classes', 0,
              isClassesRoute && activeTab == 0, isDark, isDrawer, 'classes'),
          _buildSubTile('Sections', '/admin/classes', 1,
              isClassesRoute && activeTab == 1, isDark, isDrawer, 'classes'),
          _buildSubTile('Subjects', '/admin/classes', 2,
              isClassesRoute && activeTab == 2, isDark, isDrawer, 'classes'),
        ],
      ],
    );
  }

  Widget _buildExpandableWorkTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isWorkRoute =
        routePath.startsWith('/admin/work') || routePath.startsWith('/work');
    int activeTab =
        _resolveActiveTabIndex('/admin/work', location, currentUrl);
    if (routePath.startsWith('/admin/work/list')) {
      activeTab = 1;
    }
    if (routePath.startsWith('/admin/work/backlog')) {
      activeTab = 2;
    }
    if (routePath.startsWith('/admin/work/sprints')) {
      activeTab = 3;
    }
    if (routePath.startsWith('/admin/work/team')) {
      activeTab = 4;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.view_kanban_rounded,
            label: 'Work Management',
            route: '/admin/work',
            section: NavSection.workspaceCommand,
          ),
          isSelected: isWorkRoute && !_isWorkExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isWorkRoute) {
              _toggleSection('work');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('work');
              context.go('/admin/work');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isWorkExpanded,
                  isRouteActive: isWorkRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('work'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isWorkExpanded, '/admin/work') && showLabels) ...[
          _buildSubTile('Board', '/admin/work', 0,
              isWorkRoute && activeTab == 0, isDark, isDrawer, 'work'),
          _buildSubTile('List', '/admin/work', 1, isWorkRoute && activeTab == 1,
              isDark, isDrawer, 'work'),
          _buildSubTile('Backlog', '/admin/work', 2,
              isWorkRoute && activeTab == 2, isDark, isDrawer, 'work'),
          _buildSubTile('Sprints', '/admin/work', 3,
              isWorkRoute && activeTab == 3, isDark, isDrawer, 'work'),
          _buildSubTile('Team', '/admin/work', 4, isWorkRoute && activeTab == 4,
              isDark, isDrawer, 'work'),
        ],
      ],
    );
  }

  Widget _buildExpandableLibraryTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isLibraryRoute = routePath.startsWith('/admin/library') ||
        routePath.startsWith('/library');
    final activeTab =
        _resolveActiveTabIndex('/admin/library', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.local_library_outlined,
            label: 'Library Management',
            route: '/admin/library',
            section: NavSection.campusOperations,
          ),
          isSelected: isLibraryRoute && !_isLibraryExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isLibraryRoute) {
              _toggleSection('library');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('library');
              context.go('/admin/library');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isLibraryExpanded,
                  isRouteActive: isLibraryRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('library'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isLibraryExpanded, '/admin/library') && showLabels) ...[
          _buildSubTile('Books', '/admin/library', 0,
              isLibraryRoute && activeTab == 0, isDark, isDrawer, 'library'),
          _buildSubTile('Members', '/admin/library', 1,
              isLibraryRoute && activeTab == 1, isDark, isDrawer, 'library'),
          _buildSubTile('Issue / Return', '/admin/library', 2,
              isLibraryRoute && activeTab == 2, isDark, isDrawer, 'library'),
          _buildSubTile('Requests', '/admin/library', 3,
              isLibraryRoute && activeTab == 3, isDark, isDrawer, 'library'),
        ],
      ],
    );
  }

  Widget _buildExpandableHostelTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isHostelRoute = routePath.startsWith('/admin/hostel') ||
        routePath.startsWith('/hostel');
    int activeTab =
        _resolveActiveTabIndex('/admin/hostel', location, currentUrl);
    if (routePath.endsWith('/rooms')) {
      activeTab = 1;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.apartment_rounded,
            label: 'Hostel Management',
            route: '/admin/hostel',
            section: NavSection.campusOperations,
          ),
          isSelected: isHostelRoute && !_isHostelExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isHostelRoute) {
              _toggleSection('hostel');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('hostel');
              context.go('/admin/hostel');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isHostelExpanded,
                  isRouteActive: isHostelRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('hostel'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isHostelExpanded, '/admin/hostel') && showLabels) ...[
          _buildSubTile('Overview', '/admin/hostel', 0,
              isHostelRoute && activeTab == 0, isDark, isDrawer, 'hostel'),
          _buildSubTile('Rooms & Allocation', '/admin/hostel', 1,
              isHostelRoute && activeTab == 1, isDark, isDrawer, 'hostel'),
          _buildSubTile('Hostel Students', '/admin/hostel', 2,
              isHostelRoute && activeTab == 2, isDark, isDrawer, 'hostel'),
          _buildSubTile('Staff Management', '/admin/hostel', 3,
              isHostelRoute && activeTab == 3, isDark, isDrawer, 'hostel'),
          _buildSubTile('Fees & Billing', '/admin/hostel', 4,
              isHostelRoute && activeTab == 4, isDark, isDrawer, 'hostel'),
          _buildSubTile('Leave & Outing', '/admin/hostel', 5,
              isHostelRoute && activeTab == 5, isDark, isDrawer, 'hostel'),
          _buildSubTile('Complaints', '/admin/hostel', 6,
              isHostelRoute && activeTab == 6, isDark, isDrawer, 'hostel'),
          _buildSubTile('Reports', '/admin/hostel', 7,
              isHostelRoute && activeTab == 7, isDark, isDrawer, 'hostel'),
        ],
      ],
    );
  }

  Widget _buildExpandableRolesTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isRolesRoute = routePath.startsWith('/admin/roles');
    final activeTab =
        _resolveActiveTabIndex('/admin/roles', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.admin_panel_settings_outlined,
            label: 'Roles & Permissions',
            route: '/admin/roles',
            section: NavSection.peopleAccess,
          ),
          isSelected: isRolesRoute && !_isRolesExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isRolesRoute) {
              _toggleSection('roles');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('roles');
              context.go('/admin/roles');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isRolesExpanded,
                  isRouteActive: isRolesRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('roles'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isRolesExpanded, '/admin/roles') && showLabels) ...[
          _buildSubTile('Roles', '/admin/roles', 0,
              isRolesRoute && activeTab == 0, isDark, isDrawer, 'roles'),
          _buildSubTile('Role Hierarchy', '/admin/roles', 1,
              isRolesRoute && activeTab == 1, isDark, isDrawer, 'roles'),
          _buildSubTile('Assign Permissions', '/admin/roles', 2,
              isRolesRoute && activeTab == 2, isDark, isDrawer, 'roles'),
          _buildSubTile('Drafted Permissions', '/admin/roles', 3,
              isRolesRoute && activeTab == 3, isDark, isDrawer, 'roles'),
          _buildSubTile('User Overrides', '/admin/roles', 4,
              isRolesRoute && activeTab == 4, isDark, isDrawer, 'roles'),
        ],
      ],
    );
  }

  Widget _buildExpandableAttendanceTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isAttendanceRoute = routePath.startsWith('/admin/attendance') ||
        routePath.startsWith('/attendance');
    final activeTab =
        _resolveActiveTabIndex('/admin/attendance', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.checklist_rounded,
            label: 'Attendance Hub',
            route: '/admin/attendance',
            section: NavSection.academicsLearning,
          ),
          isSelected: isAttendanceRoute && !_isAttendanceExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isAttendanceRoute) {
              _toggleSection('attendance');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('attendance');
              context.go('/admin/attendance?tab=0');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isAttendanceExpanded,
                  isRouteActive: isAttendanceRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('attendance'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isAttendanceExpanded, '/admin/attendance') && showLabels) ...[
          _buildSubTile(
              'Daily Attendance',
              '/admin/attendance',
              0,
              isAttendanceRoute && activeTab == 0,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Staff Attendance',
              '/admin/attendance',
              1,
              isAttendanceRoute && activeTab == 1,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Leave & Permissions',
              '/admin/attendance',
              2,
              isAttendanceRoute && activeTab == 2,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Students Leave',
              '/admin/attendance',
              6,
              isAttendanceRoute && activeTab == 6,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Corrections',
              '/admin/attendance',
              7,
              isAttendanceRoute && activeTab == 7,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Bulk Operations',
              '/admin/attendance',
              3,
              isAttendanceRoute && activeTab == 3,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Attendance Insights',
              '/admin/attendance',
              4,
              isAttendanceRoute && activeTab == 4,
              isDark,
              isDrawer,
              'attendance'),
          _buildSubTile(
              'Settings',
              '/admin/attendance',
              5,
              isAttendanceRoute && activeTab == 5,
              isDark,
              isDrawer,
              'attendance'),
        ],
      ],
    );
  }

  Widget _buildExpandableLiveClassTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isLiveClassRoute = routePath.startsWith('/admin/live-classes') ||
        routePath.startsWith('/live-classes');
    int activeTab =
        _resolveActiveTabIndex('/admin/live-classes', location, currentUrl);
    if (routePath.endsWith('/white-board') ||
        routePath.endsWith('/whiteboard')) {
      activeTab = 2;
    } else if (routePath.endsWith('/recordings')) {
      activeTab = 1;
    } else if (routePath.endsWith('/join')) {
      activeTab = 0;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.video_camera_front_rounded,
            label: 'Live Class Management',
            route: '/admin/live-classes',
            section: NavSection.academicsLearning,
          ),
          isSelected: isLiveClassRoute && !_isLiveClassExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isLiveClassRoute) {
              _toggleSection('live_classes');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('live_classes');
              context.go('/admin/live-classes');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isLiveClassExpanded,
                  isRouteActive: isLiveClassRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('live_classes'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isLiveClassExpanded, '/admin/live-classes') && showLabels) ...[
          _buildSubTile(
              'Join & Conduct',
              '/admin/live-classes',
              0,
              isLiveClassRoute && activeTab == 0,
              isDark,
              isDrawer,
              'live_classes'),
          _buildSubTile(
              'Recordings',
              '/admin/live-classes',
              1,
              isLiveClassRoute && activeTab == 1,
              isDark,
              isDrawer,
              'live_classes'),
          _buildSubTile(
              'White Board',
              '/admin/live-classes',
              2,
              isLiveClassRoute && activeTab == 2,
              isDark,
              isDrawer,
              'live_classes'),
        ],
      ],
    );
  }

  Widget _buildExpandableLmsTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isLmsRoute =
        routePath.startsWith('/admin/lms') || routePath.startsWith('/lms');
    final isStudioRoute = routePath.startsWith('/admin/lms/studio') ||
        routePath.startsWith('/admin/lms/content-') ||
        routePath.startsWith('/admin/lms/question-bank') ||
        routePath.startsWith('/admin/lms/paper-builder') ||
        routePath.startsWith('/admin/lms/assignments') ||
        routePath.startsWith('/admin/lms/enrolments') ||
        routePath.startsWith('/admin/lms/discussions') ||
        routePath.startsWith('/admin/lms/reports');
    final isCatalogActive = isLmsRoute && !isStudioRoute;

    final perm = ref.watch(permissionProvider);
    final canCatalog = !perm.isLoaded || perm.canAccessRoute('/admin/lms');
    final canStudio =
        !perm.isLoaded || perm.canAccessRoute('/admin/lms/studio');
    final defaultRoute =
        (!canCatalog && canStudio) ? '/admin/lms/studio' : '/admin/lms';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: _NavItem(
            icon: Icons.auto_stories_rounded,
            label: 'LMS Management',
            route: defaultRoute,
            section: NavSection.academicsLearning,
          ),
          isSelected: isLmsRoute && !_isLmsExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isLmsRoute) {
              _toggleSection('lms');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('lms');
              context.go(defaultRoute);
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isLmsExpanded,
                  isRouteActive: isLmsRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('lms'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isLmsExpanded, '/admin/lms') && showLabels) ...[
          if (canCatalog)
            _buildSubTileDirect(
              'Course Catalog',
              '/admin/lms',
              isCatalogActive,
              isDark,
              isDrawer,
              'lms',
              '/admin/lms',
            ),
          if (canStudio)
            _buildSubTileDirect(
              'Content Studio',
              '/admin/lms/studio',
              isStudioRoute,
              isDark,
              isDrawer,
              'lms',
              '/admin/lms',
            ),
        ],
      ],
    );
  }

  Widget _buildExpandableExamsTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isExamsRoute =
        routePath.startsWith('/admin/exams') || routePath.startsWith('/exams');

    final isQuestionBank = routePath.contains('/question-bank');
    final isPaperBuilder = routePath.contains('/paper-builder');
    final isScheduled = isExamsRoute && !isQuestionBank && !isPaperBuilder;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.quiz_outlined,
            label: 'Exams Management',
            route: '/admin/exams',
            section: NavSection.academicsLearning,
          ),
          isSelected: isExamsRoute && !_isExamsExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isExamsRoute) {
              _toggleSection('exams');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('exams');
              context.go('/admin/exams');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isExamsExpanded,
                  isRouteActive: isExamsRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('exams'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isExamsExpanded, '/admin/exams') && showLabels) ...[
          _buildSubTileDirect('Scheduled Exams', '/admin/exams', isScheduled,
              isDark, isDrawer, 'exams'),
          _buildSubTileDirect('Question Bank', '/admin/exams/question-bank',
              isQuestionBank, isDark, isDrawer, 'exams'),
          _buildSubTileDirect('Paper Builder', '/admin/exams/paper-builder',
              isPaperBuilder, isDark, isDrawer, 'exams'),
        ],
      ],
    );
  }

  Widget _buildExpandableResultsAssessmentTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isRaRoute = routePath.startsWith('/admin/results-assessment') ||
        routePath.startsWith('/results-assessment');

    int activeTab = 0;
    if (isRaRoute) {
      activeTab =
          ref.watch(resultsAssessmentProvider.select((s) => s.activeTab));
    } else {
      try {
        final uri = Uri.parse(location);
        final q = uri.queryParameters['tab'];
        if (q != null) activeTab = int.tryParse(q) ?? 0;
      } catch (_) {}
    }

    const raTabs = [
      'Evaluation',
      'Gradebook',
      'Moderation & Approval',
      'Results & Reports',
      'Publish Results',
      'Revaluation / Appeal',
      'Analysis & Insights',
      'Settings',
      'Reports & Templates',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.fact_check_rounded,
            label: 'Results & Assessment',
            route: '/admin/results-assessment',
            section: NavSection.academicsLearning,
          ),
          isSelected: isRaRoute && !_isResultsAssessmentExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isRaRoute) {
              _toggleSection('results_assessment');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('results_assessment');
              context.go('/admin/results-assessment?tab=0');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isResultsAssessmentExpanded,
                  isRouteActive: isRaRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('results_assessment'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isResultsAssessmentExpanded, '/admin/results-assessment') && showLabels)
          for (int i = 0; i < raTabs.length; i++)
            _buildRaSubTile(
              raTabs[i],
              '/admin/results-assessment',
              i,
              isRaRoute && activeTab == i,
              isDark,
              isDrawer,
              isRaRoute,
            ),
      ],
    );
  }

  Widget _buildRaSubTile(String label, String baseRoute, int tabIndex,
      bool isSelected, bool isDark, bool isDrawer, bool isAlreadyOnRoute) {
    final primaryColor = Theme.of(context).primaryColor;
    return Container(
      margin: const EdgeInsets.only(left: 20, bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (isDrawer) Navigator.of(context).pop();
            setState(() => _expandOnlySection('results_assessment'));
            if (isAlreadyOnRoute) {
              ref.read(resultsAssessmentProvider.notifier).setTab(tabIndex);
            }
            context.go('$baseRoute?tab=$tabIndex');
          },
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark
                      ? primaryColor.withValues(alpha: 0.15)
                      : primaryColor.withValues(alpha: 0.1))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected
                        ? primaryColor
                        : (isDark
                            ? const Color(0xFF64748B)
                            : const Color(0xFF94A3B8)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? primaryColor
                          : (isDark
                              ? const Color(0xFFCBD5E1)
                              : const Color(0xFF475569)),
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w500,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandableLeaderboardXpTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isXpRoute = routePath.startsWith('/admin/leaderboard-xp') ||
        routePath.startsWith('/leaderboard-xp');

    int activeTab = 0;
    if (isXpRoute) {
      activeTab = ref.watch(leaderboardXpProvider.select((s) => s.activeTab));
    } else {
      try {
        final uri = Uri.parse(location);
        final q = uri.queryParameters['tab'];
        if (q != null) activeTab = parseXpTabIndex(q);
      } catch (_) {}
    }

    const xpTabs = [
      'Overview',
      'Leaderboard',
      'Competitions',
      'Goals & OKRs',
      'Achievements',
      'Rewards',
      'Analytics',
      'Settings',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.emoji_events_rounded,
            label: 'Leaderboard & XP',
            route: '/admin/leaderboard-xp',
            section: NavSection.academicsLearning,
          ),
          isSelected: isXpRoute && !_isLeaderboardXpExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isXpRoute) {
              _toggleSection('leaderboard_xp');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('leaderboard_xp');
              context.go('/admin/leaderboard-xp?tab=0');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isLeaderboardXpExpanded,
                  isRouteActive: isXpRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('leaderboard_xp'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isLeaderboardXpExpanded, '/admin/leaderboard-xp') && showLabels)
          for (int i = 0; i < xpTabs.length; i++)
            _buildXpSubTile(
              xpTabs[i],
              '/admin/leaderboard-xp',
              i,
              isXpRoute && activeTab == i,
              isDark,
              isDrawer,
              isXpRoute,
            ),
      ],
    );
  }

  Widget _buildXpSubTile(String label, String baseRoute, int tabIndex,
      bool isSelected, bool isDark, bool isDrawer, bool isAlreadyOnRoute) {
    final primaryColor = Theme.of(context).primaryColor;
    return Container(
      margin: const EdgeInsets.only(left: 20, bottom: 2),
      child: ShamiitRouteLink(
        route: '$baseRoute?tab=$tabIndex',
        onTapOverride: () {
          if (isDrawer) Navigator.of(context).pop();
          setState(() => _expandOnlySection('leaderboard_xp'));
          if (isAlreadyOnRoute) {
            final uid = ref.read(authProvider).userData?['id']?.toString();
            ref
                .read(leaderboardXpProvider.notifier)
                .setTab(tabIndex, userId: uid);
          }
          context.go('$baseRoute?tab=$tabIndex');
          if (kIsWeb) {
            Future.microtask(() {
              syncAdminTabUrl(baseRoute, tabIndex);
            });
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark
                      ? primaryColor.withValues(alpha: 0.15)
                      : primaryColor.withValues(alpha: 0.1))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected
                        ? primaryColor
                        : (isDark
                            ? const Color(0xFF64748B)
                            : const Color(0xFFCBD5E1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? primaryColor
                          : (isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B)),
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 11.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
    );
  }

  Widget _buildSubTileDirect(String label, String directRoute, bool isSelected,
      bool isDark, bool isDrawer,
      [String? sectionKey, String? baseRouteFilter]) {
    if (baseRouteFilter != null && !_shouldShowSubTile(baseRouteFilter, label)) {
      return const SizedBox.shrink();
    }
    final perm = ref.watch(permissionProvider);
    if (perm.isLoaded && !perm.canAccessRoute(directRoute)) {
      return const SizedBox.shrink();
    }
    final primaryColor = Theme.of(context).primaryColor;
    return Container(
      margin: const EdgeInsets.only(left: 20, bottom: 2),
      child: ShamiitRouteLink(
        route: directRoute,
        onTapOverride: () {
          if (isDrawer) Navigator.of(context).pop();
          if (sectionKey != null) {
            setState(() => _expandOnlySection(sectionKey));
          }
          context.go(directRoute);
          setState(() {});
        },
        child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark
                      ? primaryColor.withValues(alpha: 0.15)
                      : primaryColor.withValues(alpha: 0.1))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected
                        ? primaryColor
                        : (isDark
                            ? const Color(0xFF64748B)
                            : const Color(0xFFCBD5E1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? primaryColor
                          : (isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B)),
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 11.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
        ),
      ),
    );
  }

  Widget _buildExpandableCampusTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isCampusRoute = routePath.startsWith('/admin/campus') ||
        routePath.startsWith('/campus');

    const campusRoutes = [
      '/admin/campus/buildings-rooms',
      '/admin/campus/facilities',
      '/admin/campus/space-booking',
      '/admin/campus/maintenance',
      '/admin/campus/safety-compliance',
      '/admin/campus/device-management',
      '/admin/campus/utilities-services',
      '/admin/campus/reports',
    ];
    const campusLabels = [
      'Buildings & Rooms',
      'Facilities',
      'Space Booking',
      'Maintenance',
      'Safety & Compliance',
      'Device Management & Control',
      'Utilities & Services',
      'Reports',
    ];

    int activeTab = -1;
    for (int i = 0; i < campusRoutes.length; i++) {
      if (routePath.contains(campusRoutes[i])) {
        activeTab = i;
        break;
      }
    }
    if (activeTab == -1) {
      activeTab =
          _resolveActiveTabIndex('/admin/campus', location, currentUrl);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.domain_rounded,
            label: 'Campus Management',
            route: '/admin/campus',
            section: NavSection.campusOperations,
          ),
          isSelected: isCampusRoute && !_isCampusExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isCampusRoute) {
              _toggleSection('campus');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('campus');
              context.go('/admin/campus/buildings-rooms');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isCampusExpanded,
                  isRouteActive: isCampusRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('campus'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isCampusExpanded, '/admin/campus') && showLabels) ...[
          for (int i = 0; i < campusRoutes.length; i++)
            _buildSubTileDirect(
              campusLabels[i],
              campusRoutes[i],
              isCampusRoute && activeTab == i,
              isDark,
              isDrawer,
              'campus',
            ),
        ],
      ],
    );
  }

  Widget _buildExpandableInventoryTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isInventoryRoute = routePath.startsWith('/admin/inventory') ||
        routePath.startsWith('/inventory');
    final activeTab =
        _resolveActiveTabIndex('/admin/inventory', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.inventory_2_rounded,
            label: 'Inventory Management',
            route: '/admin/inventory',
            section: NavSection.campusOperations,
          ),
          isSelected: isInventoryRoute && !_isInventoryExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isInventoryRoute) {
              _toggleSection('inventory');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('inventory');
              context.go('/admin/inventory');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isInventoryExpanded,
                  isRouteActive: isInventoryRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('inventory'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isInventoryExpanded, '/admin/inventory') && showLabels) ...[
          _buildSubTile(
              'Stock Overview',
              '/admin/inventory',
              0,
              isInventoryRoute && activeTab == 0,
              isDark,
              isDrawer,
              'inventory'),
          _buildSubTile(
              'Recent Transactions',
              '/admin/inventory',
              1,
              isInventoryRoute && activeTab == 1,
              isDark,
              isDrawer,
              'inventory'),
          _buildSubTile(
              'Purchase Orders',
              '/admin/inventory',
              2,
              isInventoryRoute && activeTab == 2,
              isDark,
              isDrawer,
              'inventory'),
          _buildSubTile(
              'Sales Orders',
              '/admin/inventory',
              3,
              isInventoryRoute && activeTab == 3,
              isDark,
              isDrawer,
              'inventory'),
        ],
      ],
    );
  }

  Widget _buildExpandableVisitorsTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isVisitorsRoute = routePath.startsWith('/admin/visitors') ||
        routePath.startsWith('/visitors');
    final activeTab =
        _resolveActiveTabIndex('/admin/visitors', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.person_pin_circle_outlined,
            label: 'Visitors Management',
            route: '/admin/visitors',
            section: NavSection.campusOperations,
          ),
          isSelected: isVisitorsRoute && !_isVisitorsExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isVisitorsRoute) {
              _toggleSection('visitors');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('visitors');
              context.go('/admin/visitors');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isVisitorsExpanded,
                  isRouteActive: isVisitorsRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('visitors'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isVisitorsExpanded, '/admin/visitors') && showLabels) ...[
          _buildSubTile('All Visitors', '/admin/visitors', 0,
              isVisitorsRoute && activeTab == 0, isDark, isDrawer, 'visitors'),
          _buildSubTile('Scheduled Visitors', '/admin/visitors', 1,
              isVisitorsRoute && activeTab == 1, isDark, isDrawer, 'visitors'),
          _buildSubTile('Blacklisted Visitors', '/admin/visitors', 2,
              isVisitorsRoute && activeTab == 2, isDark, isDrawer, 'visitors'),
        ],
      ],
    );
  }

  Widget _buildExpandableAnnouncementsTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isAnnouncementsRoute = routePath.startsWith('/admin/announcements') ||
        routePath.startsWith('/admin/notices') ||
        routePath.startsWith('/notices');
    final activeTab =
        _resolveActiveTabIndex('/admin/announcements', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.campaign_outlined,
            label: 'Announcements',
            route: '/admin/announcements',
            section: NavSection.commsWebsite,
          ),
          isSelected: isAnnouncementsRoute && !_isAnnouncementsExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isAnnouncementsRoute) {
              _toggleSection('announcements');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('announcements');
              context.go('/admin/announcements');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isAnnouncementsExpanded,
                  isRouteActive: isAnnouncementsRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('announcements'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isAnnouncementsExpanded, '/admin/announcements') && showLabels) ...[
          _buildSubTile(
              'All Notices',
              '/admin/announcements',
              0,
              isAnnouncementsRoute && activeTab == 0,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'My Notices',
              '/admin/announcements',
              1,
              isAnnouncementsRoute && activeTab == 1,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Institute Notices',
              '/admin/announcements',
              2,
              isAnnouncementsRoute && activeTab == 2,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Department Notices',
              '/admin/announcements',
              3,
              isAnnouncementsRoute && activeTab == 3,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Drafts',
              '/admin/announcements',
              4,
              isAnnouncementsRoute && activeTab == 4,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Scheduled',
              '/admin/announcements',
              5,
              isAnnouncementsRoute && activeTab == 5,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Pending Approval',
              '/admin/announcements',
              6,
              isAnnouncementsRoute && activeTab == 6,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Expired',
              '/admin/announcements',
              7,
              isAnnouncementsRoute && activeTab == 7,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Archived',
              '/admin/announcements',
              8,
              isAnnouncementsRoute && activeTab == 8,
              isDark,
              isDrawer,
              'announcements'),
          _buildSubTile(
              'Message Queue',
              '/admin/announcements',
              9,
              isAnnouncementsRoute && activeTab == 9,
              isDark,
              isDrawer,
              'announcements',
              'New'),
        ],
      ],
    );
  }

  Widget _buildExpandableLiveChatTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isLiveChatRoute = routePath.startsWith('/admin/live-chat');
    final activeTab =
        _resolveActiveTabIndex('/admin/live-chat', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.forum_outlined,
            label: 'Live Chat & AI Support',
            route: '/admin/live-chat',
            section: NavSection.commsWebsite,
          ),
          isSelected: isLiveChatRoute && !_isLiveChatExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isLiveChatRoute) {
              _toggleSection('live_chat');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('live_chat');
              context.go('/admin/live-chat');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isLiveChatExpanded,
                  isRouteActive: isLiveChatRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('live_chat'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isLiveChatExpanded, '/admin/live-chat') && showLabels) ...[
          _buildSubTile('Conversations', '/admin/live-chat', 0,
              isLiveChatRoute && activeTab == 0, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Visitors', '/admin/live-chat', 1,
              isLiveChatRoute && activeTab == 1, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Chatbot (AI) Settings', '/admin/live-chat', 2,
              isLiveChatRoute && activeTab == 2, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Agents & Teams', '/admin/live-chat', 3,
              isLiveChatRoute && activeTab == 3, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Automation', '/admin/live-chat', 4,
              isLiveChatRoute && activeTab == 4, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Reports & Analytics', '/admin/live-chat', 5,
              isLiveChatRoute && activeTab == 5, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Widget & Setup', '/admin/live-chat', 6,
              isLiveChatRoute && activeTab == 6, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Auto Assignment', '/admin/live-chat', 7,
              isLiveChatRoute && activeTab == 7, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Canned Responses', '/admin/live-chat', 8,
              isLiveChatRoute && activeTab == 8, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Knowledge Base', '/admin/live-chat', 9,
              isLiveChatRoute && activeTab == 9, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Settings', '/admin/live-chat', 10,
              isLiveChatRoute && activeTab == 10, isDark, isDrawer, 'live_chat'),
          _buildSubTile('Audit Log', '/admin/live-chat', 11,
              isLiveChatRoute && activeTab == 11, isDark, isDrawer, 'live_chat'),
        ],
      ],
    );
  }

  Widget _buildExpandableContactManagementTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isContactRoute = routePath.startsWith('/admin/contact-queries');
    final activeTab =
        _resolveActiveTabIndex('/admin/contact-queries', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.contact_mail_outlined,
            label: 'Contact Management',
            route: '/admin/contact-queries',
            section: NavSection.commsWebsite,
          ),
          isSelected: isContactRoute && !_isContactManagementExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isContactRoute) {
              _toggleSection('contact_management');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('contact_management');
              context.go('/admin/contact-queries');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isContactManagementExpanded,
                  isRouteActive: isContactRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('contact_management'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isContactManagementExpanded, '/admin/contact-queries') && showLabels) ...[
          _buildSubTile('Contact Inbox', '/admin/contact-queries', 0,
              isContactRoute && activeTab == 0, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Departments & Subjects', '/admin/contact-queries', 1,
              isContactRoute && activeTab == 1, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Contact Channels', '/admin/contact-queries', 2,
              isContactRoute && activeTab == 2, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Office Locations', '/admin/contact-queries', 3,
              isContactRoute && activeTab == 3, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Auto Replies', '/admin/contact-queries', 4,
              isContactRoute && activeTab == 4, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Help Center & Preview', '/admin/contact-queries', 5,
              isContactRoute && activeTab == 5, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Settings', '/admin/contact-queries', 6,
              isContactRoute && activeTab == 6, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Reports & Analytics', '/admin/contact-queries', 7,
              isContactRoute && activeTab == 7, isDark, isDrawer, 'contact_management'),
          _buildSubTile('Audit Log', '/admin/contact-queries', 8,
              isContactRoute && activeTab == 8, isDark, isDrawer, 'contact_management'),
        ],
      ],
    );
  }

  Widget _buildExpandableSystemConfigTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    final routePath = Uri.tryParse(location)?.path ?? location.split('?').first;
    final isSystemConfigRoute = routePath.startsWith('/admin/config');
    final activeTab =
        _resolveActiveTabIndex('/admin/config', location, currentUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.settings_outlined,
            label: 'System Config',
            route: '/admin/config',
            section: NavSection.systemDeveloper,
          ),
          isSelected: isSystemConfigRoute && !_isSystemConfigExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isSystemConfigRoute) {
              _toggleSection('config');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('config');
              context.go('/admin/config');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isSystemConfigExpanded,
                  isRouteActive: isSystemConfigRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('config'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isSystemConfigExpanded, '/admin/config') && showLabels) ...[
          _buildSubTile(
              'General Settings',
              '/admin/config',
              0,
              isSystemConfigRoute && activeTab == 0,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Security',
              '/admin/config',
              1,
              isSystemConfigRoute && activeTab == 1,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Email & SMS',
              '/admin/config',
              2,
              isSystemConfigRoute && activeTab == 2,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Payments',
              '/admin/config',
              3,
              isSystemConfigRoute && activeTab == 3,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Integrations',
              '/admin/config',
              4,
              isSystemConfigRoute && activeTab == 4,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Backup & Restore',
              '/admin/config',
              5,
              isSystemConfigRoute && activeTab == 5,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Advanced',
              '/admin/config',
              6,
              isSystemConfigRoute && activeTab == 6,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Login Page',
              '/admin/config',
              7,
              isSystemConfigRoute && activeTab == 7,
              isDark,
              isDrawer,
              'config'),
          _buildSubTile(
              'Footer Settings',
              '/admin/config',
              8,
              isSystemConfigRoute && activeTab == 8,
              isDark,
              isDrawer,
              'config'),
        ],
      ],
    );
  }

  Widget _buildExpandableWebsiteCmsTile(
      bool isDark, bool showLabels, String location, bool isDrawer) {
    final currentUrl = kIsWeb ? getAdminWindowHref(location) : location;
    var cleanPath = Uri.tryParse(location)?.path ?? location;
    if ((cleanPath.isEmpty || cleanPath == '/') && kIsWeb) {
      final webPath = Uri.tryParse(currentUrl)?.path;
      if (webPath != null && webPath.isNotEmpty) cleanPath = webPath;
    }
    final isWebsiteCmsRoute = cleanPath.startsWith('/admin/website');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSidebarTile(
          item: const _NavItem(
            icon: Icons.public_rounded,
            label: 'Website CMS',
            route: '/admin/website',
            section: NavSection.commsWebsite,
          ),
          isSelected: isWebsiteCmsRoute && !_isWebsiteCmsExpanded,
          isDark: isDark,
          showLabels: showLabels,
          onTap: () {
            if (isWebsiteCmsRoute) {
              _toggleSection('website');
            } else {
              if (isDrawer) Navigator.of(context).pop();
              _expandOnlySection('website');
              context.go('/admin/website');
            }
          },
          trailing: showLabels
              ? _buildChevronTrailing(
                  isExpanded: _isWebsiteCmsExpanded,
                  isRouteActive: isWebsiteCmsRoute,
                  isDark: isDark,
                  onToggle: () => _toggleSection('website'),
                )
              : null,
        ),
        if (_isExpandedOrMatched(_isWebsiteCmsExpanded, '/admin/website') && showLabels) ...[
          _buildWebsiteCmsSubTile('CMS Dashboard', Icons.dashboard_outlined, '/admin/website', cleanPath == '/admin/website', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Pages', Icons.description_outlined, '/admin/website/pages', cleanPath == '/admin/website/pages', isDark, isDrawer),
          _buildWebsiteCmsSubTile(
            'Page Builder',
            Icons.view_quilt_outlined,
            '/admin/website/builder',
            cleanPath.startsWith('/admin/website/builder') || cleanPath.endsWith('/edit'),
            isDark,
            isDrawer,
          ),
          _buildWebsiteCmsSubTile('Content Management', Icons.article_outlined, '/admin/website/content', cleanPath.startsWith('/admin/website/content'), isDark, isDrawer),
          Padding(
            padding: const EdgeInsets.only(left: 24, top: 6, bottom: 2),
            child: Text(
              'NEWS & EVENTS CMS',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.7,
                color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
              ),
            ),
          ),
          _buildWebsiteCmsSubTile('Announcements', Icons.campaign_outlined, '/admin/website/news-events/announcements', cleanPath == '/admin/website/news-events/announcements', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Announcement Categories', Icons.category_outlined, '/admin/website/news-events/announcement-categories', cleanPath == '/admin/website/news-events/announcement-categories', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Announcement Details', Icons.article_outlined, '/admin/website/news-events/announcement-details', cleanPath == '/admin/website/news-events/announcement-details', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Achievements', Icons.emoji_events_outlined, '/admin/website/news-events/achievements', cleanPath == '/admin/website/news-events/achievements', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Achievement Categories', Icons.bookmarks_outlined, '/admin/website/news-events/achievement-categories', cleanPath == '/admin/website/news-events/achievement-categories', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Achievement Levels', Icons.workspace_premium_outlined, '/admin/website/news-events/achievement-levels', cleanPath == '/admin/website/news-events/achievement-levels', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Achievement Gallery', Icons.photo_library_outlined, '/admin/website/news-events/achievement-gallery', cleanPath == '/admin/website/news-events/achievement-gallery', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Achievement & Birthday Settings', Icons.tune_rounded, '/admin/website/news-events/achievement-settings', cleanPath == '/admin/website/news-events/achievement-settings', isDark, isDrawer),
          _buildWebsiteCmsSubTile('Media Library', Icons.photo_library_outlined, '/admin/website/media', cleanPath.startsWith('/admin/website/media'), isDark, isDrawer),
          _buildWebsiteCmsSubTile('Navigation & Menus', Icons.menu_open_rounded, '/admin/website/navigation', cleanPath.startsWith('/admin/website/navigation'), isDark, isDrawer),
          _buildWebsiteCmsSubTile('Theme & Branding', Icons.palette_outlined, '/admin/website/theme', cleanPath.startsWith('/admin/website/theme'), isDark, isDrawer),
          _buildWebsiteCmsSubTile('Forms & Enquiries', Icons.dynamic_form_outlined, '/admin/website/forms', cleanPath.startsWith('/admin/website/forms'), isDark, isDrawer),
          _buildWebsiteCmsSubTile('SEO & Analytics', Icons.analytics_outlined, '/admin/website/seo', cleanPath.startsWith('/admin/website/seo'), isDark, isDrawer),
          _buildWebsiteCmsSubTile('Settings', Icons.settings_outlined, '/admin/website/settings', cleanPath.startsWith('/admin/website/settings'), isDark, isDrawer),
        ],
      ],
    );
  }

  Widget _buildWebsiteCmsSubTile(
      String label, IconData icon, String route, bool isSelected, bool isDark, bool isDrawer) {
    if (!_shouldShowSubTile('/admin/website', label)) {
      return const SizedBox.shrink();
    }
    final perm = ref.watch(permissionProvider);
    if (perm.isLoaded && !perm.canViewTabByRouteAndLabel('/admin/website', label)) {
      return const SizedBox.shrink();
    }
    final primaryColor = Theme.of(context).primaryColor;
    return Container(
      margin: const EdgeInsets.only(left: 14, bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (isDrawer) Navigator.of(context).pop();
            setState(() => _expandOnlySection('website'));
            context.go(route);
            if (kIsWeb) {
              Future.microtask(() {
                dispatchAdminTabChanged();
              });
            }
            setState(() {});
          },
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark ? primaryColor.withValues(alpha: 0.16) : primaryColor.withValues(alpha: 0.1))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 14.5,
                  color: isSelected
                      ? primaryColor
                      : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? primaryColor
                          : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 11.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHrRouteSubTile(
      String label, String route, bool isSelected, bool isDark, bool isDrawer) {
    if (!_shouldShowSubTile('/admin/hr/overview', label)) {
      return const SizedBox.shrink();
    }
    final perm = ref.watch(permissionProvider);
    if (perm.isLoaded && !perm.canAccessRoute(route)) {
      return const SizedBox.shrink();
    }
    final primaryColor = Theme.of(context).primaryColor;
    return Container(
      margin: const EdgeInsets.only(left: 20, bottom: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (isDrawer) Navigator.of(context).pop();
            setState(() => _expandOnlySection('hr'));
            context.go(route);
            if (kIsWeb) {
              Future.microtask(() {
                dispatchAdminTabChanged();
              });
            }
            setState(() {});
          },
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark
                      ? primaryColor.withValues(alpha: 0.15)
                      : primaryColor.withValues(alpha: 0.1))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected
                        ? primaryColor
                        : (isDark
                            ? const Color(0xFF64748B)
                            : const Color(0xFFCBD5E1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? primaryColor
                          : (isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B)),
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 11.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubTile(String label, String baseRoute, int tabIndex,
      bool isSelected, bool isDark, bool isDrawer,
      [String? sectionKey, String? badge]) {
    if (!_shouldShowSubTile(baseRoute, label)) {
      return const SizedBox.shrink();
    }
    final perm = ref.watch(permissionProvider);
    if (perm.isLoaded && !perm.canViewTabByRouteAndLabel(baseRoute, label)) {
      return const SizedBox.shrink();
    }
    final primaryColor = Theme.of(context).primaryColor;
    return Container(
      margin: const EdgeInsets.only(left: 20, bottom: 2),
      child: ShamiitRouteLink(
        route: '$baseRoute?tab=$tabIndex',
        onTapOverride: () {
          if (isDrawer) Navigator.of(context).pop();
          if (sectionKey != null) {
            setState(() => _expandOnlySection(sectionKey));
          }
          syncAdminTabUrl(baseRoute, tabIndex);
          context.go('$baseRoute?tab=$tabIndex');
          setState(() {});
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark
                      ? primaryColor.withValues(alpha: 0.15)
                      : primaryColor.withValues(alpha: 0.1))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected
                        ? primaryColor
                        : (isDark
                            ? const Color(0xFF64748B)
                            : const Color(0xFFCBD5E1)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isSelected
                          ? primaryColor
                          : (isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B)),
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 11.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                if (badge != null && badge.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
    );
  }
}

// 9 Enterprise Domains
enum NavSection {
  workspaceCommand,
  academicsLearning,
  campusOperations,
  transportFleet,
  financePayroll,
  peopleAccess,
  commsWebsite,
  systemDeveloper,
  account,
}

class _AdminSidebarTile extends StatefulWidget {
  final _NavItem item;
  final String sectionTitle;
  final bool isSelected;
  final bool isDark;
  final bool showLabels;
  final bool isPinned;
  final VoidCallback onTogglePin;
  final VoidCallback onTap;
  final Widget? trailing;

  const _AdminSidebarTile({
    required this.item,
    required this.sectionTitle,
    required this.isSelected,
    required this.isDark,
    required this.showLabels,
    required this.isPinned,
    required this.onTogglePin,
    required this.onTap,
    this.trailing,
  });

  @override
  State<_AdminSidebarTile> createState() => _AdminSidebarTileState();
}

class _AdminSidebarTileState extends State<_AdminSidebarTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).primaryColor;
    final isSelected = widget.isSelected;
    final isDark = widget.isDark;
    if (!widget.showLabels) {
      return Tooltip(
        message: '${widget.sectionTitle} → ${widget.item.label}',
        preferBelow: false,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          alignment: Alignment.center,
          child: ShamiitRouteLink(
            route: widget.item.route,
            onTapOverride: widget.onTap,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: isSelected
                    ? LinearGradient(
                        colors: [
                          primaryColor.withValues(alpha: isDark ? 0.25 : 0.14),
                          primaryColor.withValues(alpha: isDark ? 0.12 : 0.06),
                        ],
                      )
                    : null,
                borderRadius: BorderRadius.circular(10),
                border: isSelected
                    ? Border.all(color: primaryColor.withValues(alpha: 0.4))
                    : null,
              ),
              child: Icon(
                widget.item.icon,
                color: isSelected
                    ? primaryColor
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
                size: 20,
              ),
            ),
          ),
        ),
      );
    }

    final showPin = widget.showLabels;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        type: MaterialType.transparency,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        margin: const EdgeInsets.only(bottom: 3),
        decoration: BoxDecoration(
          gradient: isSelected
              ? LinearGradient(
                  colors: [
                    primaryColor.withValues(alpha: isDark ? 0.25 : 0.13),
                    primaryColor.withValues(alpha: isDark ? 0.12 : 0.05),
                  ],
                )
              : null,
          color: !isSelected && _hovered
              ? (isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC))
              : null,
          borderRadius: BorderRadius.circular(10),
          border: isSelected
              ? Border.all(color: primaryColor.withValues(alpha: 0.4))
              : (_hovered
                  ? Border.all(
                      color: isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFE2E8F0),
                    )
                  : null),
        ),
        child: Row(
          children: [
            Expanded(
              child: ShamiitRouteLink(
                route: widget.item.route,
                onTapOverride: widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 8.0, horizontal: 10),
                  child: Row(
                    children: [
                      if (isSelected)
                        Container(
                          width: 3,
                          height: 16,
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: primaryColor,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      Icon(
                        widget.item.icon,
                        color: isSelected
                            ? primaryColor
                            : (_hovered
                                ? (isDark ? Colors.white : const Color(0xFF1E293B))
                                : (isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B))),
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.item.label,
                          style: GoogleFonts.dmSans(
                            color: isSelected
                                ? (isDark
                                    ? Colors.white
                                    : Color.lerp(primaryColor, Colors.black, 0.35))
                                : (isDark
                                    ? const Color(0xFFCBD5E1)
                                    : const Color(0xFF334155)),
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            fontSize: 12.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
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
                        horizontal: 5, vertical: 5),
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
            if (widget.trailing != null)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: widget.trailing!,
              ),
          ],
        ),
      ),
    ),
    );
  }
}

class _NavItem {
  final IconData icon;
  final String label;
  final String route;
  final NavSection section;
  const _NavItem({
    required this.icon,
    required this.label,
    required this.route,
    required this.section,
  });
}
