import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'platform_providers.dart';
import 'platform_widgets.dart';

class _PlatformSubNavItem {
  final String label;
  final String route;

  const _PlatformSubNavItem({
    required this.label,
    required this.route,
  });
}

class _PlatformNavItem {
  final String label;
  final String route;
  final IconData icon;
  final String section;
  final String? permission;
  final List<_PlatformSubNavItem> children;

  const _PlatformNavItem({
    required this.label,
    required this.route,
    required this.icon,
    required this.section,
    this.permission,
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
  bool _collapsed = false;
  String _search = '';
  final Set<String> _expandedGroups = {};

  static const List<_PlatformNavItem> _items = [
    _PlatformNavItem(label: 'Platform Dashboard', route: '/platform/dashboard', icon: Icons.space_dashboard_rounded, section: 'COMMAND CENTER', permission: 'platform.dashboard.read'),
    _PlatformNavItem(label: 'AI Intelligence Chat', route: '/platform/ai-chat', icon: Icons.smart_toy_rounded, section: 'COMMAND CENTER'),
    _PlatformNavItem(
      label: 'Work Management',
      route: '/platform/work/board',
      icon: Icons.view_kanban_rounded,
      section: 'COMMAND CENTER',
      children: [
        _PlatformSubNavItem(label: 'Board', route: '/platform/work/board'),
        _PlatformSubNavItem(label: 'List', route: '/platform/work/list'),
        _PlatformSubNavItem(label: 'Backlog', route: '/platform/work/backlog'),
        _PlatformSubNavItem(label: 'Sprints', route: '/platform/work/sprints'),
        _PlatformSubNavItem(label: 'Team', route: '/platform/work/team'),
      ],
    ),
    _PlatformNavItem(label: 'Operations Calendar', route: '/platform/calendar', icon: Icons.calendar_month_rounded, section: 'COMMAND CENTER'),
    _PlatformNavItem(label: 'Team Messages', route: '/platform/messages', icon: Icons.chat_bubble_outline_rounded, section: 'COMMAND CENTER'),
    _PlatformNavItem(label: 'School Directory', route: '/platform/schools', icon: Icons.apartment_rounded, section: 'TENANT ECOSYSTEM', permission: 'platform.schools.read'),
    _PlatformNavItem(label: 'Register School', route: '/platform/schools/register', icon: Icons.add_business_rounded, section: 'TENANT ECOSYSTEM', permission: 'platform.schools.create'),
    _PlatformNavItem(
      label: 'Subscriptions & Billing',
      route: '/platform/subscriptions',
      icon: Icons.workspace_premium_rounded,
      section: 'SAAS BILLING & REVENUE',
      permission: 'platform.subscriptions.read',
      children: [
        _PlatformSubNavItem(label: 'Subscription Plans', route: '/platform/subscriptions/plans'),
        _PlatformSubNavItem(label: 'School Subscriptions', route: '/platform/subscriptions'),
        _PlatformSubNavItem(label: 'Billing & Invoices', route: '/platform/billing'),
      ],
    ),
    _PlatformNavItem(label: 'SaaS Analytics', route: '/platform/analytics', icon: Icons.trending_up_rounded, section: 'SAAS BILLING & REVENUE', permission: 'platform.analytics.read'),
    _PlatformNavItem(label: 'Support Sessions', route: '/platform/support-sessions', icon: Icons.admin_panel_settings_rounded, section: 'SUPPORT & ACCESS', permission: 'platform.support.read'),
    _PlatformNavItem(label: 'Support Tickets', route: '/platform/tickets', icon: Icons.support_agent_rounded, section: 'SUPPORT & ACCESS', permission: 'platform.tickets.read'),
    _PlatformNavItem(label: 'Platform Users', route: '/platform/users', icon: Icons.badge_rounded, section: 'GOVERNANCE & COMPLIANCE', permission: 'platform.users.read'),
    _PlatformNavItem(
      label: 'Roles & Permissions',
      route: '/platform/roles?tab=0',
      icon: Icons.verified_user_rounded,
      section: 'GOVERNANCE & COMPLIANCE',
      permission: 'platform.roles.read',
      children: [
        _PlatformSubNavItem(label: 'Roles', route: '/platform/roles?tab=0'),
        _PlatformSubNavItem(label: 'Role Hierarchy', route: '/platform/roles?tab=1'),
        _PlatformSubNavItem(label: 'Assign Permissions', route: '/platform/roles?tab=2'),
        _PlatformSubNavItem(label: 'Drafted Permissions', route: '/platform/roles?tab=3'),
        _PlatformSubNavItem(label: 'User Overrides', route: '/platform/roles?tab=4'),
      ],
    ),
    _PlatformNavItem(label: 'Audit Logs', route: '/platform/audit-logs', icon: Icons.policy_rounded, section: 'GOVERNANCE & COMPLIANCE', permission: 'platform.audit.read'),
    _PlatformNavItem(
      label: 'Legal & Compliance',
      route: '/platform/compliance/documents',
      icon: Icons.gavel_rounded,
      section: 'GOVERNANCE & COMPLIANCE',
      permission: 'platform.compliance.read',
      children: [
        _PlatformSubNavItem(label: 'Legal Documents', route: '/platform/compliance/documents'),
        _PlatformSubNavItem(label: 'School Acceptances', route: '/platform/compliance/agreements'),
        _PlatformSubNavItem(label: 'DPDP & Data Rights', route: '/platform/compliance/data-requests'),
        _PlatformSubNavItem(label: 'Retention & Breaches', route: '/platform/compliance/retention'),
        _PlatformSubNavItem(label: 'Sub-processors & RoPA', route: '/platform/compliance/governance'),
      ],
    ),
    _PlatformNavItem(label: 'Infra Monitor', route: '/platform/infra', icon: Icons.dns_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.dashboard.read'),
    _PlatformNavItem(label: 'API Gateway', route: '/platform/apis', icon: Icons.hub_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.configuration.read'),
    _PlatformNavItem(label: 'Vault Secrets', route: '/platform/vault', icon: Icons.vpn_key_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.security.read'),
    _PlatformNavItem(label: 'Announcements', route: '/platform/announcements', icon: Icons.campaign_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.notifications.read'),
    _PlatformNavItem(label: 'Platform Notifications', route: '/platform/notifications', icon: Icons.notifications_active_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.notifications.read'),
    _PlatformNavItem(label: 'Lookup Management', route: '/platform/lookups', icon: Icons.tune_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.configuration.read'),
    _PlatformNavItem(
      label: 'Data & Backups',
      route: '/platform/data-management',
      icon: Icons.storage_rounded,
      section: 'INFRASTRUCTURE & OPS',
      permission: 'platform.data.read',
      children: [
        _PlatformSubNavItem(label: 'School Storage', route: '/platform/data-management'),
        _PlatformSubNavItem(label: 'Backup Monitoring', route: '/platform/backups'),
        _PlatformSubNavItem(label: 'Deletion Workflows', route: '/platform/data-management/deletions'),
        _PlatformSubNavItem(label: 'Isolation Monitor', route: '/platform/data-management/integrity'),
      ],
    ),
    _PlatformNavItem(label: 'Global Configuration', route: '/platform/config', icon: Icons.settings_suggest_rounded, section: 'INFRASTRUCTURE & OPS', permission: 'platform.configuration.read'),
    _PlatformNavItem(label: 'My Profile & Theme', route: '/platform/profile', icon: Icons.person_rounded, section: 'INFRASTRUCTURE & OPS'),
  ];

  @override
  void initState() {
    super.initState();
    ApiService.isPlatformMode = true;
    ApiService.platformUser = ref.read(platformAuthProvider).user;
    Future.microtask(() {
      ref.read(platformLookupsProvider.notifier).load();
      final authState = ref.read(platformAuthProvider);
      final user = authState.user;
      if (user != null) {
        ApiService.platformUser = user;
        ref.read(userAppearanceProvider.notifier).syncFromProfile(user);
        ref.read(platformAuthProvider.notifier).refreshProfile();
      } else {
        ref.read(platformAuthProvider.notifier).restore();
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesRoute(String fullUri, String location, String targetRoute) {
    if (targetRoute.contains('?')) {
      final parsedTarget = Uri.parse(targetRoute);
      final parsedCurrent = Uri.parse(fullUri);
      if (parsedCurrent.path != parsedTarget.path) return false;
      final targetTab = parsedTarget.queryParameters['tab'] ?? '0';
      final currTab = parsedCurrent.queryParameters['tab'] ?? '0';
      return targetTab == currTab;
    }
    if (targetRoute == '/platform/work/board' && location == '/platform/work') {
      return (Uri.parse(fullUri).queryParameters['tab'] ?? '0') == '0';
    }
    if (location == targetRoute) return true;
    if (targetRoute == '/platform/analytics' && location.startsWith('/platform/analytics')) {
      return true;
    }
    if (targetRoute == '/platform/schools' &&
        location.startsWith('/platform/schools/') &&
        location != '/platform/schools/register') {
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
    return 'Platform Owner Console';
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

    final visibleItems = _items.where((it) {
      if (it.permission != null && !pAuth.hasPermission(it.permission!)) return false;
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        final parentHit = it.label.toLowerCase().contains(q);
        final childHit = it.children.any((c) => c.label.toLowerCase().contains(q));
        if (!parentHit && !childHit) return false;
      }
      return true;
    }).toList();

    Widget buildSidebar({bool inDrawer = false}) {
      final width = inDrawer ? 280.0 : (_collapsed ? 74.0 : 268.0);
      final grouped = <String, List<_PlatformNavItem>>{};
      for (final item in visibleItems) {
        grouped.putIfAbsent(item.section, () => []).add(item);
      }

      return Container(
        width: width,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF090E1A) : Colors.white,
          border: Border(
            right: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
          ),
        ),
        child: Column(
          children: [
            Container(
              height: 62,
              padding: EdgeInsets.symmetric(horizontal: _collapsed && !inDrawer ? 12 : 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [primary, accentEnd]),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.public_rounded, color: Colors.white, size: 19),
                  ),
                  if (!_collapsed || inDrawer) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('EduSHAMIIT Cloud', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.outfit(fontWeight: FontWeight.w700, fontSize: 15)),
                          Text('Platform Owner', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 11, color: primary, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ],
                  if (!inDrawer)
                    IconButton(
                      tooltip: _collapsed ? 'Expand sidebar' : 'Collapse sidebar',
                      icon: Icon(_collapsed ? Icons.chevron_right : Icons.chevron_left, size: 18),
                      onPressed: () => setState(() => _collapsed = !_collapsed),
                    ),
                ],
              ),
            ),
            if (!_collapsed || inDrawer)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _search = v),
                  style: GoogleFonts.dmSans(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search platform modules...',
                    prefixIcon: const Icon(Icons.search, size: 16),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                children: [
                  for (final entry in grouped.entries) ...[
                    if (!_collapsed || inDrawer)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                        child: Text(
                          entry.key,
                          style: GoogleFonts.dmSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                    for (final item in entry.value)
                      if (item.children.isNotEmpty)
                        Builder(builder: (context) {
                          final groupActive = _groupHasMatch(item, fullUri, location);
                          final isExpanded = _search.isNotEmpty || groupActive || _expandedGroups.contains(item.label);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: _NavTile(
                                  item: item,
                                  collapsed: _collapsed && !inDrawer,
                                  selected: groupActive && !isExpanded,
                                  trailing: (!_collapsed || inDrawer)
                                      ? Icon(
                                          isExpanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                                          size: 16,
                                          color: groupActive
                                              ? primary
                                              : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                                        )
                                      : null,
                                  onTap: () {
                                    if (_collapsed && !inDrawer) {
                                      setState(() {
                                        _collapsed = false;
                                        _expandedGroups.add(item.label);
                                      });
                                      return;
                                    }
                                    setState(() {
                                      if (isExpanded) {
                                        _expandedGroups.remove(item.label);
                                      } else {
                                        _expandedGroups.add(item.label);
                                      }
                                    });
                                    if (!groupActive) {
                                      context.go(item.route);
                                    }
                                  },
                                ),
                              ),
                              if (isExpanded && (!_collapsed || inDrawer))
                                Container(
                                  margin: const EdgeInsets.only(left: 19, bottom: 4),
                                  padding: const EdgeInsets.only(left: 12),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      left: BorderSide(
                                        color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      for (final sub in item.children)
                                        if (_search.isEmpty ||
                                            sub.label.toLowerCase().contains(_search.toLowerCase()) ||
                                            item.label.toLowerCase().contains(_search.toLowerCase()))
                                          Builder(builder: (context) {
                                            final subSelected = _matchesRoute(fullUri, location, sub.route);
                                            return InkWell(
                                              onTap: () {
                                                if (inDrawer) Navigator.pop(context);
                                                setState(() => _expandedGroups.add(item.label));
                                                context.go(sub.route);
                                              },
                                              borderRadius: BorderRadius.circular(8),
                                              child: Container(
                                                width: double.infinity,
                                                margin: const EdgeInsets.symmetric(vertical: 1.5),
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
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
                                                            : (isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)),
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
                                                          fontWeight: subSelected ? FontWeight.w700 : FontWeight.w500,
                                                          color: subSelected
                                                              ? (isDark ? Colors.white : Color.lerp(primary, Colors.black, 0.3))
                                                              : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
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
                                ),
                            ],
                          );
                        })
                      else
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: _NavTile(
                            item: item,
                            collapsed: _collapsed && !inDrawer,
                            selected: _matchesRoute(fullUri, location, item.route),
                            onTap: () {
                              if (inDrawer) Navigator.pop(context);
                              context.go(item.route);
                            },
                          ),
                        ),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
                ),
              ),
              child: Column(
                children: [
                  if (supportSess.isActive && (!_collapsed || inDrawer))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () => context.go('/admin/dashboard'),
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
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),
                      ),
                      if (!_collapsed || inDrawer) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: () => context.go('/platform/profile'),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(pAuth.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5)),
                                Text(pAuth.primaryRoleName, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 11, color: primary, fontWeight: FontWeight.w600)),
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
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    Widget buildTopBar() {
      final title = _currentPageLabel(fullUri, location);
      final initials = pAuth.fullName.trim().isNotEmpty ? pAuth.fullName.trim()[0].toUpperCase() : 'P';
      final double topPad = isDesktop ? 0.0 : MediaQuery.paddingOf(context).top;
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
            ),
            const SizedBox(width: 12),
            if (isDesktop) ...[
              IconButton(
                tooltip: 'AI Intelligence Assistant',
                onPressed: () => context.go('/platform/ai-chat'),
                icon: Icon(Icons.smart_toy_outlined, size: 20, color: primary),
              ),
              IconButton(
                tooltip: 'Team Messages',
                onPressed: () => context.go('/platform/messages'),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 19),
              ),
              IconButton(
                tooltip: 'Announcements & Notifications',
                onPressed: () => context.go('/platform/announcements'),
                icon: const Icon(Icons.notifications_none_rounded, size: 21),
              ),
            ],
            IconButton(
              tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
              onPressed: () async {
                final next = isDark ? 'Light' : 'Dark';
                await ref.read(userAppearanceProvider.notifier).setThemeMode(next);
                await ref
                    .read(platformAuthProvider.notifier)
                    .updateCachedAppearance(theme: next);
                try {
                  await ApiService().put('/platform/profile', {'preferred_theme': next});
                } catch (_) {}
              },
              icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 20),
            ),
            const SizedBox(width: 6),
            InkWell(
              onTap: () => context.go('/platform/profile'),
              borderRadius: BorderRadius.circular(999),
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
                      child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                    if (isDesktop) ...[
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
    }

    return Scaffold(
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
                              child: widget.child,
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
    );
  }
}

class _NavTile extends StatelessWidget {
  final _PlatformNavItem item;
  final bool collapsed;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  const _NavTile({
    required this.item,
    required this.collapsed,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: collapsed ? item.label : '',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 12, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? primary.withValues(alpha: isDark ? 0.22 : 0.11)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: selected
                ? Border.all(color: primary.withValues(alpha: 0.4))
                : null,
          ),
          child: Row(
            mainAxisAlignment: collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              Icon(
                item.icon,
                size: 18,
                color: selected
                    ? primary
                    : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
              ),
              if (!collapsed) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.label,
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
                if (trailing != null) trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
