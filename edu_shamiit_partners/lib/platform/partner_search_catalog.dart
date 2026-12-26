import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';

/// Complete navigation & settings catalog for the EduSHAMIIT Partners Console (`Ctrl+K`).
List<GlobalSearchEntry> buildPartnerSearchCatalog() {
  return const [
    GlobalSearchEntry(
      id: 'prt_dashboard',
      title: 'Platform Dashboard',
      breadcrumb: 'Command Center → Platform Dashboard',
      route: '/platform/dashboard',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.space_dashboard_rounded,
      permission: 'platform.dashboard.read',
      keywords: 'home overview kpi mrr arr institutes metrics',
    ),
    GlobalSearchEntry(
      id: 'prt_ai_chat',
      title: 'AI Intelligence Chat',
      breadcrumb: 'Command Center → AI Intelligence Chat',
      route: '/platform/ai-chat',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.smart_toy_rounded,
      keywords: 'ai assistant copilot chat prompt',
    ),
    GlobalSearchEntry(
      id: 'prt_work_board',
      title: 'Work Management — Board',
      breadcrumb: 'Command Center → Work Management → Board',
      route: '/platform/work/board',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.view_kanban_rounded,
      keywords: 'tasks jira sprint board kanban',
    ),
    GlobalSearchEntry(
      id: 'prt_work_list',
      title: 'Work Management — List',
      breadcrumb: 'Command Center → Work Management → List',
      route: '/platform/work/list',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.format_list_bulleted_rounded,
      keywords: 'tasks list table grid work items',
    ),
    GlobalSearchEntry(
      id: 'prt_work_backlog',
      title: 'Work Management — Backlog',
      breadcrumb: 'Command Center → Work Management → Backlog',
      route: '/platform/work/backlog',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.inbox_rounded,
      keywords: 'backlog queue planning stories',
    ),
    GlobalSearchEntry(
      id: 'prt_work_sprints',
      title: 'Work Management — Sprints',
      breadcrumb: 'Command Center → Work Management → Sprints',
      route: '/platform/work/sprints',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.bolt_rounded,
      keywords: 'sprints iterations cycle',
    ),
    GlobalSearchEntry(
      id: 'prt_work_team',
      title: 'Work Management — Team',
      breadcrumb: 'Command Center → Work Management → Team',
      route: '/platform/work/team',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.groups_rounded,
      keywords: 'team workload capacity assignees',
    ),
    GlobalSearchEntry(
      id: 'prt_calendar',
      title: 'Operations Calendar',
      breadcrumb: 'Command Center → Operations Calendar',
      route: '/platform/calendar',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.calendar_month_rounded,
      keywords: 'events schedule reminders dates meetings',
    ),
    GlobalSearchEntry(
      id: 'prt_public_website',
      title: 'Public Website & Branding CMS',
      breadcrumb: 'Infrastructure & Config → Public Website CMS',
      route: '/platform/website',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.public_rounded,
      permission: 'platform.configuration.read',
      keywords: 'public website landing home hero faq privacy terms contact branding customize cms',
    ),
    GlobalSearchEntry(
      id: 'prt_messages',
      title: 'Team Messages',
      breadcrumb: 'Command Center → Team Messages',
      route: '/platform/messages',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.chat_bubble_outline_rounded,
      keywords: 'chat direct messaging inbox',
    ),
    GlobalSearchEntry(
      id: 'prt_institutes',
      title: 'Institute Directory',
      breadcrumb: 'Tenants & Modules → Institute Directory',
      route: '/platform/institutes',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.apartment_rounded,
      permission: 'platform.institutes.read',
      keywords: 'institutions tenants institutes 360 directory',
    ),
    GlobalSearchEntry(
      id: 'prt_register_institute',
      title: 'Register Institute',
      breadcrumb: 'Tenants & Modules → Register Institute',
      route: '/platform/institutes/register',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.add_business_rounded,
      permission: 'platform.institutes.create',
      keywords: 'onboard provision new institute invite',
    ),
    GlobalSearchEntry(
      id: 'prt_domains',
      title: 'Custom Domains',
      breadcrumb: 'Tenants & Modules → Custom Domains',
      route: '/platform/domains',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.language_rounded,
      permission: 'platform.domains.read',
      keywords: 'domain dns cname https ssl white label',
    ),
    GlobalSearchEntry(
      id: 'prt_modules_all',
      title: 'Module Management — All Modules',
      breadcrumb: 'Tenants & Modules → Module Management → All Modules',
      route: '/platform/modules?tab=0',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.extension_rounded,
      permission: 'platform.modules.read',
      keywords: 'features plugins entitlements',
    ),
    GlobalSearchEntry(
      id: 'prt_modules_cats',
      title: 'Module Management — Categories',
      breadcrumb: 'Tenants & Modules → Module Management → Module Categories',
      route: '/platform/modules?tab=1',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.category_rounded,
      permission: 'platform.modules.read',
    ),
    GlobalSearchEntry(
      id: 'prt_modules_assign',
      title: 'Module Management — Assign Modules',
      breadcrumb: 'Tenants & Modules → Module Management → Assign Modules',
      route: '/platform/modules?tab=2',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.assignment_turned_in_rounded,
      permission: 'platform.modules.read',
    ),
    GlobalSearchEntry(
      id: 'prt_modules_req',
      title: 'Module Management — Module Requests',
      breadcrumb: 'Tenants & Modules → Module Management → Module Requests',
      route: '/platform/modules?tab=3',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.pending_actions_rounded,
      permission: 'platform.modules.read',
    ),
    GlobalSearchEntry(
      id: 'prt_subs_plans',
      title: 'Subscription Plans',
      breadcrumb: 'Revenue & Billing → Subscriptions & Billing → Subscription Plans',
      route: '/platform/subscriptions/plans',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.workspace_premium_rounded,
      permission: 'platform.subscriptions.read',
      keywords: 'plans pricing tiers quotas',
    ),
    GlobalSearchEntry(
      id: 'prt_subs',
      title: 'Institute Subscriptions',
      breadcrumb: 'Revenue & Billing → Subscriptions & Billing → Institute Subscriptions',
      route: '/platform/subscriptions',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.subscriptions_rounded,
      permission: 'platform.subscriptions.read',
      keywords: 'mrr arr renewals trial active subscriptions',
    ),
    GlobalSearchEntry(
      id: 'prt_billing',
      title: 'Billing & Invoices',
      breadcrumb: 'Revenue & Billing → Subscriptions & Billing → Billing & Invoices',
      route: '/platform/billing',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.receipt_long_rounded,
      permission: 'platform.subscriptions.read',
      keywords: 'invoices payments razorpay gst ledger',
    ),
    GlobalSearchEntry(
      id: 'prt_analytics',
      title: 'SaaS Analytics',
      breadcrumb: 'Revenue & Billing → SaaS Analytics',
      route: '/platform/analytics',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.trending_up_rounded,
      permission: 'platform.analytics.read',
      keywords: 'revenue telemetry growth churn usage metrics',
    ),
    GlobalSearchEntry(
      id: 'prt_support_sessions',
      title: 'Support Sessions',
      breadcrumb: 'Support & Comms → Support Sessions',
      route: '/platform/support-sessions',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.admin_panel_settings_rounded,
      permission: 'platform.support.read',
      keywords: 'impersonation remote troubleshooting session',
    ),
    GlobalSearchEntry(
      id: 'prt_tickets',
      title: 'IT Support Helpdesk',
      breadcrumb: 'Support & Comms → IT Support Helpdesk',
      route: '/platform/tickets',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.support_agent_rounded,
      permission: 'platform.tickets.read',
      keywords: 'tickets sla issues helpdesk',
    ),
    GlobalSearchEntry(
      id: 'prt_announcements',
      title: 'Announcements',
      breadcrumb: 'Support & Comms → Announcements',
      route: '/platform/announcements',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.campaign_rounded,
      permission: 'platform.notifications.read',
      keywords: 'broadcast circulars updates notices',
    ),
    GlobalSearchEntry(
      id: 'prt_notifications',
      title: 'Alerts & Notifications',
      breadcrumb: 'Support & Comms → Alerts & Notifications',
      route: '/platform/notifications',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.notifications_active_rounded,
      permission: 'platform.notifications.read',
      keywords: 'alerts system notifications warnings',
    ),
    GlobalSearchEntry(
      id: 'prt_users',
      title: 'Platform Users',
      breadcrumb: 'Governance & Security → Platform Users',
      route: '/platform/users',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.badge_rounded,
      permission: 'platform.users.read',
      keywords: 'staff admins team accounts users',
    ),
    GlobalSearchEntry(
      id: 'prt_roles',
      title: 'Roles & Permissions',
      breadcrumb: 'Governance & Security → Roles & Permissions → Roles',
      route: '/platform/roles?tab=0',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.verified_user_rounded,
      permission: 'platform.roles.read',
      keywords: 'rbac access control hierarchy matrix',
    ),
    GlobalSearchEntry(
      id: 'prt_roles_matrix',
      title: 'Assign Permissions Matrix',
      breadcrumb: 'Governance & Security → Roles & Permissions → Assign Permissions',
      route: '/platform/roles?tab=2',
      kind: 'Sub-tab',
      category: 'Screens & Tabs',
      icon: Icons.grid_on_rounded,
      permission: 'platform.roles.read',
    ),
    GlobalSearchEntry(
      id: 'prt_audit_logs',
      title: 'Audit Logs',
      breadcrumb: 'Governance & Security → Audit Logs',
      route: '/platform/audit-logs',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.policy_rounded,
      permission: 'platform.audit.read',
      keywords: 'security trail forensic activity',
    ),
    GlobalSearchEntry(
      id: 'prt_lookups',
      title: 'Lookup Management',
      breadcrumb: 'Infrastructure & Config → Lookup Management',
      route: '/platform/lookups',
      kind: 'Screen',
      category: 'Settings',
      icon: Icons.tune_rounded,
      permission: 'platform.configuration.read',
      keywords: 'enums master values dropdowns config',
    ),
    GlobalSearchEntry(
      id: 'prt_config',
      title: 'Global Configuration',
      breadcrumb: 'Infrastructure & Config → Global Configuration',
      route: '/platform/config',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.settings_suggest_rounded,
      permission: 'platform.configuration.read',
      keywords: 'settings timezone security email integrations dr',
    ),
    GlobalSearchEntry(
      id: 'prt_profile',
      title: 'My Profile, Zoom & Theme Preferences',
      breadcrumb: 'Account → Profile & Preferences',
      route: '/platform/profile',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.person_rounded,
      keywords: 'profile theme dark light color zoom 75% 100% scrollbar mfa password',
    ),
  ];
}

Future<List<GlobalSearchEntry>> queryPartnerLiveSearch(String query) async {
  final res = await ApiService().get(
    '/platform/global-search',
    query: {'q': query, 'limit': 5},
    useCache: false,
  );
  if (res['success'] != true || res['data'] is! Map) return const [];
  final data = res['data'] as Map;
  final items = data['items'];
  if (items is! List) return const [];
  final out = <GlobalSearchEntry>[];
  for (final raw in items) {
    if (raw is! Map) continue;
    final entityType = (raw['entity_type'] ?? '').toString();
    final route = (raw['route'] ?? '').toString();
    final title = (raw['title'] ?? '').toString();
    if (route.isEmpty || title.isEmpty) continue;
    final subtitle = (raw['subtitle'] ?? '').toString();
    final badge = (raw['badge'] ?? 'Record').toString();
    IconData icon = Icons.dataset_rounded;
    switch (entityType) {
      case 'institute':
        icon = Icons.apartment_rounded;
        break;
      case 'domain':
        icon = Icons.language_rounded;
        break;
      case 'platform_user':
        icon = Icons.person_outline_rounded;
        break;
      case 'role':
        icon = Icons.verified_user_outlined;
        break;
      case 'work_item':
        icon = Icons.task_alt_rounded;
        break;
      case 'lookup':
        icon = Icons.tune_rounded;
        break;
    }
    out.add(
      GlobalSearchEntry(
        id: 'live_${entityType}_${raw['id'] ?? title}',
        title: title,
        breadcrumb: subtitle.isNotEmpty ? subtitle : route,
        route: route,
        kind: badge,
        category: 'Live Records',
        icon: icon,
        status: raw['status']?.toString(),
        permission: raw['permission']?.toString(),
        isLiveEntity: true,
      ),
    );
  }
  return out;
}
