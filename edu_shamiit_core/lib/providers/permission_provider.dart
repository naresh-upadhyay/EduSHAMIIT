import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../services/api_service.dart';

/// Legacy permission key aliases so older code and newer 5-dimension keys resolve uniformly.
const Map<String, List<String>> _kLegacyPermissionAliases = {
  'attendance.view': ['attendance.screen.main.view', 'attendance.screen.main.read'],
  'attendance.edit': ['attendance.screen.main.update', 'attendance.screen.main.create', 'attendance.feature.mark_attendance'],
  'attendance.export': ['attendance.feature.export'],
  'live_chat.view': ['live_chat.screen.main.view', 'live_chat.screen.main.read'],
  'live_chat.reply': ['live_chat.feature.reply', 'live_chat.screen.main.update'],
  'live_chat.assign': ['live_chat.feature.assign_agent', 'live_chat.feature.manage_agents_teams'],
  'live_chat.manage_settings': ['live_chat.screen.main.tab.settings.view', 'live_chat.screen.main.tab.widget_setup.view'],
  'contact_queries.view': ['contact_management.screen.main.view', 'contact_management.screen.main.read'],
  'contact_queries.manage': ['contact_management.screen.main.update', 'contact_management.feature.assign'],
  'message_queue.view': ['notices.screen.main.tab.message_queue.view'],
  'message_queue.manage': ['notices.feature.send_mq', 'notices.feature.manage_mq_config'],
  'xp.view': ['leaderboard_xp.screen.main.view', 'leaderboard_xp.screen.main.read'],
  'xp.manage': ['leaderboard_xp.screen.main.update', 'leaderboard_xp.feature.award_xp'],
  'approvals.view': ['approvals.screen.main.view', 'approvals.screen.main.read'],
  'approvals.decide': ['approvals.feature.decide', 'approvals.screen.main.update'],
  'website_cms.view': ['website_cms.screen.main.view', 'website_cms.screen.main.read'],
  'website_cms.create': ['website_cms.screen.main.create'],
  'website_cms.update': ['website_cms.screen.main.update'],
  'website_cms.delete': ['website_cms.screen.main.delete'],
  'roles_permissions.feature.create_role': ['roles_permissions.screen.main.create'],
};

const Map<String, List<String>> _kPlatformPermissionAliases = {
  'platform.dashboard.screen.main.view': ['platform.dashboard.read'],
  'platform.dashboard.screen.main.read': ['platform.dashboard.read'],
  'platform.approvals.screen.main.view': ['platform.approvals.read'],
  'platform.approvals.screen.main.read': ['platform.approvals.read'],
  'platform.approvals.screen.main.update': ['platform.approvals.manage'],
  'platform.approvals.feature.decide': ['platform.approvals.manage'],
  'platform.ai.screen.main.view': ['platform.ai.use'],
  'platform.ai.screen.main.create': ['platform.ai.use'],
  'platform.ai.screen.main.read': ['platform.ai.use'],
  'platform.ai.screen.main.delete': ['platform.ai.use'],
  'platform.work.screen.main.view': ['platform.work.read'],
  'platform.work.screen.main.read': ['platform.work.read'],
  'platform.work.screen.main.create': ['platform.work.manage'],
  'platform.work.screen.main.update': ['platform.work.manage'],
  'platform.work.screen.main.delete': ['platform.work.manage'],
  'platform.calendar.screen.main.view': ['platform.calendar.read'],
  'platform.calendar.screen.main.read': ['platform.calendar.read'],
  'platform.calendar.screen.main.create': ['platform.calendar.manage'],
  'platform.calendar.screen.main.update': ['platform.calendar.manage'],
  'platform.calendar.screen.main.delete': ['platform.calendar.manage'],
  'platform.messages.screen.main.view': ['platform.messages.read'],
  'platform.messages.screen.main.create': ['platform.messages.read'],
  'platform.messages.screen.main.update': ['platform.messages.read'],
  'platform.messages.screen.main.delete': ['platform.messages.read'],
  'platform.institutes.screen.main.view': ['platform.institutes.read'],
  'platform.institutes.screen.register.view': ['platform.institutes.create'],
  'platform.institutes.screen.detail.view': ['platform.institutes.read'],
  'platform.institutes.feature.invite_admin': ['platform.institutes.update'],
  'platform.domains.screen.main.view': ['platform.domains.read'],
  'platform.domains.screen.main.create': ['platform.domains.manage'],
  'platform.domains.screen.main.update': ['platform.domains.manage'],
  'platform.domains.screen.main.delete': ['platform.domains.manage'],
  'platform.modules.screen.main.view': ['platform.modules.read'],
  'platform.modules.screen.main.create': ['platform.modules.manage'],
  'platform.modules.screen.main.update': ['platform.modules.manage'],
  'platform.modules.screen.main.delete': ['platform.modules.manage'],
  'platform.subscriptions.screen.main.view': ['platform.subscriptions.read'],
  'platform.subscriptions.screen.main.create': ['platform.subscriptions.manage', 'platform.billing.manage'],
  'platform.subscriptions.screen.main.update': ['platform.subscriptions.manage', 'platform.billing.manage'],
  'platform.subscriptions.screen.main.delete': ['platform.subscriptions.manage', 'platform.billing.manage'],
  'platform.analytics.screen.main.view': ['platform.analytics.read'],
  'platform.support.screen.main.view': ['platform.support.read'],
  'platform.support.screen.main.update': ['platform.support.approve'],
  'platform.tickets.screen.main.view': ['platform.tickets.read'],
  'platform.tickets.screen.main.create': ['platform.tickets.manage'],
  'platform.tickets.screen.main.update': ['platform.tickets.manage'],
  'platform.tickets.screen.main.delete': ['platform.tickets.manage'],
  'platform.announcements.screen.main.view': ['platform.notifications.read'],
  'platform.announcements.screen.main.read': ['platform.notifications.read'],
  'platform.announcements.screen.main.create': ['platform.notifications.manage'],
  'platform.announcements.screen.main.update': ['platform.notifications.manage'],
  'platform.announcements.screen.main.delete': ['platform.notifications.manage'],
  'platform.notifications.screen.main.view': ['platform.notifications.read'],
  'platform.notifications.screen.main.create': ['platform.notifications.manage'],
  'platform.notifications.screen.main.update': ['platform.notifications.manage'],
  'platform.notifications.screen.main.delete': ['platform.notifications.manage'],
  'platform.users.screen.main.view': ['platform.users.read'],
  'platform.users.screen.main.create': ['platform.users.manage'],
  'platform.users.screen.main.update': ['platform.users.manage'],
  'platform.users.screen.main.delete': ['platform.users.manage'],
  'platform.users.feature.bulk': ['platform.users.manage'],
  'platform.roles.screen.main.view': ['platform.roles.read'],
  'platform.roles.screen.main.tab.roles_list.view': ['platform.roles.read'],
  'platform.roles.screen.main.tab.hierarchy.view': ['platform.roles.read'],
  'platform.roles.screen.main.tab.assign_permissions.view': ['platform.roles.read'],
  'platform.roles.screen.main.tab.drafted_permissions.view': ['platform.roles.read'],
  'platform.roles.screen.main.tab.user_overrides.view': ['platform.roles.read'],
  'platform.roles.feature.simulate': ['platform.roles.read'],
  'platform.roles.screen.main.create': ['platform.roles.manage'],
  'platform.roles.screen.main.update': ['platform.roles.manage'],
  'platform.roles.screen.main.delete': ['platform.roles.manage'],
  'platform.roles.feature.publish': ['platform.roles.manage', 'platform.roles.screen.main.update'],
  'platform.roles.feature.clone': ['platform.roles.manage', 'platform.roles.screen.main.create'],
  'platform.roles.feature.rollback': ['platform.roles.manage', 'platform.roles.feature.publish'],
  'platform.roles.feature.manage_overrides': ['platform.roles.manage', 'platform.roles.screen.main.update'],
  'platform.compliance.screen.main.view': ['platform.compliance.read'],
  'platform.compliance.screen.main.create': ['platform.compliance.manage'],
  'platform.compliance.screen.main.update': ['platform.compliance.manage'],
  'platform.compliance.screen.main.delete': ['platform.compliance.manage'],
  'platform.audit.screen.main.view': ['platform.audit.read'],
  'platform.vault.screen.main.view': ['platform.vault.read'],
  'platform.vault.screen.main.create': ['platform.vault.manage'],
  'platform.vault.screen.main.update': ['platform.vault.manage'],
  'platform.vault.screen.main.delete': ['platform.vault.manage'],
  'platform.infra.screen.main.view': ['platform.security.read'],
  'platform.infra.feature.control_services': ['platform.security.manage'],
  'platform.apis.screen.main.view': ['platform.configuration.read'],
  'platform.apis.screen.main.create': ['platform.configuration.manage'],
  'platform.apis.screen.main.update': ['platform.configuration.manage'],
  'platform.data.screen.main.view': ['platform.data.read'],
  'platform.data.screen.main.create': ['platform.data.manage'],
  'platform.data.screen.main.update': ['platform.data.manage'],
  'platform.data.screen.main.delete': ['platform.data.manage'],
  'platform.lookups.screen.main.view': ['platform.lookups.manage', 'platform.configuration.read'],
  'platform.lookups.screen.main.read': ['platform.lookups.manage', 'platform.configuration.read'],
  'platform.lookups.screen.main.create': ['platform.lookups.manage'],
  'platform.lookups.screen.main.update': ['platform.lookups.manage'],
  'platform.lookups.screen.main.delete': ['platform.lookups.manage'],
  'platform.configuration.screen.main.view': ['platform.configuration.read'],
  'platform.configuration.screen.main.update': ['platform.configuration.manage'],
  'platform.website.screen.main.view': ['platform.configuration.read'],
  'platform.website.screen.main.create': ['platform.configuration.manage'],
  'platform.website.screen.main.update': ['platform.configuration.manage'],
  'platform.website.screen.main.delete': ['platform.configuration.manage'],
  'platform.dashboard.read': ['platform.dashboard.screen.main.view', 'platform.dashboard.screen.main.read'],
  'platform.ai.use': ['platform.ai.screen.main.view', 'platform.ai.screen.main.create'],
  'platform.work.read': ['platform.work.screen.main.view', 'platform.work.screen.main.read'],
  'platform.calendar.read': ['platform.calendar.screen.main.view', 'platform.calendar.screen.main.read'],
  'platform.messages.read': ['platform.messages.screen.main.view'],
  'platform.institutes.read': ['platform.institutes.screen.main.view', 'platform.institutes.screen.detail.view'],
  'platform.domains.read': ['platform.domains.screen.main.view'],
  'platform.modules.read': ['platform.modules.screen.main.view'],
  'platform.subscriptions.read': ['platform.subscriptions.screen.main.view'],
  'platform.analytics.read': ['platform.analytics.screen.main.view'],
  'platform.support.read': ['platform.support.screen.main.view'],
  'platform.tickets.read': ['platform.tickets.screen.main.view'],
  'platform.notifications.read': ['platform.notifications.screen.main.view', 'platform.announcements.screen.main.view'],
  'platform.users.read': ['platform.users.screen.main.view'],
  'platform.roles.read': ['platform.roles.screen.main.view'],
  'platform.compliance.read': ['platform.compliance.screen.main.view'],
  'platform.audit.read': ['platform.audit.screen.main.view'],
  'platform.vault.read': ['platform.vault.screen.main.view'],
  'platform.security.read': ['platform.infra.screen.main.view'],
  'platform.data.read': ['platform.data.screen.main.view'],
  'platform.configuration.read': ['platform.configuration.screen.main.view'],
};

/// Normalized slug helper shared across sidebar/tab/catalog permission matching.
String _normalizeRbacSlug(String raw) {
  return raw
      .toLowerCase()
      .replaceAll('&', '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
}

/// Dynamic effective permissions resolved for the signed-in user and active institute.
class PermissionState {
  final bool isLoading;
  final bool isLoaded;
  final String? roleId;
  final String roleName;
  final String roleCode;
  final String displayName;
  final bool isSystemRoot;
  final bool inheritPermissions;
  final String portalAccess;
  final String defaultScope;
  final int permVersion;
  final Set<String> allowedKeys;
  final Set<String> deniedKeys;
  final Map<String, String> scopesByKey;
  final Set<String> screens;
  final Set<String> tabs;
  final Set<String> features;
  final Set<String> routes;
  final Map<String, dynamic> crud;
  final String? activeInstituteId;
  final String? error;

  const PermissionState({
    this.isLoading = false,
    this.isLoaded = false,
    this.roleId,
    this.roleName = 'unknown',
    this.roleCode = '',
    this.displayName = '',
    this.isSystemRoot = false,
    this.inheritPermissions = false,
    this.portalAccess = 'ADMIN',
    this.defaultScope = 'SELF',
    this.permVersion = 1,
    this.allowedKeys = const {},
    this.deniedKeys = const {},
    this.scopesByKey = const {},
    this.screens = const {},
    this.tabs = const {},
    this.features = const {},
    this.routes = const {},
    this.crud = const {},
    this.activeInstituteId,
    this.error,
  });

  PermissionState copyWith({
    bool? isLoading,
    bool? isLoaded,
    String? roleId,
    String? roleName,
    String? roleCode,
    String? displayName,
    bool? isSystemRoot,
    bool? inheritPermissions,
    String? portalAccess,
    String? defaultScope,
    int? permVersion,
    Set<String>? allowedKeys,
    Set<String>? deniedKeys,
    Map<String, String>? scopesByKey,
    Set<String>? screens,
    Set<String>? tabs,
    Set<String>? features,
    Set<String>? routes,
    Map<String, dynamic>? crud,
    String? activeInstituteId,
    String? error,
  }) {
    return PermissionState(
      isLoading: isLoading ?? this.isLoading,
      isLoaded: isLoaded ?? this.isLoaded,
      roleId: roleId ?? this.roleId,
      roleName: roleName ?? this.roleName,
      roleCode: roleCode ?? this.roleCode,
      displayName: displayName ?? this.displayName,
      isSystemRoot: isSystemRoot ?? this.isSystemRoot,
      inheritPermissions: inheritPermissions ?? this.inheritPermissions,
      portalAccess: portalAccess ?? this.portalAccess,
      defaultScope: defaultScope ?? this.defaultScope,
      permVersion: permVersion ?? this.permVersion,
      allowedKeys: allowedKeys ?? this.allowedKeys,
      deniedKeys: deniedKeys ?? this.deniedKeys,
      scopesByKey: scopesByKey ?? this.scopesByKey,
      screens: screens ?? this.screens,
      tabs: tabs ?? this.tabs,
      features: features ?? this.features,
      routes: routes ?? this.routes,
      crud: crud ?? this.crud,
      activeInstituteId: activeInstituteId ?? this.activeInstituteId,
      error: error,
    );
  }

  factory PermissionState.fromJson(Map<String, dynamic> data, {String? activeInstituteId}) {
    Set<String> toSet(dynamic raw) {
      if (raw is Iterable) {
        return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet();
      }
      return {};
    }

    final rawScopes = data['scopes_by_key'];
    final Map<String, String> scopes = {};
    if (rawScopes is Map) {
      rawScopes.forEach((k, v) {
        if (k != null && v != null) scopes[k.toString()] = v.toString();
      });
    }

    final rawCrud = data['crud'];
    final Map<String, dynamic> crudMap = rawCrud is Map ? Map<String, dynamic>.from(rawCrud) : {};

    return PermissionState(
      isLoading: false,
      isLoaded: true,
      roleId: data['role_id']?.toString(),
      roleName: (data['role_name'] ?? 'unknown').toString(),
      roleCode: (data['role_code'] ?? '').toString(),
      displayName: (data['display_name'] ?? '').toString(),
      isSystemRoot: data['is_system_root'] == true,
      inheritPermissions: data['inherit_permissions'] == true,
      portalAccess: (data['portal_access'] ?? 'ADMIN').toString(),
      defaultScope: (data['default_scope'] ?? 'SELF').toString(),
      permVersion: int.tryParse((data['perm_version'] ?? 1).toString()) ?? 1,
      allowedKeys: toSet(data['allowed_keys']),
      deniedKeys: toSet(data['denied_keys']),
      scopesByKey: scopes,
      screens: toSet(data['screens']),
      tabs: toSet(data['tabs']),
      features: toSet(data['features']),
      routes: toSet(data['routes']),
      crud: crudMap,
      activeInstituteId: activeInstituteId,
      error: null,
    );
  }

  bool get hasCrossInstitutionAccess =>
      ApiService.isPlatformMode &&
      (isSystemRoot || canUseFeature('platform.feature.switch_institution'));

  /// Core permission check against canonical keys + legacy aliases.
  bool hasPermission(String permissionKey) {
    if (permissionKey.isEmpty) return false;
    if (isSystemRoot) return true;
    if (deniedKeys.contains(permissionKey)) return false;
    if (allowedKeys.contains(permissionKey)) return true;

    final aliases = _kLegacyPermissionAliases[permissionKey];
    if (aliases != null) {
      for (final alias in aliases) {
        if (!deniedKeys.contains(alias) && allowedKeys.contains(alias)) {
          return true;
        }
      }
    }
    return false;
  }

  bool hasAnyPermission(List<String> keys) {
    if (isSystemRoot) return true;
    for (final k in keys) {
      if (hasPermission(k)) return true;
    }
    return false;
  }

  bool hasAllPermissions(List<String> keys) {
    if (isSystemRoot) return true;
    for (final k in keys) {
      if (!hasPermission(k)) return false;
    }
    return true;
  }

  bool canViewScreen(String screenKeyOrPermission) {
    if (isSystemRoot) return true;
    final viewKey = screenKeyOrPermission.endsWith('.view')
        ? screenKeyOrPermission
        : '$screenKeyOrPermission.view';
    if (deniedKeys.contains(screenKeyOrPermission) ||
        deniedKeys.contains(viewKey)) {
      return false;
    }
    if (screens.contains(screenKeyOrPermission) || screens.contains(viewKey)) {
      return true;
    }
    return hasPermission(viewKey);
  }

  bool canViewTab(String tabKey) {
    if (isSystemRoot) return true;
    final viewKey = tabKey.endsWith('.view') ? tabKey : '$tabKey.view';
    if (deniedKeys.contains(tabKey) || deniedKeys.contains(viewKey)) {
      return false;
    }
    if (tabs.contains(tabKey) || tabs.contains(viewKey)) return true;
    return hasPermission(viewKey);
  }

  /// Checks sidebar sub-tab visibility using route-to-module mapping + label slug.
  bool canViewTabByRouteAndLabel(String baseRoute, String label) {
    if (isSystemRoot || !isLoaded) return true;
    if (!canAccessRoute(baseRoute)) return false;

    const routePrefixes = <String, String>{
      '/admin/roles': 'roles_permissions.screen.main.tab.',
      '/admin/live-chat': 'live_chat.screen.main.tab.',
      '/admin/contact-queries': 'contact_management.screen.main.tab.',
      '/admin/announcements': 'notices.screen.main.tab.',
      '/admin/notices': 'notices.screen.main.tab.',
      '/admin/config': 'system_config.screen.main.tab.',
      '/admin/modules': 'modules_mgmt.screen.main.tab.',
      '/admin/attendance': 'attendance.screen.main.tab.',
      '/admin/live-classes': 'live_classes.screen.main.tab.',
      '/admin/library': 'library_catalog.screen.main.tab.',
      '/admin/hostel': 'hostel_mgmt.screen.main.tab.',
      '/admin/visitors': 'visitors.screen.main.tab.',
      '/admin/inventory': 'inventory.screen.main.tab.',
      '/admin/campus': 'campus.screen.main.tab.',
      '/admin/exams': 'exam_system.screen.list.tab.',
      '/admin/results-assessment': 'results_assessment.screen.main.tab.',
      '/admin/leaderboard-xp': 'leaderboard_xp.screen.main.tab.',
      '/admin/work': 'work_management.screen.main.tab.',
      '/admin/classes': 'classes.screen.main.tab.',
      '/admin/fleet': 'bus_tracking.screen.vehicles.tab.',
      '/admin/driver-management': 'bus_tracking.screen.drivers.tab.',
      '/admin/route-management': 'bus_tracking.screen.routes.tab.',
      '/admin/finance': 'fee_management.screen.finance_suite.tab.',
      '/admin/website': 'website_cms.screen.main.tab.',
    };

    final prefix = routePrefixes[baseRoute.split('?').first];
    if (prefix == null) return true;

    final rawSlug = _normalizeRbacSlug(label);

    const slugAliases = <String, List<String>>{
      'chatbot_ai_settings': ['ai_assistant'],
      'reports_analytics': ['reports'],
      'roles': ['roles_list', 'roles'],
      'role_hierarchy': ['hierarchy', 'role_hierarchy'],
      'assign_permissions': ['assign_permissions'],
      'drafted_permissions': ['drafted_permissions'],
      'user_overrides': ['user_overrides'],
      'p_l_statement': ['pnl_statement'],
      'pl_statement': ['pnl_statement'],
      'general_ledger': ['general_ledger'],
      'revenue_dues': ['revenue_dues'],
      'expenses_payroll': ['expenses_payroll'],
      'budgets_forecast': ['budgets_forecast'],
      'cms_dashboard': ['cms_dashboard'],
      'pages': ['pages'],
      'page_builder': ['page_builder'],
      'content_management': ['content_management'],
      'news_events_announcements': ['news_announcements'],
      'news_events_announcement_categories': ['news_announcement_categories'],
      'news_events_announcement_details': ['news_announcement_details'],
      'news_events_achievements': ['news_achievements'],
      'news_events_achievement_categories': ['news_achievement_categories'],
      'news_events_achievement_levels': ['news_achievement_levels'],
      'news_events_achievement_gallery': ['news_achievement_gallery'],
      'news_events_achievement_settings': ['news_achievement_settings'],
      'achievement_birthday_settings': ['news_achievement_settings'],
      'media_library': ['media_library'],
      'navigation_menus': ['navigation_menus'],
      'theme_branding': ['theme_branding'],
      'forms_enquiries': ['forms_enquiries'],
      'seo_analytics': ['seo_analytics'],
    };

    final candidates = <String>[rawSlug, ...?slugAliases[rawSlug]];
    for (final s in candidates) {
      if (deniedKeys.contains('$prefix$s.view')) return false;
    }

    final hasScreenTabs = tabs.any((t) => t.startsWith(prefix));
    if (!hasScreenTabs) {
      // Allow explicit tab grants or fallback when the screen has no per-tab split
      for (final s in candidates) {
        if (allowedKeys.contains('$prefix$s.view')) return true;
      }
      return true;
    }

    for (final s in candidates) {
      if (tabs.contains('$prefix$s.view') || allowedKeys.contains('$prefix$s.view')) {
        return true;
      }
    }
    return false;
  }

  /// First permitted route from a prioritized list (fixes redirects after granting permissions).
  String? firstPermittedRoute(List<String> candidates) {
    if (isSystemRoot) return candidates.isNotEmpty ? candidates.first : '/admin/dashboard';
    if (!isLoaded) return null;
    for (final c in candidates) {
      if (canAccessRoute(c)) return c;
    }
    for (final r in routes) {
      if (r.startsWith('/admin/') && !r.contains(':') && canAccessRoute(r)) {
        return r;
      }
    }
    return null;
  }

  bool canUseFeature(String featureKey) {
    if (isSystemRoot) return true;
    if (features.contains(featureKey)) return true;
    return hasPermission(featureKey);
  }

  bool _canCrud(String screenKey, String action) {
    if (isSystemRoot) return true;
    final key = screenKey.endsWith('.$action') ? screenKey : '$screenKey.$action';
    if (hasPermission(key)) return true;

    final entry = crud[screenKey];
    if (entry is List) {
      return entry.map((e) => e.toString().toLowerCase()).contains(action);
    } else if (entry is Map) {
      return entry[action] == true;
    }
    return false;
  }

  bool canCreate(String screenKey) => _canCrud(screenKey, 'create');
  bool canRead(String screenKey) => _canCrud(screenKey, 'read');
  bool canUpdate(String screenKey) => _canCrud(screenKey, 'update');
  bool canDelete(String screenKey) => _canCrud(screenKey, 'delete');

  String scopeFor(String permissionKey) {
    if (isSystemRoot) return 'ALL_INSTITUTES';
    return scopesByKey[permissionKey] ?? defaultScope;
  }

  /// Dynamic route matcher supporting exact routes, parameterized routes (`/:id`),
  /// and nested sub-paths (e.g. `/admin/hr/policies` or `/admin/inventory/...`).
  bool canAccessRoute(String route) {
    if (isSystemRoot) return true;
    if (!isLoaded) return false;

    final clean = route.split('?').first.split('#').first.trim();
    if (clean.isEmpty || clean == '/') return true;
    final norm = clean.endsWith('/') && clean.length > 1 ? clean.substring(0, clean.length - 1) : clean;

    // Enforce dedicated screen permissions for LMS Studio vs LMS Course Catalog
    // so users with only Course Catalog access cannot inherit Studio via `/admin/lms/` prefix.
    if (norm == '/admin/lms/studio' ||
        norm == '/admin/lms/content-health' ||
        norm == '/admin/lms/content-library' ||
        norm == '/admin/lms/question-bank' ||
        norm == '/admin/lms/paper-builder' ||
        norm == '/admin/lms/assignments' ||
        norm == '/admin/lms/enrolments' ||
        norm == '/admin/lms/discussions') {
      return canViewScreen('lms.screen.studio.view') ||
          routes.contains('/admin/lms/studio');
    }
    if (norm == '/admin/lms/reports' || norm.startsWith('/admin/lms/reports/')) {
      return canViewScreen('lms.screen.reports.view') ||
          canViewScreen('lms.screen.studio.view') ||
          routes.contains('/admin/lms/reports');
    }
    if (norm == '/admin/lms') {
      return routes.contains('/admin/lms') ||
          canViewScreen('lms.screen.home.view');
    }

    if (routes.contains(norm)) return true;

    final pathSegs = norm.split('/').where((s) => s.isNotEmpty).toList();
    for (final pattern in routes) {
      final pNorm = pattern.endsWith('/') && pattern.length > 1
          ? pattern.substring(0, pattern.length - 1)
          : pattern;
      if (pNorm == norm) return true;

      final pSegs = pNorm.split('/').where((s) => s.isNotEmpty).toList();
      // Exact length match with :param wildcards (e.g. /admin/exams/review/:id)
      if (pSegs.length == pathSegs.length) {
        bool segMatch = true;
        for (int i = 0; i < pSegs.length; i++) {
          if (pSegs[i].startsWith(':') || pSegs[i] == '*') continue;
          if (pSegs[i] != pathSegs[i]) {
            segMatch = false;
            break;
          }
        }
        if (segMatch) return true;
      }

      // Allow child sub-routes of non-parameterized module roots when not mapped separately
      if (pSegs.length >= 2 &&
          !pNorm.contains(':') &&
          norm.startsWith('$pNorm/')) {
        return true;
      }
    }

    // Aliases for legacy sub-routes mapped to parent module route
    if (norm == '/admin/stops' || norm == '/admin/trips-schedule') {
      return routes.contains('/admin/route-management');
    }
    if (norm == '/admin/students') {
      return routes.contains('/admin/users');
    }
    if (norm == '/student/alerts-notifications') {
      return routes.contains('/student/notifications') ||
          routes.contains('/student/alerts-notifications');
    }
    return false;
  }
}

class PermissionNotifier extends StateNotifier<PermissionState> {
  PermissionNotifier() : super(const PermissionState());

  Future<bool> loadFromCache({String? userId, String? instituteId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = userId ?? _extractUserIdFromPrefs(prefs);
      final sid = instituteId ??
          prefs.getString('selected_institute_id') ??
          prefs.getString('institute_id') ??
          '';
      if (uid.isEmpty) return false;

      final cached = prefs.getString('rbac_perms_${uid}_$sid');
      if (cached == null || cached.isEmpty) return false;
      final decoded = jsonDecode(cached);
      if (decoded is Map<String, dynamic>) {
        state = PermissionState.fromJson(decoded, activeInstituteId: sid);
        return true;
      }
    } catch (e) {
      debugPrint('[PermissionNotifier] Cache load skipped: $e');
    }
    return false;
  }

  Future<void> fetchPermissions({String? instituteId, bool silent = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('platform_auth_token') ??
          prefs.getString('auth_token');
      if (token == null || token.isEmpty) return;

      final sid = instituteId ??
          prefs.getString('selected_institute_id') ??
          prefs.getString('institute_id') ??
          '';

      if (!silent) {
        state = state.copyWith(isLoading: true, error: null);
      }

      final uri = Uri.parse('${AppConfig.apiBaseUrl}/auth/my-permissions').replace(
        queryParameters: sid.isNotEmpty ? {'institute_id': sid} : null,
      );

      final response = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $token',
              if (sid.isNotEmpty) 'X-Institute-Id': sid,
            },
          )
          .timeout(AppConfig.apiTimeout);

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map<String, dynamic> && body['success'] == true && body['data'] is Map<String, dynamic>) {
          final data = body['data'] as Map<String, dynamic>;
          state = PermissionState.fromJson(data, activeInstituteId: sid);
          final uid = _extractUserIdFromPrefs(prefs);
          if (uid.isNotEmpty) {
            await prefs.setString('rbac_perms_${uid}_$sid', jsonEncode(data));
          }
          return;
        }
      }
      state = state.copyWith(isLoading: false, error: 'Failed to load permissions (${response.statusCode})');
    } catch (e) {
      debugPrint('[PermissionNotifier] fetchPermissions error: $e');
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void clear() {
    state = const PermissionState();
  }

  String _extractUserIdFromPrefs(SharedPreferences prefs) {
    try {
      final raw = prefs.getString('user_data');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return (decoded['id'] ?? '').toString();
        }
      }
    } catch (_) {}
    return '';
  }
}

final permissionProvider =
    StateNotifierProvider<PermissionNotifier, PermissionState>((ref) {
  return PermissionNotifier();
});

/// Bumped whenever `ApiService.platformUser` changes so UI & `PermissionGate`
/// rebuild immediately after Partner role/override publishes or login/restore.
final platformRbacTickProvider = StateProvider<int>((ref) => 0);

/// Holds the active platform/partner RBAC user map for reactive `UnifiedRbacAccessor` rebuilds.
final platformUserRbacProvider = StateProvider<Map<String, dynamic>?>((ref) => null);

/// 5-Dimension RBAC evaluator for Partner & Platform Console (`edu_shamiit_partners`
/// and shared screens running with `ApiService.isPlatformMode == true`).
class PlatformRbacHelper {
  final Map<String, dynamic>? user;
  final bool isPlatformOwner;
  final bool isRootPlatformOwner;
  final bool isPartnerScoped;
  final Set<String> allowedKeys;
  final Set<String> deniedKeys;
  final Set<String> screens;
  final Set<String> tabs;
  final Set<String> features;
  final Set<String> routes;
  final Map<String, dynamic> crud;
  final Map<String, String> scopesByKey;
  final String defaultScope;

  const PlatformRbacHelper._({
    required this.user,
    required this.isPlatformOwner,
    required this.isRootPlatformOwner,
    required this.isPartnerScoped,
    required this.allowedKeys,
    required this.deniedKeys,
    required this.screens,
    required this.tabs,
    required this.features,
    required this.routes,
    required this.crud,
    required this.scopesByKey,
    required this.defaultScope,
  });

  factory PlatformRbacHelper.fromUser(Map<String, dynamic>? rawUser) {
    Set<String> toSet(dynamic raw) {
      if (raw is Iterable) {
        return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet();
      }
      return {};
    }

    if (rawUser == null) {
      return const PlatformRbacHelper._(
        user: null,
        isPlatformOwner: false,
        isRootPlatformOwner: false,
        isPartnerScoped: false,
        allowedKeys: {},
        deniedKeys: {},
        screens: {},
        tabs: {},
        features: {},
        routes: {},
        crud: {},
        scopesByKey: {},
        defaultScope: 'PARTNER',
      );
    }

    final isOwner = rawUser['is_platform_owner'] == true;
    final hasPartner = (rawUser['partner_id'] ?? '').toString().trim().isNotEmpty;
    final isRoot = rawUser['is_root_platform_owner'] == true || (isOwner && !hasPartner);
    final rawScopes = rawUser['scopes_by_key'];
    final Map<String, String> scopes = {};
    if (rawScopes is Map) {
      rawScopes.forEach((k, v) {
        if (k != null && v != null) scopes[k.toString()] = v.toString();
      });
    }
    final rawCrud = rawUser['crud'];
    final Map<String, dynamic> crudMap =
        rawCrud is Map ? Map<String, dynamic>.from(rawCrud) : {};

    return PlatformRbacHelper._(
      user: rawUser,
      isPlatformOwner: isOwner,
      isRootPlatformOwner: isRoot,
      isPartnerScoped: hasPartner && !isRoot,
      allowedKeys: {
        ...toSet(rawUser['allowed_keys']),
        ...toSet(rawUser['permissions']),
      },
      deniedKeys: {
        ...toSet(rawUser['denied_keys']),
        ...toSet(rawUser['denied_permissions']),
      },
      screens: toSet(rawUser['screens']),
      tabs: toSet(rawUser['tabs']),
      features: toSet(rawUser['features']),
      routes: toSet(rawUser['routes']),
      crud: crudMap,
      scopesByKey: scopes,
      defaultScope:
          (rawUser['default_scope'] ?? (hasPartner ? 'PARTNER' : 'PLATFORM'))
              .toString(),
    );
  }

  bool get _hasWildcardRoot => isRootPlatformOwner || (isPlatformOwner && !isPartnerScoped);

  bool hasPermission(String permissionKey) {
    if (permissionKey.isEmpty) return false;
    if (_hasWildcardRoot) return true;
    if (deniedKeys.contains(permissionKey)) return false;
    if (allowedKeys.contains(permissionKey)) return true;
    final aliases = _kPlatformPermissionAliases[permissionKey];
    if (aliases != null) {
      for (final a in aliases) {
        if (!deniedKeys.contains(a) && allowedKeys.contains(a)) return true;
      }
    }
    return false;
  }

  bool hasAnyPermission(List<String> keys) {
    if (_hasWildcardRoot) return true;
    for (final k in keys) {
      if (hasPermission(k)) return true;
    }
    return false;
  }

  bool hasAllPermissions(List<String> keys) {
    if (_hasWildcardRoot) return true;
    for (final k in keys) {
      if (!hasPermission(k)) return false;
    }
    return true;
  }

  bool canViewScreen(String screenOrPerm) {
    if (_hasWildcardRoot) return true;
    final viewKey = screenOrPerm.endsWith('.view') ? screenOrPerm : '$screenOrPerm.view';
    if (deniedKeys.contains(screenOrPerm) || deniedKeys.contains(viewKey)) {
      return false;
    }
    if (screens.contains(screenOrPerm) || screens.contains(viewKey)) {
      return true;
    }
    return hasPermission(viewKey);
  }

  bool canViewTab(String tabOrPerm) {
    if (_hasWildcardRoot) return true;
    final viewKey = tabOrPerm.endsWith('.view') ? tabOrPerm : '$tabOrPerm.view';
    if (deniedKeys.contains(tabOrPerm) || deniedKeys.contains(viewKey)) {
      return false;
    }
    if (tabs.contains(tabOrPerm) || tabs.contains(viewKey)) return true;
    return hasPermission(viewKey);
  }

  bool _canCrud(String screenKey, String action) {
    if (_hasWildcardRoot) return true;
    final key = screenKey.endsWith('.$action') ? screenKey : '$screenKey.$action';
    if (deniedKeys.contains(key)) return false;
    if (hasPermission(key)) return true;
    final entry = crud[screenKey];
    if (entry is List) {
      return entry.map((e) => e.toString().toLowerCase()).contains(action);
    } else if (entry is Map) {
      return entry[action] == true;
    }
    return false;
  }

  bool canCreate(String screenKey) => _canCrud(screenKey, 'create');
  bool canRead(String screenKey) => _canCrud(screenKey, 'read');
  bool canUpdate(String screenKey) => _canCrud(screenKey, 'update');
  bool canDelete(String screenKey) => _canCrud(screenKey, 'delete');

  bool canUseFeature(String featureKey) {
    if (_hasWildcardRoot) return true;
    if (deniedKeys.contains(featureKey)) return false;
    if (features.contains(featureKey)) return true;
    return hasPermission(featureKey);
  }

  /// Check sidebar/route accessibility across all Partner routes (including sub-tabs).
  bool canAccessRoute(String rawRoute) {
    if (_hasWildcardRoot) return true;
    if (user == null) return false;

    final uri = Uri.tryParse(rawRoute);
    final path = (uri?.path ?? rawRoute.split('?').first).trim();
    if (path.isEmpty || path == '/' || path == '/platform/profile' || path == '/platform/security') {
      return true;
    }
    final norm = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;

    final tabParam = int.tryParse(uri?.queryParameters['tab'] ?? '');
    if (norm == '/platform/roles' && tabParam != null) {
      const roleTabs = [
        'platform.roles.screen.main.tab.roles_list.view',
        'platform.roles.screen.main.tab.hierarchy.view',
        'platform.roles.screen.main.tab.assign_permissions.view',
        'platform.roles.screen.main.tab.drafted_permissions.view',
        'platform.roles.screen.main.tab.user_overrides.view',
      ];
      if (tabParam >= 0 && tabParam < roleTabs.length) {
        return canViewTab(roleTabs[tabParam]) ||
            hasPermission('platform.roles.screen.main.view');
      }
    }
    if (norm == '/platform/modules' && tabParam != null) {
      const modTabs = [
        'platform.modules.screen.main.tab.all_modules.view',
        'platform.modules.screen.main.tab.module_categories.view',
        'platform.modules.screen.main.tab.assign_modules.view',
        'platform.modules.screen.main.tab.module_requests.view',
      ];
      if (tabParam >= 0 && tabParam < modTabs.length) {
        return canViewTab(modTabs[tabParam]);
      }
    }
    if (norm == '/platform/work' && tabParam != null) {
      const workTabs = [
        'platform.work.screen.main.tab.board.view',
        'platform.work.screen.main.tab.list.view',
        'platform.work.screen.main.tab.backlog.view',
        'platform.work.screen.main.tab.sprints.view',
        'platform.work.screen.main.tab.team.view',
      ];
      if (tabParam >= 0 && tabParam < workTabs.length) {
        return canViewTab(workTabs[tabParam]);
      }
    }

    const exactPermByRoute = <String, String>{
      '/platform/dashboard': 'platform.dashboard.screen.main.view',
      '/platform/approvals': 'platform.approvals.screen.main.view',
      '/platform/ai-chat': 'platform.ai.screen.main.view',
      '/platform/work': 'platform.work.screen.main.view',
      '/platform/work/board': 'platform.work.screen.main.tab.board.view',
      '/platform/work/list': 'platform.work.screen.main.tab.list.view',
      '/platform/work/backlog': 'platform.work.screen.main.tab.backlog.view',
      '/platform/work/sprints': 'platform.work.screen.main.tab.sprints.view',
      '/platform.work/team': 'platform.work.screen.main.tab.team.view',
      '/platform/work/team': 'platform.work.screen.main.tab.team.view',
      '/platform/calendar': 'platform.calendar.screen.main.view',
      '/platform/messages': 'platform.messages.screen.main.view',
      '/platform/institutes': 'platform.institutes.screen.main.view',
      '/platform/institutes/register': 'platform.institutes.screen.register.view',
      '/platform/domains': 'platform.domains.screen.main.view',
      '/platform/modules': 'platform.modules.screen.main.view',
      '/platform/subscriptions/plans': 'platform.subscriptions.screen.main.tab.plans.view',
      '/platform/subscriptions': 'platform.subscriptions.screen.main.view',
      '/platform/billing': 'platform.subscriptions.screen.main.tab.billing_invoices.view',
      '/platform/analytics': 'platform.analytics.screen.main.view',
      '/platform/analytics/revenue': 'platform.analytics.screen.main.tab.revenue.view',
      '/platform/analytics/usage': 'platform.analytics.screen.main.tab.usage.view',
      '/platform/support-sessions': 'platform.support.screen.main.view',
      '/platform/tickets': 'platform.tickets.screen.main.view',
      '/platform/support': 'platform.tickets.screen.main.view',
      '/platform/announcements': 'platform.announcements.screen.main.view',
      '/platform/notifications': 'platform.notifications.screen.main.view',
      '/platform/users': 'platform.users.screen.main.view',
      '/platform/roles': 'platform.roles.screen.main.view',
      '/platform/roles/matrix': 'platform.roles.screen.main.tab.assign_permissions.view',
      '/platform/compliance': 'platform.compliance.screen.main.view',
      '/platform/compliance/documents': 'platform.compliance.screen.main.tab.documents.view',
      '/platform/compliance/agreements': 'platform.compliance.screen.main.tab.agreements.view',
      '/platform/compliance/data-requests': 'platform.compliance.screen.main.tab.data_requests.view',
      '/platform/compliance/retention': 'platform.compliance.screen.main.tab.retention.view',
      '/platform/compliance/governance': 'platform.compliance.screen.main.tab.governance.view',
      '/platform/audit-logs': 'platform.audit.screen.main.view',
      '/platform/vault': 'platform.vault.screen.main.view',
      '/platform/infra': 'platform.infra.screen.main.view',
      '/platform/apis': 'platform.apis.screen.main.view',
      '/platform/data-management': 'platform.data.screen.main.view',
      '/platform/backups': 'platform.data.screen.main.tab.backups.view',
      '/platform/data-management/deletions': 'platform.data.screen.main.tab.deletions.view',
      '/platform/data-management/integrity': 'platform.data.screen.main.tab.integrity.view',
      '/platform/lookups': 'platform.lookups.screen.main.view',
      '/platform/config': 'platform.configuration.screen.main.view',
      '/platform/website': 'platform.website.screen.main.view',
    };

    final reqPerm = exactPermByRoute[norm];
    if (reqPerm != null) {
      return hasPermission(reqPerm);
    }
    if (norm.startsWith('/platform/institutes/')) {
      return hasPermission('platform.institutes.screen.detail.view') ||
          hasPermission('platform.institutes.read');
    }
    if (norm.startsWith('/platform/support-sessions/')) {
      return hasPermission('platform.support.screen.main.view');
    }
    if (routes.contains(norm)) return true;
    return false;
  }

  /// Resolves the first permitted route for a Partner user (never bounces after permission grant).
  String firstPermittedRoute({List<String>? candidates}) {
    final ordered = candidates ??
        const [
          '/platform/dashboard',
          '/platform/institutes',
          '/platform/domains',
          '/platform/modules',
          '/platform/modules?tab=0',
          '/platform/modules?tab=1',
          '/platform/modules?tab=2',
          '/platform/modules?tab=3',
          '/platform/subscriptions',
          '/platform/subscriptions/plans',
          '/platform/billing',
          '/platform/analytics',
          '/platform/analytics/revenue',
          '/platform/analytics/usage',
          '/platform/support-sessions',
          '/platform/tickets',
          '/platform/announcements',
          '/platform/notifications',
          '/platform/users',
          '/platform/roles?tab=0',
          '/platform/roles?tab=1',
          '/platform/roles?tab=2',
          '/platform/roles?tab=3',
          '/platform/roles?tab=4',
          '/platform/compliance/documents',
          '/platform/compliance/agreements',
          '/platform/compliance/data-requests',
          '/platform/compliance/retention',
          '/platform/compliance/governance',
          '/platform/audit-logs',
          '/platform/data-management',
          '/platform/backups',
          '/platform/data-management/deletions',
          '/platform/data-management/integrity',
          '/platform/lookups',
          '/platform/config',
          '/platform/website',
          '/platform/work/board',
          '/platform/work/list',
          '/platform/work/backlog',
          '/platform/work/sprints',
          '/platform/work/team',
          '/platform/calendar',
          '/platform/messages',
          '/platform/approvals',
          '/platform/ai-chat',
          '/platform/profile',
        ];
    for (final r in ordered) {
      if (canAccessRoute(r)) return r;
    }
    return '/platform/profile';
  }
}

/// Unified read accessor so shared screens inside `edu_shamiit_core` respect
/// whichever portal mode (`ApiService.isPlatformMode` vs Institute Admin) is active.
class UnifiedRbacAccessor {
  final PermissionState admin;
  final PlatformRbacHelper platform;
  final bool isPlatformMode;

  const UnifiedRbacAccessor._({
    required this.admin,
    required this.platform,
    required this.isPlatformMode,
  });

  factory UnifiedRbacAccessor.read(WidgetRef ref) {
    final isPlat = ApiService.isPlatformMode;
    final pUser = ref.read(platformUserRbacProvider) ?? ApiService.platformUser;
    return UnifiedRbacAccessor._(
      admin: ref.read(permissionProvider),
      platform: PlatformRbacHelper.fromUser(pUser),
      isPlatformMode: isPlat,
    );
  }

  factory UnifiedRbacAccessor.watch(WidgetRef ref) {
    final isPlat = ApiService.isPlatformMode;
    ref.watch(platformRbacTickProvider);
    final pUser = ref.watch(platformUserRbacProvider) ?? ApiService.platformUser;
    return UnifiedRbacAccessor._(
      admin: ref.watch(permissionProvider),
      platform: PlatformRbacHelper.fromUser(pUser),
      isPlatformMode: isPlat,
    );
  }

  bool get isSystemRoot => isPlatformMode ? platform.isRootPlatformOwner : admin.isSystemRoot;

  bool canViewScreen(String screenKey) =>
      isPlatformMode ? platform.canViewScreen(screenKey) : admin.canViewScreen(screenKey);

  bool hasPermission(String adminKey, {String? platformKey}) {
    if (isPlatformMode) {
      return platform.hasPermission(platformKey ?? adminKey);
    }
    return admin.hasPermission(adminKey);
  }

  bool hasAny(List<String> keys) =>
      isPlatformMode ? platform.hasAnyPermission(keys) : admin.hasAnyPermission(keys);

  bool canViewTab(String tabKey) =>
      isPlatformMode ? platform.canViewTab(tabKey) : admin.canViewTab(tabKey);

  bool canCreate(String screenKey) =>
      isPlatformMode ? platform.canCreate(screenKey) : admin.canCreate(screenKey);

  bool canRead(String screenKey) =>
      isPlatformMode ? platform.canRead(screenKey) : admin.canRead(screenKey);

  bool canUpdate(String screenKey) =>
      isPlatformMode ? platform.canUpdate(screenKey) : admin.canUpdate(screenKey);

  bool canDelete(String screenKey) =>
      isPlatformMode ? platform.canDelete(screenKey) : admin.canDelete(screenKey);

  bool canUseFeature(String featureKey) =>
      isPlatformMode ? platform.canUseFeature(featureKey) : admin.canUseFeature(featureKey);
}
