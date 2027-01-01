import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'partner_search_catalog.dart';
import 'platform_providers.dart';


class _PlatformSubNavItem {
  final String label;
  final String route;
  final String? permission;

  const _PlatformSubNavItem({
    required this.label,
    required this.route,
    this.permission,
  });
}

class _PlatformNavItem {
  final String label;
  final String route;
  final IconData icon;
  final String section;
  final String? permission;
  final String keywords;
  final List<_PlatformSubNavItem> children;

  const _PlatformNavItem({
    required this.label,
    required this.route,
    required this.icon,
    required this.section,
    this.permission,
    this.keywords = '',
    this.children = const [],
  });
}

class PlatformShellScreen extends ConsumerStatefulWidget {
  final Widget child;
  const PlatformShellScreen({super.key, required this.child});

  @override
  ConsumerState<PlatformShellScreen> createState() => _PlatformShellScreenState();
}

class _PlatformShellScreenState extends ConsumerState<PlatformShellScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _collapsed = false;
  bool _globalSearchOpen = false;
  String _search = '';
  int _unreadAlertsCount = 0;
  List<TopBarAlertItem> _recentAlerts = const [];
  final Set<String> _expandedGroups = {};
  final Set<String> _manuallyCollapsedGroups = {};
  final Set<String> _collapsedSections = {};
  final List<String> _pinnedRoutes = [];
  StreamSubscription? _tabChangeSub;
  StreamSubscription? _ctrlKSub;
  StreamSubscription<TabSyncEvent>? _tabSyncSub;
  StreamSubscription<Map<String, dynamic>>? _realtimeNotifSub;
  StreamSubscription<bool>? _visibilitySub;
  DateTime _lastAlertsFetchAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _alertsTimer;
  String? _lastPlatformRoute;
  String? _lastFullUri;

  static const String _pinnedPrefsKey = 'edu_partners_sidebar_pinned_routes_v1';
  static const String _collapsedSecPrefsKey = 'edu_partners_sidebar_collapsed_sections_v1';

  static const Map<String, IconData> _sectionIcons = {
    'PINNED': Icons.push_pin_rounded,
    'COMMAND CENTER': Icons.space_dashboard_rounded,
    'TENANTS & MODULES': Icons.domain_add_rounded,
    'REVENUE & BILLING': Icons.receipt_long_rounded,
    'SUPPORT & COMMS': Icons.support_agent_rounded,
    'GOVERNANCE & SECURITY': Icons.shield_rounded,
    'INFRASTRUCTURE & CONFIG': Icons.dns_rounded,
    'ACCOUNT': Icons.manage_accounts_rounded,
  };

  static const List<_PlatformNavItem> _items = [
    // 1. COMMAND CENTER
    _PlatformNavItem(
      label: 'Platform Dashboard',
      route: '/platform/dashboard',
      icon: Icons.space_dashboard_rounded,
      section: 'COMMAND CENTER',
      permission: 'platform.dashboard.screen.main.view',
      keywords: 'overview kpi home summary metrics',
    ),
    _PlatformNavItem(
      label: 'My Approvals',
      route: '/platform/approvals',
      icon: Icons.approval_rounded,
      section: 'COMMAND CENTER',
      permission: 'platform.approvals.screen.main.view',
      keywords: 'approvals pending review modules support sessions dpdp leave vouchers notices',
    ),
    _PlatformNavItem(
      label: 'AI Intelligence Chat',
      route: '/platform/ai-chat',
      icon: Icons.smart_toy_rounded,
      section: 'COMMAND CENTER',
      permission: 'platform.ai.screen.main.view',
      keywords: 'assistant copilot insights ai prompt',
    ),
    _PlatformNavItem(
      label: 'Work Management',
      route: '/platform/work/board',
      icon: Icons.view_kanban_rounded,
      section: 'COMMAND CENTER',
      permission: 'platform.work.screen.main.view',
      keywords: 'tasks jira sprint board kanban issues xp',
      children: [
        _PlatformSubNavItem(label: 'Board', route: '/platform/work/board', permission: 'platform.work.screen.main.tab.board.view'),
        _PlatformSubNavItem(label: 'List', route: '/platform/work/list', permission: 'platform.work.screen.main.tab.list.view'),
        _PlatformSubNavItem(label: 'Backlog', route: '/platform/work/backlog', permission: 'platform.work.screen.main.tab.backlog.view'),
        _PlatformSubNavItem(label: 'Sprints', route: '/platform/work/sprints', permission: 'platform.work.screen.main.tab.sprints.view'),
        _PlatformSubNavItem(label: 'Team', route: '/platform/work/team', permission: 'platform.work.screen.main.tab.team.view'),
      ],
    ),
    _PlatformNavItem(
      label: 'Operations Calendar',
      route: '/platform/calendar',
      icon: Icons.calendar_month_rounded,
      section: 'COMMAND CENTER',
      permission: 'platform.calendar.screen.main.view',
      keywords: 'events schedule reminders dates',
    ),
    _PlatformNavItem(
      label: 'Team Messages',
      route: '/platform/messages',
      icon: Icons.chat_bubble_outline_rounded,
      section: 'COMMAND CENTER',
      permission: 'platform.messages.screen.main.view',
      keywords: 'chat direct messaging inbox',
    ),

    // 2. TENANTS & MODULES
    _PlatformNavItem(
      label: 'Institute Directory',
      route: '/platform/institutes',
      icon: Icons.apartment_rounded,
      section: 'TENANTS & MODULES',
      permission: 'platform.institutes.screen.main.view',
      keywords: 'institutions tenants institutes 360 directory',
    ),
    _PlatformNavItem(
      label: 'Register Institute',
      route: '/platform/institutes/register',
      icon: Icons.add_business_rounded,
      section: 'TENANTS & MODULES',
      permission: 'platform.institutes.screen.register.view',
      keywords: 'onboard provision new institute invite',
    ),
    _PlatformNavItem(
      label: 'Custom Domains',
      route: '/platform/domains',
      icon: Icons.language_rounded,
      section: 'TENANTS & MODULES',
      permission: 'platform.domains.screen.main.view',
      keywords: 'domain dns cname https ssl white label website',
    ),
    _PlatformNavItem(
      label: 'Module Management',
      route: '/platform/modules?tab=0',
      icon: Icons.extension_rounded,
      section: 'TENANTS & MODULES',
      permission: 'platform.modules.screen.main.view',
      keywords: 'features plugins entitlements categories requests',
      children: [
        _PlatformSubNavItem(label: 'All Modules', route: '/platform/modules?tab=0', permission: 'platform.modules.screen.main.tab.all_modules.view'),
        _PlatformSubNavItem(label: 'Module Categories', route: '/platform/modules?tab=1', permission: 'platform.modules.screen.main.tab.module_categories.view'),
        _PlatformSubNavItem(label: 'Assign Modules', route: '/platform/modules?tab=2', permission: 'platform.modules.screen.main.tab.assign_modules.view'),
        _PlatformSubNavItem(label: 'Module Requests', route: '/platform/modules?tab=3', permission: 'platform.modules.screen.main.tab.module_requests.view'),
      ],
    ),

    // 3. REVENUE & BILLING
    _PlatformNavItem(
      label: 'Subscriptions & Billing',
      route: '/platform/subscriptions',
      icon: Icons.workspace_premium_rounded,
      section: 'REVENUE & BILLING',
      permission: 'platform.subscriptions.screen.main.view',
      keywords: 'plans pricing mrr arr invoices payments razorpay gst',
      children: [
        _PlatformSubNavItem(label: 'Subscription Plans', route: '/platform/subscriptions/plans', permission: 'platform.subscriptions.screen.main.tab.plans.view'),
        _PlatformSubNavItem(label: 'Institute Subscriptions', route: '/platform/subscriptions', permission: 'platform.subscriptions.screen.main.tab.institute_subscriptions.view'),
        _PlatformSubNavItem(label: 'Billing & Invoices', route: '/platform/billing', permission: 'platform.subscriptions.screen.main.tab.billing_invoices.view'),
      ],
    ),
    _PlatformNavItem(
      label: 'SaaS Analytics',
      route: '/platform/analytics',
      icon: Icons.trending_up_rounded,
      section: 'REVENUE & BILLING',
      permission: 'platform.analytics.screen.main.view',
      keywords: 'revenue telemetry growth churn usage metrics',
    ),

    // 4. SUPPORT & COMMS
    _PlatformNavItem(
      label: 'Support Sessions',
      route: '/platform/support-sessions',
      icon: Icons.admin_panel_settings_rounded,
      section: 'SUPPORT & COMMS',
      permission: 'platform.support.screen.main.view',
      keywords: 'impersonation remote troubleshooting session',
    ),
    _PlatformNavItem(
      label: 'IT Support Helpdesk',
      route: '/platform/tickets',
      icon: Icons.support_agent_rounded,
      section: 'SUPPORT & COMMS',
      permission: 'platform.tickets.screen.main.view',
      keywords: 'tickets sla issues support desk',
    ),
    _PlatformNavItem(
      label: 'Live Chat Concierge',
      route: '/platform/live-chat',
      icon: Icons.support_rounded,
      section: 'SUPPORT & COMMS',
      permission: 'platform.tickets.screen.main.view',
      keywords: 'live chat ai concierge handover ring support visitor',
    ),
    _PlatformNavItem(
      label: 'Announcements',
      route: '/platform/announcements',
      icon: Icons.campaign_rounded,
      section: 'SUPPORT & COMMS',
      permission: 'platform.announcements.screen.main.view',
      keywords: 'broadcast circulars updates notices',
    ),
    _PlatformNavItem(
      label: 'Alerts & Notifications',
      route: '/platform/notifications',
      icon: Icons.notifications_active_rounded,
      section: 'SUPPORT & COMMS',
      permission: 'platform.notifications.screen.main.view',
      keywords: 'alerts system notifications push warnings',
    ),

    // 5. GOVERNANCE & SECURITY
    _PlatformNavItem(
      label: 'Platform Users',
      route: '/platform/users',
      icon: Icons.badge_rounded,
      section: 'GOVERNANCE & SECURITY',
      permission: 'platform.users.screen.main.view',
      keywords: 'staff admins team accounts users',
    ),
    _PlatformNavItem(
      label: 'Roles & Permissions',
      route: '/platform/roles?tab=0',
      icon: Icons.verified_user_rounded,
      section: 'GOVERNANCE & SECURITY',
      permission: 'platform.roles.screen.main.view',
      keywords: 'rbac access control hierarchy matrix overrides',
      children: [
        _PlatformSubNavItem(label: 'Roles', route: '/platform/roles?tab=0', permission: 'platform.roles.screen.main.tab.roles_list.view'),
        _PlatformSubNavItem(label: 'Role Hierarchy', route: '/platform/roles?tab=1', permission: 'platform.roles.screen.main.tab.hierarchy.view'),
        _PlatformSubNavItem(label: 'Assign Permissions', route: '/platform/roles?tab=2', permission: 'platform.roles.screen.main.tab.assign_permissions.view'),
        _PlatformSubNavItem(label: 'Drafted Permissions', route: '/platform/roles?tab=3', permission: 'platform.roles.screen.main.tab.drafted_permissions.view'),
        _PlatformSubNavItem(label: 'User Overrides', route: '/platform/roles?tab=4', permission: 'platform.roles.screen.main.tab.user_overrides.view'),
      ],
    ),
    _PlatformNavItem(
      label: 'Legal & Compliance',
      route: '/platform/compliance/documents',
      icon: Icons.gavel_rounded,
      section: 'GOVERNANCE & SECURITY',
      permission: 'platform.compliance.screen.main.view',
      keywords: 'dpdp gdpr legal agreements retention breaches ropa',
      children: [
        _PlatformSubNavItem(label: 'Legal Documents', route: '/platform/compliance/documents', permission: 'platform.compliance.screen.main.tab.documents.view'),
        _PlatformSubNavItem(label: 'Institute Acceptances', route: '/platform/compliance/agreements', permission: 'platform.compliance.screen.main.tab.agreements.view'),
        _PlatformSubNavItem(label: 'DPDP & Data Rights', route: '/platform/compliance/data-requests', permission: 'platform.compliance.screen.main.tab.data_requests.view'),
        _PlatformSubNavItem(label: 'Retention & Breaches', route: '/platform/compliance/retention', permission: 'platform.compliance.screen.main.tab.retention.view'),
        _PlatformSubNavItem(label: 'Sub-processors & RoPA', route: '/platform/compliance/governance', permission: 'platform.compliance.screen.main.tab.governance.view'),
      ],
    ),
    _PlatformNavItem(
      label: 'Audit Logs',
      route: '/platform/audit-logs',
      icon: Icons.policy_rounded,
      section: 'GOVERNANCE & SECURITY',
      permission: 'platform.audit.screen.main.view',
      keywords: 'security trail activity forensic logs',
    ),
    _PlatformNavItem(
      label: 'Vault Secrets',
      route: '/platform/vault',
      icon: Icons.vpn_key_rounded,
      section: 'GOVERNANCE & SECURITY',
      permission: 'platform.vault.screen.main.view',
      keywords: 'keys credentials secrets encryption',
    ),

    // 6. INFRASTRUCTURE & CONFIG
    _PlatformNavItem(
      label: 'Infra Monitor',
      route: '/platform/infra',
      icon: Icons.dns_rounded,
      section: 'INFRASTRUCTURE & CONFIG',
      permission: 'platform.infra.screen.main.view',
      keywords: 'docker containers cpu ram server health logs',
    ),
    _PlatformNavItem(
      label: 'API Gateway',
      route: '/platform/apis',
      icon: Icons.hub_rounded,
      section: 'INFRASTRUCTURE & CONFIG',
      permission: 'platform.apis.screen.main.view',
      keywords: 'endpoints webhooks rate limit telemetry',
    ),
    _PlatformNavItem(
      label: 'Data & Backups',
      route: '/platform/data-management',
      icon: Icons.storage_rounded,
      section: 'INFRASTRUCTURE & CONFIG',
      permission: 'platform.data.screen.main.view',
      keywords: 'backup restore storage deletion rls isolation',
      children: [
        _PlatformSubNavItem(label: 'Institute Storage', route: '/platform/data-management', permission: 'platform.data.screen.main.tab.storage.view'),
        _PlatformSubNavItem(label: 'Backup Monitoring', route: '/platform/backups', permission: 'platform.data.screen.main.tab.backups.view'),
        _PlatformSubNavItem(label: 'Deletion Workflows', route: '/platform/data-management/deletions', permission: 'platform.data.screen.main.tab.deletions.view'),
        _PlatformSubNavItem(label: 'Isolation Monitor', route: '/platform/data-management/integrity', permission: 'platform.data.screen.main.tab.integrity.view'),
      ],
    ),
    _PlatformNavItem(
      label: 'Lookup Management',
      route: '/platform/lookups',
      icon: Icons.tune_rounded,
      section: 'INFRASTRUCTURE & CONFIG',
      permission: 'platform.lookups.screen.main.view',
      keywords: 'enums master values dropdowns config',
    ),
    _PlatformNavItem(
      label: 'Global Configuration',
      route: '/platform/config',
      icon: Icons.settings_suggest_rounded,
      section: 'INFRASTRUCTURE & CONFIG',
      permission: 'platform.configuration.screen.main.view',
      keywords: 'settings timezone security email integrations dr',
    ),
    _PlatformNavItem(
      label: 'Public Website CMS',
      route: '/platform/website',
      icon: Icons.public_rounded,
      section: 'INFRASTRUCTURE & CONFIG',
      permission: 'platform.website.screen.main.view',
      keywords: 'public website landing page faq terms privacy contact branding customize cms',
    ),

    // 7. ACCOUNT
    _PlatformNavItem(
      label: 'My Profile & Theme',
      route: '/platform/profile',
      icon: Icons.person_rounded,
      section: 'ACCOUNT',
      keywords: 'account mfa password dark light theme',
    ),
  ];

  @override
  void initState() {
    super.initState();
    ApiService.isPlatformMode = true;
    ApiService.platformUser = ref.read(platformAuthProvider).user;
    if (kIsWeb) {
      _ctrlKSub = interceptAdminCtrlK();
      _tabChangeSub = listenAdminTabChanged(() {
        if (mounted) setState(() {});
      });
    }
    _tabSyncSub = tabSyncStream.listen((_) {
      if (mounted) setState(() {});
    });
    _loadSidebarPreferences();
    Future.microtask(() {
      ref.read(platformLookupsProvider.notifier).load();
      SystemLookupService.instance.ensureLoaded(platformMode: true);
      final authState = ref.read(platformAuthProvider);
      final user = authState.user;
      if (user != null) {
        ApiService.platformUser = user;
        ref.read(userAppearanceProvider.notifier).syncFromProfile(user);
        ref.read(platformAuthProvider.notifier).refreshProfile();
      } else {
        ref.read(platformAuthProvider.notifier).restore();
      }
      _fetchPartnerAlerts();
      unawaited(RealtimeEventService.instance.ensureConnected());
      _realtimeNotifSub?.cancel();
      _realtimeNotifSub =
          RealtimeEventService.instance.onPrefix('notification.').listen((ev) {
        if (mounted) _handlePartnerRealtimeNotification(ev);
      });
      _visibilitySub?.cancel();
      _visibilitySub =
          PageVisibilityService.instance.onVisibilityChanged.listen((visible) {
        if (mounted &&
            visible &&
            !RealtimeEventService.instance.isConnected &&
            DateTime.now().difference(_lastAlertsFetchAt).inSeconds >= 300) {
          _fetchPartnerAlerts();
        }
      });
      _alertsTimer?.cancel();
      _alertsTimer = Timer.periodic(const Duration(seconds: 600), (_) {
        if (!mounted ||
            RealtimeEventService.instance.isConnected ||
            !PageVisibilityService.instance.isVisible) {
          return;
        }
        _fetchPartnerAlerts();
      });
    });
  }

  void _handlePartnerRealtimeNotification(Map<String, dynamic> event) {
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
        _fetchPartnerAlerts();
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
      route: '/platform/notifications',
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

  Future<void> _fetchPartnerAlerts() async {
    _lastAlertsFetchAt = DateTime.now();
    try {
      final res = await ApiService().get(
        '/platform/notifications/inbox',
        query: {'page': 1, 'page_size': 8},
        useCache: false,
      );
      if (!mounted) return;
      final rawData = res['data'];
      List<dynamic> list = const [];
      int unread = 0;
      if (rawData is Map) {
        list = (rawData['alerts'] ?? rawData['items'] ?? rawData['notifications'] ?? [])
            as List<dynamic>;
        final stats = rawData['stats'];
        unread = (stats is Map ? (stats['unread_alerts'] as num?)?.toInt() : null) ??
            (rawData['unread_count'] as num?)?.toInt() ??
            0;
      } else if (rawData is List) {
        list = rawData;
      }
      final parsed = <TopBarAlertItem>[];
      int computedUnread = 0;
      for (final raw in list.take(8)) {
        if (raw is! Map) continue;
        final isRead = raw['is_read'] == true ||
            (raw['status']?.toString().toLowerCase() == 'resolved') ||
            (raw['status']?.toString().toLowerCase() == 'read');
        if (!isRead) computedUnread++;
        final metaRaw = raw['metadata'];
        parsed.add(
          TopBarAlertItem(
            id: (raw['id'] ?? '').toString(),
            title: (raw['title'] ?? raw['subject'] ?? 'Platform Notification')
                .toString(),
            subtitle: (raw['message'] ?? raw['body'] ?? '').toString(),
            severity: (raw['priority'] ?? raw['severity'] ?? 'info').toString(),
            timeLabel: raw['created_at'] != null
                ? DateFormatter.formatDateTime(raw['created_at'], fallback: '')
                : '',
            isRead: isRead,
            route: '/platform/notifications',
            actionUrl: raw['action_url']?.toString(),
            referenceType: raw['reference_type']?.toString(),
            referenceId: raw['reference_id']?.toString(),
            category: raw['category']?.toString(),
            metadata: metaRaw is Map ? Map<String, dynamic>.from(metaRaw) : null,
          ),
        );
      }
      if (unread <= 0) unread = computedUnread;
      setState(() {
        _recentAlerts = parsed;
        _unreadAlertsCount = unread;
      });
    } catch (_) {}
  }

  Future<void> _handlePartnerAlertTap(TopBarAlertItem alert) async {
    final target = alert.resolvedRoute('/platform');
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
          .put('/platform/notifications/inbox/${alert.id}', {'is_read': true})
          .catchError((_) => <String, dynamic>{});
    }
    if (mounted) {
      shamiitSmartNavigate(context, target);
    }
  }

  Future<void> _saveQuickDisplayPreferences({
    String? themeMode,
    double? zoomScale,
    bool? hideHorizontalScrollbar,
  }) async {
    await ref.read(platformAuthProvider.notifier).updateCachedAppearance(
          theme: themeMode,
          zoomScale: zoomScale,
          hideHorizontalScrollbar: hideHorizontalScrollbar,
        );
    try {
      await ApiService().put('/platform/profile', {
        if (themeMode != null) 'preferred_theme': normalizeVisualMode(themeMode),
        if (zoomScale != null) 'preferred_zoom_scale': normalizeZoomScale(zoomScale),
        if (hideHorizontalScrollbar != null)
          'preferred_hide_horizontal_scrollbar': hideHorizontalScrollbar,
      });
    } catch (_) {}
  }

  List<GlobalSearchEntry> _buildPartnerQuickCommands() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appearance = ref.read(userAppearanceProvider);
    return [
      GlobalSearchEntry(
        id: 'cmd_toggle_theme',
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
          _saveQuickDisplayPreferences(themeMode: next);
        },
      ),
      GlobalSearchEntry(
        id: 'cmd_zoom_75',
        title: 'Set Desktop Zoom to 75% (High Density)',
        breadcrumb: 'Command • Fit more columns on desktop screens',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.zoom_out_map_rounded,
        keywords: 'zoom 75% compact scale density',
        onAction: () {
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(0.75);
          _saveQuickDisplayPreferences(zoomScale: 0.75);
        },
      ),
      GlobalSearchEntry(
        id: 'cmd_zoom_100',
        title: 'Reset Desktop Zoom to 100% (Default)',
        breadcrumb: 'Command • Restore standard 100% viewport zoom',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.refresh_rounded,
        keywords: 'zoom reset 100% default scale',
        onAction: () {
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(1.0);
          _saveQuickDisplayPreferences(zoomScale: 1.0);
        },
      ),
      GlobalSearchEntry(
        id: 'cmd_toggle_hbar',
        title: appearance.hideHorizontalScrollbar
            ? 'Show Horizontal Scrollbars Globally'
            : 'Hide Horizontal Scrollbars Globally',
        breadcrumb: 'Command • Toggle table & screen horizontal scrollbar chrome',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.swap_horiz_rounded,
        keywords: 'scrollbar hide show horizontal grid',
        onAction: () {
          final next = !ref.read(userAppearanceProvider).hideHorizontalScrollbar;
          ref
              .read(userAppearanceProvider.notifier)
              .setHideHorizontalScrollbar(next);
          _saveQuickDisplayPreferences(hideHorizontalScrollbar: next);
        },
      ),
      GlobalSearchEntry(
        id: 'cmd_shortcuts',
        title: 'View Keyboard Shortcuts Reference',
        breadcrumb: 'Command • Show global navigation & zoom hotkeys',
        route: '',
        kind: 'Command',
        category: 'Quick Actions',
        icon: Icons.keyboard_rounded,
        keywords: 'shortcuts hotkeys keys help ?',
        onAction: () {
          showDialog(
            context: context,
            builder: (_) => const TopBarShortcutsDialog(),
          );
        },
      ),
    ];
  }

  Future<void> _openGlobalSearch() async {
    if (_globalSearchOpen || !mounted) return;
    _globalSearchOpen = true;
    final pAuth = ref.read(platformAuthProvider);
    try {
      await showDialog(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => GlobalSearchPaletteDialog(
          catalog: buildPartnerSearchCatalog(),
          quickCommands: _buildPartnerQuickCommands(),
          defaultPinnedIds: const [
            'prt_dashboard',
            'prt_institutes',
            'prt_domains',
            'prt_users',
            'prt_profile',
          ],
          historyPrefsKey: 'partner_global_search_recent_v1',
          pinnedPrefsKey: 'partner_global_search_pinned_v1',
          canAccessPermission: (perm) =>
              perm == null ||
              (perm.startsWith('/platform')
                  ? pAuth.canAccessRoute(perm)
                  : pAuth.hasPermission(perm)),
          liveSearch: queryPartnerLiveSearch,
          searchHint:
              'Search screens, tabs, institutes, domains, users, or type > for commands...',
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
    _ctrlKSub?.cancel();
    _tabChangeSub?.cancel();
    _tabSyncSub?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _matchesRoute(String fullUri, String location, String targetRoute) {
    final effectiveUriStr = kIsWeb ? getAdminWindowHref(fullUri) : fullUri;
    if (targetRoute.contains('?')) {
      final parsedTarget = Uri.parse(targetRoute);
      final parsedRouter = Uri.parse(fullUri);
      final parsedWin = Uri.tryParse(effectiveUriStr);
      final effectivePath = parsedRouter.path;
      if (effectivePath != parsedTarget.path) return false;
      final targetTab = parsedTarget.queryParameters['tab'] ?? '0';
      final syncedTab = getLastSyncedTab(parsedTarget.path);
      String currTab;
      if (syncedTab != null) {
        currTab = '$syncedTab';
      } else if (parsedWin != null && parsedWin.path == parsedTarget.path && parsedWin.queryParameters['tab'] != null) {
        currTab = parsedWin.queryParameters['tab']!;
      } else {
        currTab = parsedRouter.queryParameters['tab'] ?? '0';
      }
      return targetTab == currTab;
    }
    if (targetRoute == '/platform/work/board' && location == '/platform/work') {
      return (Uri.parse(fullUri).queryParameters['tab'] ?? '0') == '0';
    }
    if (location == targetRoute) return true;
    if (targetRoute == '/platform/analytics' && location.startsWith('/platform/analytics')) {
      return true;
    }
    if (targetRoute == '/platform/tickets' &&
        (location == '/platform/support' || location.startsWith('/platform/tickets'))) {
      return true;
    }
    if (targetRoute == '/platform/institutes' &&
        location.startsWith('/platform/institutes/') &&
        location != '/platform/institutes/register') {
      return true;
    }
    if (targetRoute == '/platform/support-sessions' &&
        location.startsWith('/platform/support-sessions/')) {
      return true;
    }
    return false;
  }

  bool _groupHasMatch(_PlatformNavItem item, String fullUri, String location) {
    if (item.children.isEmpty) {
      return _matchesRoute(fullUri, location, item.route);
    }
    return item.children.any((c) => _matchesRoute(fullUri, location, c.route));
  }

  bool _isGroupExpanded(_PlatformNavItem item, bool groupActive) {
    if (_search.isNotEmpty) return true;
    if (_manuallyCollapsedGroups.contains(item.label)) return false;
    return groupActive || _expandedGroups.contains(item.label);
  }

  void _toggleGroup(String label, bool currentlyExpanded) {
    setState(() {
      if (currentlyExpanded) {
        _expandedGroups.remove(label);
        _manuallyCollapsedGroups.add(label);
      } else {
        _manuallyCollapsedGroups.remove(label);
        _expandedGroups.add(label);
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

  Future<void> _showCollapsedFlyout(
    BuildContext tileCtx,
    _PlatformNavItem item,
    String fullUri,
    String location,
    Color primary,
    bool isDark,
  ) async {
    final box = tileCtx.findRenderObject() as RenderBox?;
    if (box == null) return;
    final offset = box.localToGlobal(Offset.zero);
    final size = box.size;
    final screenSize = MediaQuery.sizeOf(context);
    final position = RelativeRect.fromLTRB(
      offset.dx + size.width + 10,
      offset.dy,
      screenSize.width - (offset.dx + size.width + 260),
      screenSize.height - offset.dy - 40,
    );

    final action = await showMenu<String>(
      context: context,
      position: position,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: isDark ? const Color(0xFF0F172A) : Colors.white,
      items: [
        PopupMenuItem<String>(
          enabled: false,
          height: 34,
          child: Row(
            children: [
              Icon(item.icon, size: 15, color: primary),
              const SizedBox(width: 8),
              Text(
                item.label,
                style: GoogleFonts.outfit(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 6),
        for (final sub in item.children)
          if (sub.permission == null ||
              ref.watch(platformAuthProvider).hasPermission(sub.permission!))
            PopupMenuItem<String>(
            value: 'go:${sub.route}',
            height: 36,
            child: Builder(
              builder: (_) {
                final active = _matchesRoute(fullUri, location, sub.route);
                return Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? primary : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        sub.label,
                        style: GoogleFonts.dmSans(
                          fontSize: 12.5,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          color: active ? primary : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155)),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        const PopupMenuDivider(height: 6),
        PopupMenuItem<String>(
          value: 'expand:${item.label}',
          height: 34,
          child: Row(
            children: [
              Icon(Icons.open_in_full_rounded, size: 14, color: primary),
              const SizedBox(width: 8),
              Text(
                'Expand Sidebar',
                style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w600, color: primary),
              ),
            ],
          ),
        ),
      ],
    );

    if (!mounted || action == null) return;
    if (action.startsWith('expand:')) {
      final lbl = action.substring('expand:'.length);
      setState(() {
        _collapsed = false;
        _manuallyCollapsedGroups.remove(lbl);
        _expandedGroups.add(lbl);
      });
    } else if (action.startsWith('go:')) {
      final targetRoute = action.substring('go:'.length);
      _navigateSubRoute(item.label, targetRoute);
    }
  }

  void _navigateSubRoute(String groupLabel, String route) {
    setState(() {
      _manuallyCollapsedGroups.remove(groupLabel);
      _expandedGroups.add(groupLabel);
    });
    if (route.contains('?tab=')) {
      final u = Uri.parse(route);
      final tIdx = int.tryParse(u.queryParameters['tab'] ?? '0') ?? 0;
      updateTabUrl(u.path, tIdx);
      syncAdminTabUrl(u.path, tIdx);
    }
    context.go(route);
  }

  String _currentPageLabel(String fullUri, String location) {
    for (final it in _items) {
      for (final child in it.children) {
        if (_matchesRoute(fullUri, location, child.route)) {
          return '${it.label} • ${child.label}';
        }
      }
      if (_matchesRoute(fullUri, location, it.route)) {
        return it.label;
      }
    }
    return 'Partners Console';
  }

  static const Set<String> _persistentPlatformRoutes = {
    '/platform/dashboard',
    '/platform/approvals',
    '/platform/ai-chat',
    '/platform/work/board',
    '/platform/work/list',
    '/platform/work/backlog',
    '/platform/work/sprints',
    '/platform/work/team',
    '/platform/calendar',
    '/platform/messages',
    '/platform/institutes',
    '/platform/institutes/register',
    '/platform/institutes/new',
    '/platform/domains',
    '/platform/modules',
    '/platform/subscriptions',
    '/platform/subscriptions/plans',
    '/platform/billing',
    '/platform/analytics',
    '/platform/support-sessions',
    '/platform/tickets',
    '/platform/live-chat',
    '/platform/announcements',
    '/platform/notifications',
    '/platform/users',
    '/platform/roles',
    '/platform/compliance/documents',
    '/platform/compliance/agreements',
    '/platform/compliance/data-requests',
    '/platform/compliance/retention',
    '/platform/compliance/governance',
    '/platform/audit-logs',
    '/platform/vault',
    '/platform/infra',
    '/platform/apis',
    '/platform/data-management',
    '/platform/backups',
    '/platform/data-management/deletions',
    '/platform/data-management/integrity',
    '/platform/lookups',
    '/platform/config',
    '/platform/website',
    '/platform/profile',
  };

  bool _isTopLevelSidebarRoute(
      List<_PlatformNavItem> visibleItems, String fullUri, String location) {
    final locPath = Uri.tryParse(location)?.path ?? location;
    if (_persistentPlatformRoutes.contains(locPath)) return true;
    for (final it in visibleItems) {
      if (_matchesRoute(fullUri, location, it.route)) return true;
      for (final c in it.children) {
        if (_matchesRoute(fullUri, location, c.route)) return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final pAuth = ref.watch(platformAuthProvider);
    ApiService.isPlatformMode = true;
    if (pAuth.user != null) {
      ApiService.platformUser = pAuth.user;
    }
    final supportSess = ref.watch(supportSessionProvider);
    final isDesktop = Responsive.isDesktop(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final accentEnd = Color.lerp(primary, const Color(0xFF06B6D4), 0.35) ?? primary;
    final uri = GoRouterState.of(context).uri;
    final location = uri.path;
    final fullUri = uri.toString();
    if (_lastPlatformRoute != location) {
      _lastPlatformRoute = location;
      clearSyncedTabsExcept(location);
    }
    if (_lastFullUri != fullUri) {
      _lastFullUri = fullUri;
      final qTab = int.tryParse(uri.queryParameters['tab'] ?? '');
      if (qTab != null && getLastSyncedTab(location) != qTab) {
        updateTabUrl(location, qTab);
      }
      for (final it in _items) {
        if (it.children.isNotEmpty && _groupHasMatch(it, fullUri, location)) {
          _manuallyCollapsedGroups.remove(it.label);
        }
      }
    }

    final visibleItems = <_PlatformNavItem>[];
    for (final it in _items) {
      if (it.permission != null && !pAuth.hasPermission(it.permission!)) {
        continue;
      }
      final visibleChildren = it.children
          .where((c) => c.permission == null || pAuth.hasPermission(c.permission!))
          .toList();
      if (it.children.isNotEmpty && visibleChildren.isEmpty) {
        continue;
      }
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        final parentHit = it.label.toLowerCase().contains(q) ||
            it.section.toLowerCase().contains(q) ||
            it.keywords.toLowerCase().contains(q);
        final childHit =
            visibleChildren.any((c) => c.label.toLowerCase().contains(q));
        if (!parentHit && !childHit) continue;
      }
      visibleItems.add(_PlatformNavItem(
        label: it.label,
        route: visibleChildren.isNotEmpty &&
                visibleChildren.every((c) => c.route != it.route) &&
                it.children.any((c) => c.route == it.route)
            ? visibleChildren.first.route
            : it.route,
        icon: it.icon,
        section: it.section,
        permission: it.permission,
        keywords: it.keywords,
        children: visibleChildren,
      ));
    }

    final visibleGroupLabels = visibleItems
        .where((i) => i.children.isNotEmpty)
        .map((i) => i.label)
        .toList();
    final anyGroupExpanded = visibleItems.any(
      (i) => i.children.isNotEmpty && _isGroupExpanded(i, _groupHasMatch(i, fullUri, location)),
    );

    Widget buildSidebar({bool inDrawer = false}) {
      final targetWidth = inDrawer ? 284.0 : (_collapsed ? 74.0 : 272.0);
      final grouped = <String, List<_PlatformNavItem>>{};
      if (_search.isEmpty && _pinnedRoutes.isNotEmpty) {
        final byRoute = <String, _PlatformNavItem>{
          for (final item in visibleItems) item.route: item,
        };
        final pinnedItems = <_PlatformNavItem>[];
        for (final pr in _pinnedRoutes) {
          final match = byRoute[pr];
          if (match != null) pinnedItems.add(match);
        }
        if (pinnedItems.isNotEmpty) {
          grouped['PINNED'] = pinnedItems;
        }
      }
      for (final item in visibleItems) {
        grouped.putIfAbsent(item.section, () => []).add(item);
      }
      final collapsibleSections =
          grouped.keys.where((k) => k != 'PINNED').toList(growable: false);
      final allSectionsFolded = collapsibleSections.isNotEmpty &&
          collapsibleSections.every((k) => _collapsedSections.contains(k));

      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        width: targetWidth,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF090E1A) : Colors.white,
          border: Border(
            right: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final effectiveCollapsed = !inDrawer && (_collapsed || constraints.maxWidth < 195);
            return Column(
              children: [
                // Sidebar Header (stacked clean rail when collapsed, single-row when expanded)
                Container(
                  constraints: const BoxConstraints(minHeight: 62),
                  padding: effectiveCollapsed
                      ? const EdgeInsets.symmetric(horizontal: 8, vertical: 10)
                      : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: effectiveCollapsed
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: 'EduSHAMIIT Cloud • Expand sidebar (Ctrl+B)',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => setState(() => _collapsed = false),
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Image.asset(
                                    'assets/images/shamiit_logo.png',
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(colors: [primary, accentEnd]),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(Icons.public_rounded, color: Colors.white, size: 19),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Tooltip(
                              message: 'Expand sidebar (Ctrl+B)',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(() => _collapsed = false),
                                child: Container(
                                  width: 44,
                                  height: 26,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF111827) : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.keyboard_double_arrow_right_rounded,
                                    size: 16,
                                    color: primary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Image.asset(
                                'assets/images/shamiit_logo.png',
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(colors: [primary, accentEnd]),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(Icons.public_rounded, color: Colors.white, size: 19),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'EduSHAMIIT Cloud',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 15),
                                  ),
                                  Text(
                                    pAuth.isRootPlatformOwner ? 'Platform Owner' : 'Partner Portal',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.dmSans(fontSize: 11, color: primary, fontWeight: FontWeight.w700),
                                  ),
                                ],
                              ),
                            ),
                            Tooltip(
                              message: inDrawer ? 'Close drawer' : 'Collapse sidebar (Ctrl+B)',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  if (inDrawer) {
                                    Navigator.of(context).pop();
                                  } else {
                                    setState(() => _collapsed = true);
                                  }
                                },
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF111827) : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    inDrawer ? Icons.close_rounded : Icons.keyboard_double_arrow_left_rounded,
                                    size: 17,
                                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                ),

                // Quick Search & Expand/Collapse All Bar
                if (!effectiveCollapsed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                    child: Column(
                      children: [
                        TextField(
                          controller: _searchCtrl,
                          focusNode: _searchFocus,
                          onChanged: (v) => setState(() => _search = v),
                          style: GoogleFonts.dmSans(fontSize: 12.5),
                          decoration: InputDecoration(
                            hintText: 'Search modules...',
                            prefixIcon: const Icon(Icons.search_rounded, size: 16),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_search.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close_rounded, size: 15),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _search = '');
                                    },
                                  ),
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: _openGlobalSearch,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'Ctrl+K',
                                        style: GoogleFonts.jetBrainsMono(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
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
                            fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(
                                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(
                                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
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
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF111827) : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Text(
                                    '${visibleItems.length} modules',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                                Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: [
                                    if (collapsibleSections.isNotEmpty)
                                      InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () {
                                          setState(() {
                                            if (allSectionsFolded) {
                                              _collapsedSections.clear();
                                            } else {
                                              _collapsedSections
                                                ..clear()
                                                ..addAll(collapsibleSections);
                                            }
                                          });
                                          _saveCollapsedSections();
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                allSectionsFolded
                                                    ? Icons.keyboard_double_arrow_down_rounded
                                                    : Icons.keyboard_double_arrow_up_rounded,
                                                size: 13,
                                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                              ),
                                              const SizedBox(width: 3),
                                              Text(
                                                allSectionsFolded ? 'Open Sections' : 'Fold Sections',
                                                style: GoogleFonts.dmSans(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    if (visibleGroupLabels.isNotEmpty)
                                      InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () {
                                          setState(() {
                                            if (anyGroupExpanded) {
                                              _expandedGroups.clear();
                                              _manuallyCollapsedGroups.addAll(visibleGroupLabels);
                                            } else {
                                              _manuallyCollapsedGroups.clear();
                                              _expandedGroups.addAll(visibleGroupLabels);
                                            }
                                          });
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                anyGroupExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                                                size: 13,
                                                color: primary,
                                              ),
                                              const SizedBox(width: 3),
                                              Text(
                                                anyGroupExpanded ? 'Collapse menus' : 'Expand menus',
                                                style: GoogleFonts.dmSans(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: primary,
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
                      ],
                    ),
                  ),

                // Navigation Sections
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.symmetric(horizontal: effectiveCollapsed ? 8 : 10, vertical: 6),
                    children: [
                      if (grouped.isEmpty && !effectiveCollapsed)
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
                                'No modules match "$_search"',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.dmSans(
                                  fontSize: 12,
                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      for (final entry in grouped.entries) ...() {
                        final isPinnedSec = entry.key == 'PINNED';
                        final sectionActive = entry.value.any((it) => _groupHasMatch(it, fullUri, location));
                        final sectionCollapsed = !isPinnedSec &&
                            _search.isEmpty &&
                            !sectionActive &&
                            _collapsedSections.contains(entry.key);
                        final sectionIcon = _sectionIcons[entry.key] ?? Icons.folder_rounded;
                        return <Widget>[
                          if (!effectiveCollapsed)
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: isPinnedSec
                                  ? null
                                  : () {
                                      setState(() {
                                        if (_collapsedSections.contains(entry.key)) {
                                          _collapsedSections.remove(entry.key);
                                        } else {
                                          _collapsedSections.add(entry.key);
                                        }
                                      });
                                      _saveCollapsedSections();
                                    },
                              child: Container(
                                margin: const EdgeInsets.only(top: 10, bottom: 4),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
                                decoration: BoxDecoration(
                                  color: isPinnedSec
                                      ? const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.1)
                                      : sectionActive
                                          ? primary.withValues(alpha: isDark ? 0.12 : 0.07)
                                          : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      sectionIcon,
                                      size: 13,
                                      color: isPinnedSec
                                          ? const Color(0xFFF59E0B)
                                          : sectionActive
                                              ? primary
                                              : (isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        entry.key,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.dmSans(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.95,
                                          color: isPinnedSec
                                              ? const Color(0xFFD97706)
                                              : sectionActive
                                                  ? primary
                                                  : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '${entry.value.length}',
                                        style: GoogleFonts.dmSans(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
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
                                          : (isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
                              child: Divider(
                                height: 1,
                                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                              ),
                            ),
                          if (effectiveCollapsed || !sectionCollapsed)
                            for (final item in entry.value)
                              if (!isPinnedSec && item.children.isNotEmpty)
                                Builder(builder: (tileCtx) {
                                  final groupActive = _groupHasMatch(item, fullUri, location);
                                  final isExpanded = _isGroupExpanded(item, groupActive);
                                  final isPinned = _pinnedRoutes.contains(item.route);
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 2),
                                        child: _NavTile(
                                          item: item,
                                          collapsed: effectiveCollapsed,
                                          selected: groupActive && (!isExpanded || effectiveCollapsed),
                                          isPinned: isPinned,
                                          onTogglePin: () => _togglePinnedRoute(item.route),
                                          trailing: !effectiveCollapsed
                                              ? _GroupChevronButton(
                                                  isExpanded: isExpanded,
                                                  isActive: groupActive,
                                                  isDark: isDark,
                                                  primary: primary,
                                                  onToggle: () => _toggleGroup(item.label, isExpanded),
                                                )
                                              : null,
                                          onTap: () {
                                            if (effectiveCollapsed) {
                                              _showCollapsedFlyout(
                                                tileCtx,
                                                item,
                                                fullUri,
                                                location,
                                                primary,
                                                isDark,
                                              );
                                              return;
                                            }
                                            if (_matchesRoute(fullUri, location, item.route)) {
                                              _toggleGroup(item.label, isExpanded);
                                            } else {
                                              _manuallyCollapsedGroups.remove(item.label);
                                              _expandedGroups.add(item.label);
                                              if (item.route.contains('?tab=')) {
                                                final u = Uri.parse(item.route);
                                                final tIdx = int.tryParse(u.queryParameters['tab'] ?? '0') ?? 0;
                                                syncAdminTabUrl(u.path, tIdx);
                                              }
                                              setState(() {});
                                              context.go(item.route);
                                            }
                                          },
                                        ),
                                      ),
                                      if (!effectiveCollapsed)
                                        AnimatedSize(
                                          duration: const Duration(milliseconds: 180),
                                          curve: Curves.easeOutCubic,
                                          alignment: Alignment.topCenter,
                                          child: isExpanded
                                              ? Container(
                                                  margin: const EdgeInsets.only(left: 19, bottom: 4),
                                                  padding: const EdgeInsets.only(left: 12),
                                                  decoration: BoxDecoration(
                                                    border: Border(
                                                      left: BorderSide(
                                                        color: groupActive
                                                            ? primary.withValues(alpha: 0.45)
                                                            : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                                                        width: 1.5,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      for (final sub in item.children)
                                                        if (_search.isEmpty ||
                                                            sub.label.toLowerCase().contains(_search.toLowerCase()) ||
                                                            item.label.toLowerCase().contains(_search.toLowerCase()) ||
                                                            item.keywords.toLowerCase().contains(_search.toLowerCase()))
                                                          Builder(builder: (context) {
                                                            final subSelected =
                                                                _matchesRoute(fullUri, location, sub.route);
                                                            return ShamiitRouteLink(
                                                              route: sub.route,
                                                              onTapOverride: () {
                                                                if (inDrawer) Navigator.pop(context);
                                                                _navigateSubRoute(item.label, sub.route);
                                                              },
                                                              child: Container(
                                                                width: double.infinity,
                                                                margin: const EdgeInsets.symmetric(vertical: 1.5),
                                                                padding: const EdgeInsets.symmetric(
                                                                    horizontal: 10, vertical: 7),
                                                                decoration: BoxDecoration(
                                                                  color: subSelected
                                                                      ? primary.withValues(alpha: isDark ? 0.2 : 0.1)
                                                                      : Colors.transparent,
                                                                  borderRadius: BorderRadius.circular(8),
                                                                ),
                                                                child: Row(
                                                                  children: [
                                                                    Container(
                                                                      width: 5,
                                                                      height: 5,
                                                                      decoration: BoxDecoration(
                                                                        shape: BoxShape.circle,
                                                                        color: subSelected
                                                                            ? primary
                                                                            : (isDark
                                                                                ? const Color(0xFF475569)
                                                                                : const Color(0xFFCBD5E1)),
                                                                      ),
                                                                    ),
                                                                    const SizedBox(width: 8),
                                                                    Expanded(
                                                                      child: Text(
                                                                        sub.label,
                                                                        maxLines: 1,
                                                                        overflow: TextOverflow.ellipsis,
                                                                        style: GoogleFonts.dmSans(
                                                                          fontSize: 12.2,
                                                                          fontWeight: subSelected
                                                                              ? FontWeight.w700
                                                                              : FontWeight.w500,
                                                                          color: subSelected
                                                                              ? (isDark
                                                                                  ? Colors.white
                                                                                  : Color.lerp(
                                                                                      primary, Colors.black, 0.3))
                                                                              : (isDark
                                                                                  ? const Color(0xFF94A3B8)
                                                                                  : const Color(0xFF475569)),
                                                                        ),
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            );
                                                          }),
                                                    ],
                                                  ),
                                                )
                                              : const SizedBox(width: double.infinity, height: 0),
                                        ),
                                    ],
                                  );
                                })
                              else
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: _NavTile(
                                    item: item,
                                    collapsed: effectiveCollapsed,
                                    selected: _matchesRoute(fullUri, location, item.route),
                                    isPinned: _pinnedRoutes.contains(item.route),
                                    onTogglePin: () => _togglePinnedRoute(item.route),
                                    onTap: () {
                                      if (inDrawer) Navigator.pop(context);
                                      context.go(item.route);
                                    },
                                  ),
                                ),
                        ];
                      }(),
                    ],
                  ),
                ),

                // Footer Profile & Sign Out
                Container(
                  padding: EdgeInsets.all(effectiveCollapsed ? 10 : 12),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: Column(
                    children: [
                      if (supportSess.isActive && !effectiveCollapsed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                final sid = supportSess.sessionId;
                                if (sid != null && sid.isNotEmpty) {
                                  context.go('/platform/support-sessions/$sid');
                                } else {
                                  context.go('/platform/support-sessions');
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFD97706),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                              icon: const Icon(Icons.open_in_new, size: 15),
                              label: const Text('Open Active Support ERP', style: TextStyle(fontSize: 12)),
                            ),
                          ),
                        ),
                      if (effectiveCollapsed)
                        Column(
                          children: [
                            Tooltip(
                              message: '${pAuth.fullName} (${pAuth.primaryRoleName})',
                              child: InkWell(
                                onTap: () => context.go('/platform/profile'),
                                borderRadius: BorderRadius.circular(20),
                                child: CircleAvatar(
                                  radius: 16,
                                  backgroundColor: primary,
                                  child: Text(
                                    pAuth.fullName.isNotEmpty ? pAuth.fullName[0].toUpperCase() : 'P',
                                    style: const TextStyle(
                                        color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Tooltip(
                              message: 'Sign Out',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () async {
                                  await ref.read(platformAuthProvider.notifier).logout();
                                  if (context.mounted) context.go('/platform/login');
                                },
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(Icons.logout_rounded, size: 17, color: Color(0xFFEF4444)),
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            InkWell(
                              onTap: () => context.go('/platform/profile'),
                              borderRadius: BorderRadius.circular(20),
                              child: CircleAvatar(
                                radius: 16,
                                backgroundColor: primary,
                                child: Text(
                                  pAuth.fullName.isNotEmpty ? pAuth.fullName[0].toUpperCase() : 'P',
                                  style: const TextStyle(
                                      color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: InkWell(
                                onTap: () => context.go('/platform/profile'),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pAuth.fullName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5),
                                    ),
                                    Text(
                                      pAuth.primaryRoleName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.dmSans(
                                          fontSize: 11, color: primary, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Sign Out',
                              icon: const Icon(Icons.logout_rounded, size: 18, color: Color(0xFFEF4444)),
                              onPressed: () async {
                                await ref.read(platformAuthProvider.notifier).logout();
                                if (context.mounted) context.go('/platform/login');
                              },
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    Widget buildTopBar() {
      final title = _currentPageLabel(fullUri, location);
      final initials = pAuth.fullName.trim().isNotEmpty ? pAuth.fullName.trim()[0].toUpperCase() : 'P';
      final double topPad = isDesktop ? 0.0 : MediaQuery.paddingOf(context).top;
      final screenW = MediaQuery.sizeOf(context).width;
      return LayoutBuilder(
        builder: (context, constraints) {
          final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : screenW;
          final compactSearch = (!isDesktop && screenW < 680) || availW < 540;
          final showQuickChatBtns = isDesktop && availW >= 900;
          final showShortcutBtn = isDesktop && availW >= 960;
          final showNameAndRole = isDesktop && availW >= 820;
          final compactDisplay = compactSearch || availW < 880;
          return Container(
            height: 62 + topPad,
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(isDesktop ? 22 : 12, topPad, isDesktop ? 22 : 12, 0),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0B1120) : Colors.white,
              border: Border(
                bottom: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
              ),
            ),
            child: Row(
              children: [
                if (!isDesktop) ...[
                  IconButton(
                    tooltip: 'Open Navigation',
                    icon: const Icon(Icons.menu_rounded),
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                  const SizedBox(width: 4),
                ],
                if (compactSearch)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: primary.withValues(alpha: 0.25)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shield_outlined, size: 14, color: primary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.outfit(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  Flexible(
                    flex: 0,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: availW >= 1020 ? 260 : 185),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: primary.withValues(alpha: 0.25)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shield_outlined, size: 14, color: primary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.outfit(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                SizedBox(width: isDesktop ? 16 : 8),
                if (compactSearch) ...[
                  TopHeaderGlobalSearchTrigger(
                    compact: true,
                    onTap: _openGlobalSearch,
                  ),
                  const SizedBox(width: 6),
                ] else ...[
                  Expanded(
                    child: Align(
                      alignment: isDesktop ? Alignment.center : Alignment.centerLeft,
                      child: TopHeaderGlobalSearchTrigger(
                        onTap: _openGlobalSearch,
                        placeholder: 'Search screens, institutes, domains, settings...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (showQuickChatBtns) ...[
                  ShamiitRouteLink(
                    route: '/platform/ai-chat',
                    child: IconButton(
                      tooltip: 'AI Intelligence Assistant',
                      onPressed: () => shamiitSmartNavigate(context, '/platform/ai-chat'),
                      icon: Icon(Icons.smart_toy_outlined, size: 20, color: primary),
                    ),
                  ),
                  ShamiitRouteLink(
                    route: '/platform/messages',
                    child: IconButton(
                      tooltip: 'Team Messages',
                      onPressed: () => shamiitSmartNavigate(context, '/platform/messages'),
                      icon: const Icon(Icons.chat_bubble_outline_rounded, size: 19),
                    ),
                  ),
                ],
                if (showShortcutBtn)
                  IconButton(
                    tooltip: 'Keyboard Shortcuts (?)',
                    onPressed: () => showDialog(
                      context: context,
                      builder: (_) => const TopBarShortcutsDialog(),
                    ),
                    icon: const Icon(Icons.keyboard_rounded, size: 19),
                  ),
                TopBarNotificationPopoverButton(
                  compact: !isDesktop || availW < 920,
                  unreadCount: _unreadAlertsCount,
                  alerts: _recentAlerts,
                  portalPrefix: '/platform',
                  onRefresh: _fetchPartnerAlerts,
                  onAlertTap: _handlePartnerAlertTap,
                  onMarkAllRead: () async {
                    try {
                      await ApiService().post('/platform/notifications/mark-all-read', {});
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
                  onOpenAll: (route) => shamiitSmartNavigate(
                    context,
                    route ?? '/platform/notifications',
                  ),
                ),
                const SizedBox(width: 4),
                TopBarDisplayMenuButton(
                  compact: compactDisplay,
                  onSavePreferences: _saveQuickDisplayPreferences,
                  onOpenProfilePreferences: () => context.go('/platform/profile'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                  onPressed: () async {
                    final next = isDark ? 'Light' : 'Dark';
                    await ref.read(userAppearanceProvider.notifier).setThemeMode(next);
                    await _saveQuickDisplayPreferences(themeMode: next);
                  },
                  icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 20),
                ),
                const SizedBox(width: 6),
                ShamiitRouteLink(
                  route: '/platform/profile',
                  onTapOverride: () => shamiitSmartNavigate(context, '/platform/profile'),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                        horizontal: showNameAndRole ? 10 : 5, vertical: 5),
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
                          child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                        ),
                        if (showNameAndRole) ...[
                          const SizedBox(width: 8),
                          Text(
                            pAuth.fullName,
                            style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              pAuth.primaryRoleName,
                              style: GoogleFonts.dmSans(fontSize: 10, fontWeight: FontWeight.w700, color: primary),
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

    return InAppNotificationOverlay(
      userId: (pAuth.user?['id'] ?? '').toString(),
      userRole: 'platform',
      instituteId: pAuth.user?['institute_id']?.toString(),
      partnerId: pAuth.user?['partner_id']?.toString(),
      onNotificationReceived: (_) => _fetchPartnerAlerts(),
      onNavigate: (r) => shamiitSmartNavigate(context, r),
      child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
          if (isDesktop) setState(() => _collapsed = !_collapsed);
        },
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openGlobalSearch,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _openGlobalSearch,
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () {
          final next = normalizeZoomScale(ref.read(userAppearanceProvider).desktopZoomScale + 0.05);
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(next);
          _saveQuickDisplayPreferences(zoomScale: next);
        },
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () {
          final next = normalizeZoomScale(ref.read(userAppearanceProvider).desktopZoomScale - 0.05);
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(next);
          _saveQuickDisplayPreferences(zoomScale: next);
        },
        const SingleActivator(LogicalKeyboardKey.digit0, control: true): () {
          ref.read(userAppearanceProvider.notifier).setDesktopZoomScale(1.0);
          _saveQuickDisplayPreferences(zoomScale: 1.0);
        },
        const SingleActivator(LogicalKeyboardKey.slash, shift: true): () {
          showDialog(context: context, builder: (_) => const TopBarShortcutsDialog());
        },
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawer: isDesktop
            ? null
            : Drawer(
                child: SafeArea(
                  bottom: true,
                  child: buildSidebar(inDrawer: true),
                ),
              ),
        body: Column(
          children: [
            SupportSessionBanner(
              onEnded: () => showPlatformToast(context, 'Support session ended.'),
            ),
            Expanded(
              child: Row(
                children: [
                  if (isDesktop) buildSidebar(),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        buildTopBar(),
                        Expanded(
                          child: SafeArea(
                            top: false,
                            bottom: !isDesktop,
                            child: MediaQuery.removePadding(
                              context: context,
                              removeTop: !isDesktop,
                              child: Container(
                                width: double.infinity,
                                color: isDark ? const Color(0xFF070B14) : const Color(0xFFF8FAFC),
                                child: AppShellNavigationScope(
                                  hasLeftDrawer: true,
                                  isTopLevelDrawerRoute: _isTopLevelSidebarRoute(
                                    visibleItems,
                                    fullUri,
                                    location,
                                  ),
                                  showShellTopBar: true,
                                  activeScreenLabel: _currentPageLabel(fullUri, location),
                                  defaultDashboardRoute: '/platform/dashboard',
                                  child: widget.child,
                                ),
                              ),
                            ),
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
      ),
    ),
    );
  }
}

class _GroupChevronButton extends StatelessWidget {
  final bool isExpanded;
  final bool isActive;
  final bool isDark;
  final Color primary;
  final VoidCallback onToggle;

  const _GroupChevronButton({
    required this.isExpanded,
    required this.isActive,
    required this.isDark,
    required this.primary,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: isExpanded ? 'Collapse submenu' : 'Expand submenu',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isActive
                  ? primary.withValues(alpha: 0.12)
                  : (isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF1F5F9)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: AnimatedRotation(
              turns: isExpanded ? 0.25 : 0.0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: isActive
                    ? primary
                    : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavTile extends StatefulWidget {
  final _PlatformNavItem item;
  final bool collapsed;
  final bool selected;
  final bool isPinned;
  final VoidCallback onTap;
  final VoidCallback? onTogglePin;
  final Widget? trailing;

  const _NavTile({
    required this.item,
    required this.collapsed,
    required this.selected,
    required this.onTap,
    this.isPinned = false,
    this.onTogglePin,
    this.trailing,
  });

  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final selected = widget.selected;
    final collapsed = widget.collapsed;
    final showPinBtn = !collapsed && widget.onTogglePin != null;
    return Tooltip(
      message: collapsed ? '${widget.item.section} → ${widget.item.label}' : '',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          type: MaterialType.transparency,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              gradient: selected
                  ? LinearGradient(
                      colors: [
                        primary.withValues(alpha: isDark ? 0.25 : 0.13),
                        primary.withValues(alpha: isDark ? 0.12 : 0.05),
                      ],
                    )
                  : null,
              color: !selected && _hovered
                  ? (isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC))
                  : null,
              borderRadius: BorderRadius.circular(10),
              border: selected
                  ? Border.all(color: primary.withValues(alpha: 0.4))
                  : (_hovered
                      ? Border.all(
                          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
                        )
                      : null),
            ),
            child: Row(
              mainAxisAlignment: collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                Expanded(
                  child: ShamiitRouteLink(
                    route: widget.item.route,
                    onTapOverride: widget.onTap,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: collapsed ? 0 : 10,
                        vertical: collapsed ? 10 : 8,
                      ),
                      child: Row(
                        mainAxisAlignment:
                            collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
                        children: [
                          if (!collapsed && selected)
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
                            size: 18,
                            color: selected
                                ? primary
                                : (_hovered
                                    ? (isDark ? Colors.white : const Color(0xFF1E293B))
                                    : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569))),
                          ),
                          if (!collapsed) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                widget.item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.dmSans(
                                  fontSize: 13,
                                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                  color: selected
                                      ? (isDark ? Colors.white : Color.lerp(primary, Colors.black, 0.35))
                                      : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155)),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (showPinBtn)
                  Tooltip(
                    message: widget.isPinned ? 'Remove from top favorites' : 'Favorite / pin to top',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: widget.onTogglePin,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                        child: Icon(
                          widget.isPinned ? Icons.star_rounded : Icons.star_outline_rounded,
                          size: 15,
                          color: widget.isPinned
                              ? const Color(0xFFF59E0B)
                              : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B))
                                  .withValues(alpha: _hovered ? 0.92 : 0.45),
                        ),
                      ),
                    ),
                  ),
                if (!collapsed && widget.trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: widget.trailing!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
