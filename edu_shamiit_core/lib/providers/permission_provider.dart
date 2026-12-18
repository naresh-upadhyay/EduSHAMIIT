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
};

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
    if (screens.contains(screenKeyOrPermission)) return true;
    if (screenKeyOrPermission.endsWith('.view')) {
      return hasPermission(screenKeyOrPermission);
    }
    return hasPermission('$screenKeyOrPermission.view');
  }

  bool canViewTab(String tabKey) {
    if (isSystemRoot) return true;
    if (tabs.contains(tabKey)) return true;
    if (tabKey.endsWith('.view')) {
      return hasPermission(tabKey);
    }
    return hasPermission('$tabKey.view');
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
    };

    final prefix = routePrefixes[baseRoute.split('?').first];
    if (prefix == null) return true;

    final rawSlug = label
        .toLowerCase()
        .replaceAll('&', '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');

    const slugAliases = <String, List<String>>{
      'chatbot_ai_settings': ['ai_assistant'],
      'reports_analytics': ['reports'],
      'roles': ['roles_list', 'roles'],
      'role_hierarchy': ['hierarchy', 'role_hierarchy'],
      'assign_permissions': ['assign_permissions'],
      'drafted_permissions': ['drafted_permissions'],
    };

    final candidates = <String>[rawSlug, ...?slugAliases[rawSlug]];
    for (final s in candidates) {
      if (deniedKeys.contains('$prefix$s.view')) return false;
    }

    final hasScreenTabs = tabs.any((t) => t.startsWith(prefix));
    if (!hasScreenTabs) return true;

    for (final s in candidates) {
      if (tabs.contains('$prefix$s.view')) return true;
    }
    return false;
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
