import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Utility to prevent browser localStorage QuotaExceededError (~5 MB limit)
/// and flush stale cached data when a new user logs in.
class StorageQuotaGuard {
  StorageQuotaGuard._();

  static const Set<String> _bloatedUserKeys = {
    'permissions',
    'denied_permissions',
    'effective_rbac',
    'screens',
    'tabs',
    'features',
    'routes',
    'crud',
    'role_permissions',
    'module_permissions',
    'menu_items',
    'sidebar_items',
    'permission_matrix',
  };

  static const Set<String> _preserveAcrossLogin = {
    'shamiit_master_theme',
    'shamiit_master_accent',
    'theme_mode',
    'locale',
  };

  static Map<String, dynamic> compactUserForStorage(Map<String, dynamic> user) {
    final compact = <String, dynamic>{};
    user.forEach((key, value) {
      if (_bloatedUserKeys.contains(key)) return;
      if (value is String) {
        if (value.startsWith('data:image/') && value.length > 4096) return;
        if (value.length > 8192) return;
      }
      if (value is List && value.length > 50) return;
      if (value is Map && value.length > 40) return;
      compact[key] = value;
    });
    return compact;
  }

  static String encodeUserCompact(Map<String, dynamic> user) {
    return jsonEncode(compactUserForStorage(user));
  }

  static Future<void> flushOldStorageOnLogin(
    SharedPreferences prefs, {
    bool clearAll = false,
  }) async {
    try {
      if (clearAll) {
        await prefs.clear();
        return;
      }
      final preserved = <String, Object>{};
      for (final key in _preserveAcrossLogin) {
        final v = prefs.get(key);
        if (v != null) preserved[key] = v;
      }
      await prefs.clear();
      for (final entry in preserved.entries) {
        final v = entry.value;
        if (v is String) {
          await prefs.setString(entry.key, v);
        } else if (v is bool) {
          await prefs.setBool(entry.key, v);
        } else if (v is int) {
          await prefs.setInt(entry.key, v);
        } else if (v is double) {
          await prefs.setDouble(entry.key, v);
        } else if (v is List<String>) {
          await prefs.setStringList(entry.key, v);
        }
      }
    } catch (e) {
      debugPrint('[StorageQuotaGuard] flushOldStorageOnLogin error: $e');
    }
  }

  static Future<bool> safeSetString(
    SharedPreferences prefs,
    String key,
    String value,
  ) async {
    try {
      return await prefs.setString(key, value);
    } catch (e) {
      debugPrint('[StorageQuotaGuard] setString($key) failed ($e); flushing cache and retrying');
      try {
        await _evictCacheKeys(prefs, keepKey: key);
        return await prefs.setString(key, value);
      } catch (e2) {
        debugPrint('[StorageQuotaGuard] retry setString($key) failed ($e2); clearing storage');
        try {
          await prefs.clear();
          return await prefs.setString(key, value);
        } catch (e3) {
          debugPrint('[StorageQuotaGuard] final setString($key) failed: $e3');
          return false;
        }
      }
    }
  }

  static Future<void> _evictCacheKeys(
    SharedPreferences prefs, {
    String? keepKey,
  }) async {
    final keys = List<String>.from(prefs.getKeys());
    for (final k in keys) {
      if (k == keepKey) continue;
      if (k == 'shamiit_master_token' ||
          k == 'platform_auth_token' ||
          k == 'auth_token' ||
          k == 'user_role') {
        continue;
      }
      await prefs.remove(k);
    }
  }
}
