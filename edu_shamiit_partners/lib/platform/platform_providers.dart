import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/utils/storage_quota_guard.dart';

/// Holds authenticated Platform Owner / Internal SaaS Staff state,
/// completely isolated from Institute Admin ERP RBAC.
class PlatformAuthState {
  final bool isLoading;
  final bool isAuthenticated;
  final bool mfaRequired;
  final String? mfaToken;
  final String? token;
  final String? sessionId;
  final Map<String, dynamic>? user;
  final Set<String> permissions;
  final bool isPlatformOwner;
  final bool isRootPlatformOwner;
  final String? error;

  const PlatformAuthState({
    this.isLoading = false,
    this.isAuthenticated = false,
    this.mfaRequired = false,
    this.mfaToken,
    this.token,
    this.sessionId,
    this.user,
    this.permissions = const {},
    this.isPlatformOwner = false,
    this.isRootPlatformOwner = false,
    this.error,
  });

  bool get isPartnerScoped =>
      (user?['partner_id'] ?? '').toString().trim().isNotEmpty &&
      !isRootPlatformOwner;

  PlatformRbacHelper get rbac {
    if (user == null && !isPlatformOwner && !isRootPlatformOwner && permissions.isEmpty) {
      return PlatformRbacHelper.fromUser(null);
    }
    return PlatformRbacHelper.fromUser({
      ...?user,
      if (isPlatformOwner && user?['is_platform_owner'] == null)
        'is_platform_owner': true,
      if (isRootPlatformOwner && user?['is_root_platform_owner'] == null)
        'is_root_platform_owner': true,
      if (permissions.isNotEmpty && user?['permissions'] == null)
        'permissions': permissions.toList(),
    });
  }

  bool hasPermission(String key) => rbac.hasPermission(key);

  bool hasAnyPermission(List<String> keys) => rbac.hasAnyPermission(keys);

  bool canViewScreen(String screenOrPerm) => rbac.canViewScreen(screenOrPerm);

  bool canViewTab(String tabOrPerm) => rbac.canViewTab(tabOrPerm);

  bool canCreate(String screenKey) => rbac.canCreate(screenKey);

  bool canRead(String screenKey) => rbac.canRead(screenKey);

  bool canUpdate(String screenKey) => rbac.canUpdate(screenKey);

  bool canDelete(String screenKey) => rbac.canDelete(screenKey);

  bool canUseFeature(String featureKey) => rbac.canUseFeature(featureKey);

  bool canAccessRoute(String route) => rbac.canAccessRoute(route);

  String firstPermittedRoute({List<String>? candidates}) =>
      rbac.firstPermittedRoute(candidates: candidates);

  String get fullName => (user?['full_name'] ?? 'Platform Admin').toString();
  String get email => (user?['email'] ?? '').toString();
  String get primaryRoleName {
    final roles = user?['roles'] as List<dynamic>? ?? [];
    if (roles.isNotEmpty) {
      final raw = (roles.first['display_name'] ?? roles.first['code'] ?? 'Platform Staff').toString();
      if (isPartnerScoped && raw.toLowerCase().contains('platform owner')) {
        return 'Partner Owner';
      }
      return raw;
    }
    if (isPartnerScoped) return isPlatformOwner ? 'Partner Owner' : 'Partner Staff';
    return isPlatformOwner ? 'Platform Owner' : 'Platform Staff';
  }
}

class PlatformAuthNotifier extends StateNotifier<PlatformAuthState> {
  final Ref? _ref;
  Future<void>? _restoreFuture;
  bool _isLoggingOut = false;

  PlatformAuthNotifier([this._ref]) : super(const PlatformAuthState()) {
    restore();
  }

  Future<void> restore() {
    _restoreFuture ??= _doRestore();
    return _restoreFuture!;
  }

  Future<void> _doRestore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('platform_auth_token');
      final userJson = prefs.getString('platform_user_json');
      if (token == null || token.isEmpty || userJson == null) return;
      ApiService.isPlatformMode = true;

      final user = jsonDecode(userJson) as Map<String, dynamic>;
      if (!TenantDomainService.instance.matchesTenantScope(
        user,
        isPlatformMode: true,
      )) {
        await logout(notifyServer: false);
        return;
      }
      await _applyUser(token, prefs.getString('platform_session_id'), user);

      // Refresh authoritative identity (including saved preferred_theme & preferred_primary_color) from PostgreSQL
      try {
        final res = await ApiService()
            .get('/platform/auth/me', useCache: false)
            .timeout(const Duration(seconds: 5));
        if (res['success'] == true && res['data'] is Map<String, dynamic>) {
          final fresh = Map<String, dynamic>.from(res['data'] as Map);
          await StorageQuotaGuard.safeSetString(
            prefs,
            'platform_user_json',
            StorageQuotaGuard.encodeUserCompact(fresh),
          );
          await _applyUser(token, prefs.getString('platform_session_id'), fresh);
        }
      } catch (e) {
        if (e is ApiException && (e.statusCode == 401 || e.statusCode == 403 || e.message.toLowerCase().contains('unauthorized') || e.message.toLowerCase().contains('not authenticated'))) {
          await logout(notifyServer: false);
        }
      }
    } catch (_) {}
  }

  Future<void> ensureRestored() => restore();

  Future<void> _applyUser(String token, String? sessionId, Map<String, dynamic> user) async {
    ApiService.platformUser = user;
    if (_ref != null) {
      _ref!.read(platformUserRbacProvider.notifier).state = user;
      _ref!.read(platformRbacTickProvider.notifier).state++;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await StorageQuotaGuard.safeSetString(prefs, 'auth_token', token);
      await StorageQuotaGuard.safeSetString(
        prefs,
        'user_data',
        StorageQuotaGuard.encodeUserCompact(user),
      );
      await StorageQuotaGuard.safeSetString(prefs, 'user_role', (user['role'] ?? '').toString());
    } catch (_) {}
    final perms = (user['permissions'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toSet();
    final isOwner = user['is_platform_owner'] == true;
    final hasPartnerId = (user['partner_id'] ?? '').toString().trim().isNotEmpty;
    final isRootOwner = user['is_root_platform_owner'] == true || (isOwner && !hasPartnerId);
    state = PlatformAuthState(
      isAuthenticated: true,
      token: token,
      sessionId: sessionId,
      user: user,
      permissions: perms,
      isPlatformOwner: isOwner,
      isRootPlatformOwner: isRootOwner,
    );
    await _ref?.read(userAppearanceProvider.notifier).syncFromProfile(user);
    final callUid = (user['id'] ?? user['user_id'] ?? user['userId'] ?? '').toString().trim();
    if (callUid.isNotEmpty) {
      CallService.instance.initialize(callUid, AppConfig.baseUrl);
    }
    _ref?.read(authProvider.notifier).syncExternalSession(
      token: token,
      userData: user,
      role: isOwner ? UserRole.superAdmin : UserRole.admin,
    );
  }

  void applyFreshUser(Map<String, dynamic> user) {
    if (state.token == null) return;
    _applyUser(state.token!, state.sessionId, user);
  }

  Future<void> updateCachedAppearance({
    String? theme,
    String? primaryColor,
    double? zoomScale,
    bool? hideHorizontalScrollbar,
  }) async {
    final currentUser = state.user;
    if (currentUser == null) return;
    final patch = <String, dynamic>{};
    if (theme != null && theme.trim().isNotEmpty) {
      patch['preferred_theme'] = normalizeVisualMode(theme);
    }
    if (primaryColor != null && primaryColor.trim().isNotEmpty) {
      patch['preferred_primary_color'] =
          normalizeHexColor(primaryColor) ?? primaryColor;
    }
    if (zoomScale != null) {
      patch['preferred_zoom_scale'] = normalizeZoomScale(zoomScale);
    }
    if (hideHorizontalScrollbar != null) {
      patch['preferred_hide_horizontal_scrollbar'] = hideHorizontalScrollbar;
    }
    if (patch.isEmpty) return;

    final updatedUser = Map<String, dynamic>.from(currentUser)..addAll(patch);
    ApiService.platformUser = updatedUser;
    if (_ref != null) {
      _ref!.read(platformUserRbacProvider.notifier).state = updatedUser;
    }
    state = PlatformAuthState(
      isAuthenticated: state.isAuthenticated,
      token: state.token,
      sessionId: state.sessionId,
      user: updatedUser,
      permissions: state.permissions,
      isPlatformOwner: state.isPlatformOwner,
      isRootPlatformOwner: state.isRootPlatformOwner,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      final compact = StorageQuotaGuard.encodeUserCompact(updatedUser);
      await StorageQuotaGuard.safeSetString(prefs, 'platform_user_json', compact);
      await StorageQuotaGuard.safeSetString(prefs, 'user_data', compact);
    } catch (_) {}
    final uid = currentUser['id'] ?? currentUser['user_id'] ?? currentUser['userId'];
    await _ref?.read(userAppearanceProvider.notifier).syncFromProfile({
      if (uid != null) 'id': uid,
      ...patch,
    });
  }

  Future<bool> login(String email, String password, {String? totpCode}) async {
    state = const PlatformAuthState(isLoading: true);
    try {
      final res = await ApiService().post('/platform/auth/login', {
        'email': email.trim(),
        'password': password,
        if (totpCode != null && totpCode.isNotEmpty) 'totp_code': totpCode,
      });

      if (res['mfa_required'] == true || (res['data'] is Map && res['data']['mfa_required'] == true)) {
        final mfaToken = (res['mfa_token'] ?? res['data']?['mfa_token'])?.toString();
        state = PlatformAuthState(mfaRequired: true, mfaToken: mfaToken);
        return false;
      }

      if (res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        await _persistLogin(data);
        return true;
      }
      state = PlatformAuthState(error: (res['detail'] ?? 'Login failed').toString());
      return false;
    } catch (e) {
      state = PlatformAuthState(error: e.toString());
      return false;
    }
  }

  void cancelMfa() {
    state = const PlatformAuthState();
  }

  Future<String?> sendLoginOtp(String email) async {
    try {
      final res = await ApiService().post('/platform/auth/send-login-otp', {
        'identifier': email.trim(),
      });
      if (res['success'] == true) {
        return null;
      }
      return (res['detail'] ?? 'Failed to send login OTP').toString();
    } catch (e) {
      return e.toString().replaceFirst('Exception: ', '');
    }
  }

  Future<bool> loginWithGoogleToken(
    String accessToken, {
    bool isTicket = false,
  }) async {
    state = const PlatformAuthState(isLoading: true);
    try {
      final res = await ApiService().post('/platform/auth/oauth/google/exchange', {
        if (isTicket)
          'oauth_ticket': accessToken.trim()
        else
          'access_token': accessToken.trim(),
      });
      if (res['mfa_required'] == true ||
          (res['data'] is Map && res['data']['mfa_required'] == true)) {
        final mfaToken =
            (res['mfa_token'] ?? res['data']?['mfa_token'])?.toString();
        state = PlatformAuthState(mfaRequired: true, mfaToken: mfaToken);
        return false;
      }
      if (res['success'] == true && res['data'] is Map) {
        await _persistLogin(Map<String, dynamic>.from(res['data'] as Map));
        return true;
      }
      state = PlatformAuthState(
        error: (res['detail'] ?? 'Google sign-in failed').toString(),
      );
      return false;
    } catch (e) {
      state = PlatformAuthState(error: e.toString().replaceFirst('Exception: ', ''));
      return false;
    }
  }

  Future<bool> loginWithOtp(String email, String otp) async {
    state = const PlatformAuthState(isLoading: true);
    try {
      final res = await ApiService().post('/platform/auth/verify-login-otp', {
        'identifier': email.trim(),
        'otp': otp.trim(),
      });

      if (res['mfa_required'] == true ||
          (res['data'] is Map && res['data']['mfa_required'] == true)) {
        final mfaToken =
            (res['mfa_token'] ?? res['data']?['mfa_token'])?.toString();
        state = PlatformAuthState(mfaRequired: true, mfaToken: mfaToken);
        return false;
      }

      if (res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        await _persistLogin(data);
        return true;
      }
      state = PlatformAuthState(
        error: (res['detail'] ?? 'Invalid or expired OTP').toString(),
      );
      return false;
    } catch (e) {
      state = PlatformAuthState(error: e.toString());
      return false;
    }
  }

  Future<bool> verifyMfa(String totpCode) async {
    final mfaToken = state.mfaToken;
    if (mfaToken == null) return false;
    state = PlatformAuthState(isLoading: true, mfaRequired: true, mfaToken: mfaToken);
    try {
      final res = await ApiService().post('/platform/auth/verify-mfa', {
        'mfa_token': mfaToken,
        'totp_code': totpCode.trim(),
        'code': totpCode.trim(),
      });
      if (res['success'] == true && res['data'] is Map) {
        await _persistLogin(Map<String, dynamic>.from(res['data'] as Map));
        return true;
      }
      state = PlatformAuthState(
        mfaRequired: true,
        mfaToken: mfaToken,
        error: (res['detail'] ?? 'Invalid authenticator or backup code').toString(),
      );
      return false;
    } catch (e) {
      state = PlatformAuthState(mfaRequired: true, mfaToken: mfaToken, error: e.toString());
      return false;
    }
  }

  Future<void> _persistLogin(Map<String, dynamic> data) async {
    final token = data['token'].toString();
    final sessionId = data['session_id']?.toString();
    final refreshTok = (data['refresh_token'] ?? data['central_token'])?.toString().trim();
    final user = Map<String, dynamic>.from(data['user'] as Map);
    final prefs = await SharedPreferences.getInstance();
    // Flush old browser stored data whenever a new user logs in
    await StorageQuotaGuard.flushOldStorageOnLogin(prefs);
    ApiService().clearCache();
    final compactUser = StorageQuotaGuard.encodeUserCompact(user);
    await StorageQuotaGuard.safeSetString(prefs, 'platform_auth_token', token);
    if (sessionId != null) {
      await StorageQuotaGuard.safeSetString(prefs, 'platform_session_id', sessionId);
    }
    if (refreshTok != null && refreshTok.isNotEmpty) {
      await StorageQuotaGuard.safeSetString(prefs, 'supabase_refresh_token', refreshTok);
    }
    await StorageQuotaGuard.safeSetString(prefs, 'platform_user_json', compactUser);
    // Mirror into shared edu_shamiit_core keys so shared widgets/dialogs stay authenticated
    await StorageQuotaGuard.safeSetString(prefs, 'auth_token', token);
    await StorageQuotaGuard.safeSetString(prefs, 'user_data', compactUser);
    await StorageQuotaGuard.safeSetString(prefs, 'user_role', (user['role'] ?? '').toString());
    await _applyUser(token, sessionId, user);
  }

  Future<void> refreshProfile() async {
    try {
      final res = await ApiService().get('/platform/auth/me', useCache: false);
      if (res['success'] == true && res['data'] is Map<String, dynamic>) {
        final prefs = await SharedPreferences.getInstance();
        final fresh = Map<String, dynamic>.from(res['data'] as Map);
        await StorageQuotaGuard.safeSetString(
          prefs,
          'platform_user_json',
          StorageQuotaGuard.encodeUserCompact(fresh),
        );
        if (state.token != null) {
          _applyUser(state.token!, state.sessionId, fresh);
        }
      }
    } catch (_) {}
  }

  Future<void> logout({bool notifyServer = true}) async {
    if (_isLoggingOut) return;
    _isLoggingOut = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final hadToken = state.isAuthenticated ||
          (state.token?.isNotEmpty ?? false) ||
          ((prefs.getString('platform_auth_token') ?? '').isNotEmpty);
      if (notifyServer && hadToken) {
        try {
          await ApiService().post('/platform/auth/logout', {});
        } catch (_) {}
      }
      await prefs.remove('platform_auth_token');
      await prefs.remove('platform_session_id');
      await prefs.remove('platform_user_json');
      await prefs.remove('active_support_session_id');
      await prefs.remove('active_support_session_json');
      await prefs.remove('selected_institute_id');
      await prefs.remove('auth_token');
      await prefs.remove('user_data');
      await prefs.remove('user_role');
      ApiService.isPlatformMode = false;
      ApiService.platformUser = null;
      CallService.instance.dispose();
      if (_ref != null) {
        _ref!.read(platformUserRbacProvider.notifier).state = null;
        _ref!.read(platformRbacTickProvider.notifier).state++;
      }
      ApiService().clearCache();
      await _ref?.read(userAppearanceProvider.notifier).resetSessionPreferences();
      state = const PlatformAuthState();
    } finally {
      _isLoggingOut = false;
    }
  }
}

final platformAuthProvider =
    StateNotifierProvider<PlatformAuthNotifier, PlatformAuthState>((ref) {
  return PlatformAuthNotifier(ref);
});

/// Database-driven lookup options for all Platform Owner dropdowns & filters.
class PlatformLookupItem {
  final String id;
  final String code;
  final String label;
  final String? description;
  final int sortOrder;

  const PlatformLookupItem({
    required this.id,
    required this.code,
    required this.label,
    this.description,
    this.sortOrder = 0,
  });

  factory PlatformLookupItem.fromJson(Map<String, dynamic> j) => PlatformLookupItem(
        id: (j['id'] ?? '').toString(),
        code: (j['code'] ?? j['value_code'] ?? '').toString(),
        label: (j['label'] ?? j['value_name'] ?? '').toString(),
        description: j['description']?.toString(),
        sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
      );
}

class PlatformLookupsState {
  final bool isLoading;
  final Map<String, List<PlatformLookupItem>> byKey;

  const PlatformLookupsState({this.isLoading = false, this.byKey = const {}});

  List<PlatformLookupItem> optionsFor(String keyCode) {
    return byKey[keyCode.toUpperCase()] ?? const [];
  }

  List<Map<String, String>> valuesFor(String keyCode) {
    return optionsFor(keyCode)
        .map((e) => {'code': e.code, 'label': e.label, 'id': e.id})
        .toList();
  }

  List<String> labelsFor(
    String keyCode, {
    bool includeAll = false,
    String allLabel = 'All',
    List<String> fallback = const [],
  }) {
    final raw = optionsFor(keyCode).map((e) => e.label.trim()).where((s) => s.isNotEmpty).toList();
    final src = raw.isNotEmpty ? raw : fallback;
    final out = <String>[];
    final seen = <String>{};
    if (includeAll) {
      out.add(allLabel);
      seen.add(allLabel.toUpperCase());
    }
    for (final s in src) {
      final u = s.trim().toUpperCase();
      if (u.isEmpty || seen.contains(u)) continue;
      seen.add(u);
      out.add(s.trim());
    }
    return out;
  }

  List<String> codesFor(
    String keyCode, {
    bool includeAll = false,
    String allValue = 'All',
    List<String> fallback = const [],
  }) {
    final raw = optionsFor(keyCode).map((e) => e.code.trim()).where((s) => s.isNotEmpty).toList();
    final src = raw.isNotEmpty ? raw : fallback;
    final out = <String>[];
    final seen = <String>{};
    if (includeAll) {
      out.add(allValue);
      seen.add(allValue.toUpperCase());
    }
    for (final s in src) {
      final u = s.trim().toUpperCase();
      if (u.isEmpty || seen.contains(u)) continue;
      seen.add(u);
      out.add(s.trim());
    }
    return out;
  }
}

class PlatformLookupsNotifier extends StateNotifier<PlatformLookupsState> {
  void _onBusChange() => load(force: true);

  PlatformLookupsNotifier() : super(const PlatformLookupsState()) {
    LookupEventBus.instance.addListener(_onBusChange);
  }

  @override
  void dispose() {
    LookupEventBus.instance.removeListener(_onBusChange);
    super.dispose();
  }

  Future<void> load({bool force = false}) async {
    if (!force && state.byKey.isNotEmpty) return;
    state = PlatformLookupsState(isLoading: true, byKey: state.byKey);
    try {
      final res = await ApiService().get('/platform/lookups', useCache: !force);
      if (res['success'] == true && res['data'] is Map) {
        final keys = (res['data']['keys'] as List<dynamic>? ?? []);
        final map = <String, List<PlatformLookupItem>>{};
        for (final k in keys) {
          if (k is Map<String, dynamic>) {
            final kc = (k['key_code'] ?? '').toString().toUpperCase();
            final seenCodes = <String>{};
            final seenLabels = <String>{};
            final vals = <PlatformLookupItem>[];
            for (final raw in (k['values'] as List<dynamic>? ?? []).whereType<Map>()) {
              final item = PlatformLookupItem.fromJson(Map<String, dynamic>.from(raw));
              final cu = item.code.trim().toUpperCase();
              final lu = item.label.trim().toUpperCase();
              if ((cu.isEmpty && lu.isEmpty) || seenCodes.contains(cu) || seenLabels.contains(lu)) continue;
              seenCodes.add(cu);
              seenLabels.add(lu);
              vals.add(item);
            }
            map[kc] = vals;
          }
        }
        state = PlatformLookupsState(isLoading: false, byKey: map);
        return;
      }
    } catch (_) {}
    state = PlatformLookupsState(isLoading: false, byKey: state.byKey);
  }
}

final platformLookupsProvider =
    StateNotifierProvider<PlatformLookupsNotifier, PlatformLookupsState>((ref) {
  return PlatformLookupsNotifier();
});
