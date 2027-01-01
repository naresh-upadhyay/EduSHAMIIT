import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'role_provider.dart';
import 'permission_provider.dart';
import 'system_config_provider.dart';
import 'user_appearance_provider.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/services/cache_service.dart';
import 'package:edu_shamiit_core/services/tenant_domain_service.dart';
import 'package:edu_shamiit_core/utils/storage_quota_guard.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_palette.dart';

/// Auth provider state — no longer holds a Supabase User object,
/// just the fields we get back from the FastAPI /api/auth/login response.
class AuthState {
  final bool isLoading;
  final bool isAuthenticated;
  final bool mfaRequired;
  final String? mfaToken;
  final String? mfaEmail;
  final String? error;
  final UserRole role;
  final String? token;
  final Map<String, dynamic>? userData;

  AuthState({
    this.isLoading = false,
    this.isAuthenticated = false,
    this.mfaRequired = false,
    this.mfaToken,
    this.mfaEmail,
    this.error,
    this.role = UserRole.unknown,
    this.token,
    this.userData,
  });

  AuthState copyWith({
    bool? isLoading,
    bool? isAuthenticated,
    bool? mfaRequired,
    String? mfaToken,
    String? mfaEmail,
    String? error,
    UserRole? role,
    String? token,
    Map<String, dynamic>? userData,
  }) {
    return AuthState(
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      mfaRequired: mfaRequired ?? this.mfaRequired,
      mfaToken: mfaToken ?? this.mfaToken,
      mfaEmail: mfaEmail ?? this.mfaEmail,
      error: error,
      role: role ?? this.role,
      token: token ?? this.token,
      userData: userData ?? this.userData,
    );
  }
}

/// Auth provider notifier — calls FastAPI backend for login.
class AuthNotifier extends StateNotifier<AuthState> {
  final Ref ref;
  AuthNotifier(this.ref) : super(AuthState());
  bool _isSigningOut = false;

  static void Function(String userId, String baseUrl)? onLogin;
  static void Function()? onLogout;

  /// Try to restore session from SharedPreferences on app start.
  Future<void> initialize() async {
    state = state.copyWith(isLoading: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final platformToken = prefs.getString('platform_auth_token');
      final hasPlatformToken =
          platformToken != null && platformToken.isNotEmpty && ApiService.isPlatformMode;
      final token = hasPlatformToken
          ? platformToken
          : (prefs.getString('auth_token') ?? platformToken);
      final userDataStr = hasPlatformToken
          ? (prefs.getString('platform_user_json') ?? prefs.getString('user_data'))
          : (prefs.getString('user_data') ?? prefs.getString('platform_user_json'));
      final roleStr = prefs.getString('user_role') ??
          (hasPlatformToken ? 'super_admin' : null);

      if (token != null && token.isNotEmpty && roleStr != null) {
        final role = UserRoleExtension.fromString(roleStr);
        Map<String, dynamic>? userData;
        if (userDataStr != null) {
          userData = jsonDecode(userDataStr) as Map<String, dynamic>;
        }
        final effectiveScopeData = userData ??
            <String, dynamic>{
              if ((prefs.getString('institute_id') ?? '').isNotEmpty)
                'institute_id': prefs.getString('institute_id'),
            };
        if (!TenantDomainService.instance.matchesTenantScope(
          effectiveScopeData,
          isPlatformMode: hasPlatformToken,
        )) {
          debugPrint('[AuthProvider] Cleared stale session from wrong tenant domain.');
          if (!hasPlatformToken) {
            await _clearSession(preservePlatformKeys: true);
          }
          state = AuthState(isLoading: false);
          return;
        }
        
        // Restore Supabase session for realtime to work
        final supabaseRefreshToken = prefs.getString('supabase_refresh_token');
        
        final currentSession = Supabase.instance.client.auth.currentSession;
        if (currentSession != null) {
          debugPrint('[AuthProvider] Supabase session automatically restored by SDK');
        } else if (supabaseRefreshToken != null) {
          try {
            final authRes = await Supabase.instance.client.auth.setSession(supabaseRefreshToken);
            debugPrint('[AuthProvider] Supabase session restored for realtime');
            final newSession = authRes.session;
            if (newSession != null) {
              final newRefreshToken = newSession.refreshToken;
              if (newRefreshToken != null) {
                await prefs.setString('supabase_access_token', newSession.accessToken);
                await prefs.setString('supabase_refresh_token', newRefreshToken);
              }
            }
          } catch (e) {
            debugPrint('[AuthProvider] Could not restore Supabase session: $e. Staying logged in via app token.');
          }
        } else {
          debugPrint('[AuthProvider] No Supabase refresh token stored. Staying logged in via app token.');
        }
        
        state = AuthState(
          isLoading: false,
          isAuthenticated: true,
          role: role,
          token: token,
          userData: userData,
        );
        ref.read(roleProvider.notifier).setRole(role);
        if (userData != null) {
          await ref.read(userAppearanceProvider.notifier).syncFromProfile(userData);
        }
        // Hydrate dynamic RBAC permissions (instant cache first, then background refresh)
        final permNotifier = ref.read(permissionProvider.notifier);
        await permNotifier.loadFromCache(userId: userData?['id']?.toString());
        permNotifier.fetchPermissions(silent: true);
        _hydrateMyInstitute();
        ref.read(systemConfigProvider.notifier).loadConfig(
            instituteId: userData?['institute_id']?.toString());
        // Initialize CallService for incoming call listener via callback
        final userId = userData?['id'] as String? ?? '';
        if (userId.isNotEmpty) {
          onLogin?.call(userId, AppConfig.baseUrl);
        }
        return;
      }
    } catch (e) {
      // ignore restore errors
    }
    state = AuthState(isLoading: false);
  }

  /// Sign in by calling FastAPI POST /api/auth/login
  Future<bool> signIn({
    required String email,
    required String password,
    UserRole? role,
  }) async {
    state = state.copyWith(isLoading: true, error: null);

    try {
      debugPrint('[AuthProvider] Calling ${AppConfig.apiBaseUrl}/auth/login');

      final uri = Uri.parse('${AppConfig.apiBaseUrl}/auth/login');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: jsonEncode({
          'email': email,
          'password': password,
          if (role != null) 'role': role.value,
        }),
      ).timeout(AppConfig.apiTimeout);

      debugPrint('[AuthProvider] Response status: ${response.statusCode}');
      debugPrint('[AuthProvider] Response body: ${response.body}');

      final body = jsonDecode(response.body) as Map<String, dynamic>;

      if (response.statusCode == 200 && body['success'] == true) {
        final data = (body['data'] as Map?)?.cast<String, dynamic>() ?? {};
        final isMfaRequired = body['mfa_required'] == true || data['mfa_required'] == true;
        if (isMfaRequired) {
          final mfaToken = (body['mfa_token'] ?? data['mfa_token'])?.toString();
          state = AuthState(
            isLoading: false,
            isAuthenticated: false,
            mfaRequired: true,
            mfaToken: mfaToken,
            mfaEmail: (data['email'] ?? email).toString(),
            error: null,
          );
          return false;
        }
        final ok = await _finalizeAuthenticatedSession(data);
        return ok;
      }

      // Server returned an error
      final detail = body['detail'] as String? ?? 'Login failed';
      state = state.copyWith(error: detail, isLoading: false);
      return false;
    } catch (e) {
      debugPrint('[AuthProvider] Exception: $e');
      state = state.copyWith(
        error: 'Connection error: ${e.toString()}',
        isLoading: false,
      );
      return false;
    }
  }

  /// Complete tenant MFA login with 6-digit Authenticator code or recovery backup code
  Future<bool> verifyMfaLogin({required String code}) async {
    final mfaToken = state.mfaToken;
    if (mfaToken == null || mfaToken.isEmpty) {
      state = AuthState(error: 'MFA session missing. Please sign in again.');
      return false;
    }
    state = state.copyWith(isLoading: true, error: null);
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}/auth/verify-mfa');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: jsonEncode({
          'mfa_token': mfaToken,
          'code': code.trim(),
        }),
      ).timeout(AppConfig.apiTimeout);

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && body['success'] == true && body['data'] is Map) {
        final ok = await _finalizeAuthenticatedSession(Map<String, dynamic>.from(body['data'] as Map));
        return ok;
      }

      final detail = body['detail'] as String? ?? 'Invalid verification code';
      final expired = response.statusCode == 401 &&
          detail.toLowerCase().contains('expired');
      state = AuthState(
        isLoading: false,
        isAuthenticated: false,
        mfaRequired: !expired,
        mfaToken: expired ? null : mfaToken,
        mfaEmail: state.mfaEmail,
        error: detail,
      );
      return false;
    } catch (e) {
      state = AuthState(
        isLoading: false,
        isAuthenticated: false,
        mfaRequired: true,
        mfaToken: mfaToken,
        mfaEmail: state.mfaEmail,
        error: 'Connection error: ${e.toString()}',
      );
      return false;
    }
  }

  Future<bool> signInWithGoogleToken(
    String accessToken, {
    bool isTicket = false,
  }) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}/auth/oauth/google/exchange');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: jsonEncode({
          if (isTicket)
            'oauth_ticket': accessToken.trim()
          else
            'access_token': accessToken.trim(),
        }),
      ).timeout(AppConfig.apiTimeout);
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && body['success'] == true) {
        final data = (body['data'] as Map?)?.cast<String, dynamic>() ?? {};
        if (body['mfa_required'] == true || data['mfa_required'] == true) {
          state = AuthState(
            isLoading: false,
            isAuthenticated: false,
            mfaRequired: true,
            mfaToken: (body['mfa_token'] ?? data['mfa_token'])?.toString(),
            mfaEmail: data['email']?.toString(),
          );
          return false;
        }
        return await _finalizeAuthenticatedSession(data);
      }
      state = state.copyWith(
        error: body['detail'] as String? ?? 'Google sign-in failed',
        isLoading: false,
      );
      return false;
    } catch (e) {
      state = state.copyWith(error: 'Connection error: $e', isLoading: false);
      return false;
    }
  }

  void cancelMfa() {
    state = AuthState();
  }

  Future<bool> _finalizeAuthenticatedSession(Map<String, dynamic> data) async {
    final token = data['token'] as String;
    final supabaseAccessToken = data['supabase_access_token'] as String?;
    final refreshToken = data['refresh_token'] as String?;
    final user = Map<String, dynamic>.from(data['user'] as Map);
    if (!TenantDomainService.instance.matchesTenantScope(
      user,
      isPlatformMode: ApiService.isPlatformMode,
    )) {
      await _clearSession(preservePlatformKeys: true);
      final domainLabel = TenantDomainService.instance.instituteName ??
          (TenantDomainService.instance.activeHost.isNotEmpty
              ? TenantDomainService.instance.activeHost
              : 'this institute portal');
      state = AuthState(
        isLoading: false,
        isAuthenticated: false,
        error: 'Access denied: this account is not registered under $domainLabel.',
      );
      return false;
    }
    final roleStr = user['role'] as String? ?? 'unknown';
    final role = UserRoleExtension.fromString(roleStr);

    String? finalSupabaseAccessToken = supabaseAccessToken;
    String? finalSupabaseRefreshToken = refreshToken;
    if (refreshToken != null) {
      try {
        final authRes = await Supabase.instance.client.auth.setSession(refreshToken);
        debugPrint('[AuthProvider] Supabase client session set for realtime');
        final newSession = authRes.session;
        if (newSession != null) {
          finalSupabaseAccessToken = newSession.accessToken;
          finalSupabaseRefreshToken = newSession.refreshToken;
        }
      } catch (e) {
        debugPrint('[AuthProvider] Could not set Supabase session: $e');
      }
    }

    ApiService().clearCache();
    await _saveSession(
      token: token,
      role: role,
      userData: user,
      supabaseAccessToken: finalSupabaseAccessToken,
      supabaseRefreshToken: finalSupabaseRefreshToken,
    );

    ref.read(roleProvider.notifier).setRole(role);
    await ref.read(userAppearanceProvider.notifier).syncFromProfile(user);
    await ref.read(permissionProvider.notifier).fetchPermissions();

    state = AuthState(
      isLoading: false,
      isAuthenticated: true,
      mfaRequired: false,
      role: role,
      token: token,
      userData: user,
    );
    _hydrateMyInstitute();
    ref.read(systemConfigProvider.notifier).loadConfig(
        instituteId: user['institute_id']?.toString());

    final userId = user['id'] as String? ?? '';
    if (userId.isNotEmpty) {
      onLogin?.call(userId, AppConfig.baseUrl);
    }
    return true;
  }

  /// Sign in with OTP
  Future<bool> signInWithOtp({
    required String email,
    required String otp,
    UserRole? role,
  }) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}/auth/verify-login-otp');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          ...TenantDomainService.instance.tenantHeaders,
        },
        body: jsonEncode({
          'identifier': email,
          'otp': otp,
          if (role != null) 'role': role.value,
        }),
      ).timeout(AppConfig.apiTimeout);

      final body = jsonDecode(response.body) as Map<String, dynamic>;

      if (response.statusCode == 200 && body['success'] == true) {
        final data = (body['data'] as Map?)?.cast<String, dynamic>() ?? {};
        final isMfaRequired = body['mfa_required'] == true || data['mfa_required'] == true;
        if (isMfaRequired) {
          final mfaToken = (body['mfa_token'] ?? data['mfa_token'])?.toString();
          state = AuthState(
            isLoading: false,
            isAuthenticated: false,
            mfaRequired: true,
            mfaToken: mfaToken,
            mfaEmail: (data['email'] ?? email).toString(),
            error: null,
          );
          return false;
        }
        final ok = await _finalizeAuthenticatedSession(data);
        return ok;
      }

      final detail = body['detail'] as String? ?? 'OTP login failed';
      state = state.copyWith(error: detail, isLoading: false);
      return false;
    } catch (e) {
      debugPrint('[AuthProvider] OTP login exception: $e');
      state = state.copyWith(
        error: 'Connection error: ${e.toString()}',
        isLoading: false,
      );
      return false;
    }
  }

  /// Patch a subset of userData fields (e.g. avatar_url after photo upload).
  /// Updates the in-memory state and persists the change to SharedPreferences
  /// so the sidebar and all other consumers reflect the new data immediately.
  Future<void> updateUserData(Map<String, dynamic> patch) async {
    final current = Map<String, dynamic>.from(state.userData ?? {});
    current.addAll(patch);
    state = state.copyWith(userData: current);
    // Persist updated user_data so it survives hot restart / page refresh
    final prefs = await SharedPreferences.getInstance();
    await StorageQuotaGuard.safeSetString(
      prefs,
      'user_data',
      StorageQuotaGuard.encodeUserCompact(current),
    );
  }

  /// Synchronously mirror an active Partner/Platform session into [AuthNotifier]
  /// without triggering storage flushes or racing async disk initialization.
  void syncExternalSession({
    required String token,
    required Map<String, dynamic> userData,
    UserRole? role,
  }) {
    final resolvedRole = role ??
        UserRoleExtension.fromString(
          (userData['role'] ?? 'super_admin').toString(),
        );
    state = AuthState(
      isLoading: false,
      isAuthenticated: token.isNotEmpty,
      mfaRequired: false,
      role: resolvedRole,
      token: token,
      userData: userData,
    );
    ref.read(roleProvider.notifier).setRole(resolvedRole);
  }

  /// Sign out — clears local session.
  Future<void> signOut() async {
    if (_isSigningOut) return;
    _isSigningOut = true;
    try {
      // Clear API & local caches
      ApiService().clearCache();
      await CacheService().clear();
      LmsPalette.cachedAuthToken = null;
      LmsPalette.cachedInstituteId = null;
      // Dispose CallService incoming listener via callback
      onLogout?.call();
      // Sign out of Supabase client to clean up realtime subscriptions
      try {
        await Supabase.instance.client.auth.signOut();
      } catch (_) {}
      await _clearSession();
      await ref.read(userAppearanceProvider.notifier).resetSessionPreferences();
      ref.read(permissionProvider.notifier).clear();
      ref.read(roleProvider.notifier).reset();
      DateFormatter.configure(
        timezone: AppConfig.defaultTimezone,
        dateFormat: AppConfig.dateFormat,
        timeFormat: AppConfig.timeFormat,
      );
      state = AuthState();
    } finally {
      _isSigningOut = false;
    }
  }

  Future<void> _hydrateMyInstitute() async {
    try {
      final res = await ApiService().get('/auth/my-institute', useCache: false);
      final data = res['data'];
      if (res['success'] == true && data is Map) {
        final instName = data['name']?.toString().trim() ?? '';
        final instAddr = data['address']?.toString().trim() ?? '';
        final instPhone = data['phone']?.toString().trim() ?? '';
        final instEmail = data['owner_email']?.toString().trim() ?? '';
        if (instName.isNotEmpty) {
          await updateUserData({
            'institute_name': instName,
            if (instAddr.isNotEmpty) 'institute_address': instAddr,
            if (instPhone.isNotEmpty) 'institute_phone': instPhone,
            if (instEmail.isNotEmpty) 'institute_email': instEmail,
          });
        }
        final instId = data['id']?.toString().trim() ?? '';
        if (instId.isNotEmpty) {
          ref.read(systemConfigProvider.notifier).loadConfig(instituteId: instId);
        }
      }
    } catch (_) {}
  }

  Future<void> _saveSession({
    required String token,
    required UserRole role,
    required Map<String, dynamic> userData,
    String? supabaseAccessToken,
    String? supabaseRefreshToken,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await StorageQuotaGuard.flushOldStorageOnLogin(prefs);
    ApiService().clearCache();
    await CacheService().clear();
    await StorageQuotaGuard.safeSetString(prefs, 'auth_token', token);
    await StorageQuotaGuard.safeSetString(prefs, 'user_role', role.value);
    await StorageQuotaGuard.safeSetString(
      prefs,
      'user_data',
      StorageQuotaGuard.encodeUserCompact(userData),
    );
    await StorageQuotaGuard.safeSetString(
      prefs,
      'user_name',
      userData['full_name'] as String? ?? '',
    );
    if (userData.containsKey('preferred_theme') ||
        userData.containsKey('preferred_primary_color') ||
        userData.containsKey('preferred_zoom_scale') ||
        userData.containsKey('preferred_hide_horizontal_scrollbar')) {
      await ref.read(userAppearanceProvider.notifier).syncFromProfile(userData);
    }
    final instituteId = (userData['institute_id'] ?? userData['effective_institute_id'] ?? '').toString();
    if (instituteId.isNotEmpty) {
      await prefs.setString('institute_id', instituteId);
      await prefs.setString('current_institute_id', instituteId);
    } else {
      await prefs.remove('institute_id');
      await prefs.remove('current_institute_id');
    }
    LmsPalette.cachedAuthToken = token;
    LmsPalette.cachedInstituteId = instituteId.isNotEmpty ? instituteId : null;
    if (supabaseAccessToken != null) {
      await prefs.setString('supabase_access_token', supabaseAccessToken);
    }
    if (supabaseRefreshToken != null) {
      await prefs.setString('supabase_refresh_token', supabaseRefreshToken);
    }
  }

  Future<void> _clearSession({bool preservePlatformKeys = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!preservePlatformKeys && !ApiService.isPlatformMode) {
      await StorageQuotaGuard.flushOldStorageOnLogin(prefs);
      return;
    }
    const keys = [
      'auth_token',
      'user_role',
      'user_data',
      'user_name',
      'institute_id',
      'current_institute_id',
      'supabase_access_token',
      'supabase_refresh_token',
    ];
    for (final k in keys) {
      await prefs.remove(k);
    }
  }

  /// Get stored role (static helper for splash screen).
  static Future<UserRole> getStoredRole() async {
    final prefs = await SharedPreferences.getInstance();
    final roleStr = prefs.getString('user_role');
    if (roleStr != null) return UserRoleExtension.fromString(roleStr);
    return UserRole.unknown;
  }
}

/// Auth provider
final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref);
});