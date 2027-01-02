import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/date_formatter.dart';

class UserAppearanceState {
  final String? themeMode; // 'Light', 'Dark', 'System Mode'
  final String? primaryColorHex; // e.g. '#2196F3'
  final double desktopZoomScale; // 0.50 .. 1.50 (default 1.0 = 100%)
  final bool hideHorizontalScrollbar; // global horizontal scrollbar visibility
  final String? timezone; // per-user configured timezone

  const UserAppearanceState({
    this.themeMode,
    this.primaryColorHex,
    this.desktopZoomScale = 1.0,
    this.hideHorizontalScrollbar = true,
    this.timezone,
  });

  UserAppearanceState copyWith({
    String? themeMode,
    String? primaryColorHex,
    double? desktopZoomScale,
    bool? hideHorizontalScrollbar,
    String? timezone,
    bool clearTimezone = false,
  }) {
    return UserAppearanceState(
      themeMode: themeMode ?? this.themeMode,
      primaryColorHex: primaryColorHex ?? this.primaryColorHex,
      desktopZoomScale: desktopZoomScale ?? this.desktopZoomScale,
      hideHorizontalScrollbar:
          hideHorizontalScrollbar ?? this.hideHorizontalScrollbar,
      timezone: clearTimezone ? null : (timezone ?? this.timezone),
    );
  }
}

double normalizeZoomScale(dynamic raw, {double fallback = 1.0}) {
  if (raw == null) return fallback;
  double? val;
  if (raw is num) {
    val = raw.toDouble();
  } else {
    val = double.tryParse(raw.toString().trim());
  }
  if (val == null || val.isNaN || !val.isFinite) return fallback;
  final clamped = val.clamp(0.50, 1.50).toDouble();
  return (clamped * 100).roundToDouble() / 100.0;
}

bool parseBoolPreference(dynamic raw, {bool fallback = true}) {
  if (raw == null) return fallback;
  if (raw is bool) return raw;
  final s = raw.toString().trim().toLowerCase();
  if (s == 'true' || s == '1' || s == 'yes') return true;
  if (s == 'false' || s == '0' || s == 'no') return false;
  return fallback;
}

String normalizeVisualMode(String? raw) {
  final v = (raw ?? '').trim().toLowerCase();
  if (v == 'dark') return 'Dark';
  if (v == 'system' || v == 'system mode') return 'System Mode';
  return 'Light';
}

/// Normalizes any valid color string (#2196f3, 0xFF2196F3, #FF2196F3) to uppercase `#RRGGBB`.
String? normalizeHexColor(String? hex) {
  final parsed = parseHexColor(hex);
  if (parsed == null) return null;
  return '#${parsed.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
}

ThemeMode resolveThemeMode(String? mode, {ThemeMode fallback = ThemeMode.light}) {
  if (mode == null || mode.trim().isEmpty) return fallback;
  final v = mode.trim().toLowerCase();
  if (v == 'light') return ThemeMode.light;
  if (v == 'dark') return ThemeMode.dark;
  if (v == 'system' || v == 'system mode') return ThemeMode.system;
  return fallback;
}

Color? parseHexColor(String? hex) {
  if (hex == null || hex.trim().isEmpty) return null;
  try {
    var cleaned = hex.trim().toUpperCase();
    if (cleaned.startsWith('0X')) {
      cleaned = cleaned.substring(2);
    }
    cleaned = cleaned.replaceAll('#', '');
    if (cleaned.length == 6) {
      return Color(int.parse('FF$cleaned', radix: 16));
    }
    if (cleaned.length == 8) {
      return Color(int.parse(cleaned, radix: 16));
    }
  } catch (_) {}
  return null;
}

class UserAppearanceNotifier extends StateNotifier<UserAppearanceState> {
  static const _activeUserIdKey = 'user_appearance_active_uid';
  // Legacy unscoped keys (cleaned up on reset/switch so stale globals never leak)
  static const _legacyThemeKey = 'user_preferred_theme';
  static const _legacyColorKey = 'user_preferred_primary_color';
  static const _legacyZoomKey = 'user_preferred_zoom_scale';
  static const _legacyHideHbarKey = 'user_preferred_hide_horizontal_scrollbar';

  static String _themeKeyFor(String uid) => 'user_pref_${uid}_theme';
  static String _colorKeyFor(String uid) => 'user_pref_${uid}_primary_color';
  static String _zoomKeyFor(String uid) => 'user_pref_${uid}_zoom_scale';
  static String _hideHbarKeyFor(String uid) => 'user_pref_${uid}_hide_hbar';
  static String _tzKeyFor(String uid) => 'user_pref_${uid}_timezone';

  bool _syncedFromBackend = false;
  String? _activeUserId;

  UserAppearanceNotifier()
      : super(const UserAppearanceState(
          themeMode: 'Light',
          primaryColorHex: '#10B981',
          desktopZoomScale: 1.0,
          hideHorizontalScrollbar: true,
        )) {
    initialize();
  }

  String? get activeUserId => _activeUserId;

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_syncedFromBackend) return;
      final activeUid = prefs.getString(_activeUserIdKey)?.trim();
      if (activeUid == null || activeUid.isEmpty) {
        return;
      }
      _activeUserId = activeUid;
      final savedTheme = prefs.getString(_themeKeyFor(activeUid));
      final savedColor = normalizeHexColor(prefs.getString(_colorKeyFor(activeUid)));
      final zoomKey = _zoomKeyFor(activeUid);
      final hideKey = _hideHbarKeyFor(activeUid);
      final savedZoom = prefs.containsKey(zoomKey)
          ? normalizeZoomScale(prefs.getDouble(zoomKey))
          : 1.0;
      final savedHideHbar = prefs.containsKey(hideKey)
          ? (prefs.getBool(hideKey) ?? true)
          : true;
      final savedTz = prefs.getString(_tzKeyFor(activeUid))?.trim();
      if (savedTz != null && savedTz.isNotEmpty) {
        DateFormatter.configure(timezone: savedTz, isUserOverride: true);
      }
      state = UserAppearanceState(
        themeMode: savedTheme != null ? normalizeVisualMode(savedTheme) : 'Light',
        primaryColorHex: savedColor ?? '#10B981',
        desktopZoomScale: savedZoom,
        hideHorizontalScrollbar: savedHideHbar,
        timezone: (savedTz != null && savedTz.isNotEmpty) ? savedTz : null,
      );
    } catch (_) {}
  }

  Future<void> setThemeMode(String mode) async {
    final normalized = normalizeVisualMode(mode);
    _syncedFromBackend = true;
    state = state.copyWith(themeMode: normalized);
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeUserIdKey, uid);
      await prefs.setString(_themeKeyFor(uid), normalized);
    } catch (_) {}
  }

  Future<void> setPrimaryColor(String hex) async {
    final normalizedHex = normalizeHexColor(hex) ?? hex;
    _syncedFromBackend = true;
    state = state.copyWith(primaryColorHex: normalizedHex);
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeUserIdKey, uid);
      await prefs.setString(_colorKeyFor(uid), normalizedHex);
    } catch (_) {}
  }

  Future<void> setDesktopZoomScale(double zoom) async {
    final normalizedZoom = normalizeZoomScale(zoom);
    _syncedFromBackend = true;
    state = state.copyWith(desktopZoomScale: normalizedZoom);
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeUserIdKey, uid);
      await prefs.setDouble(_zoomKeyFor(uid), normalizedZoom);
    } catch (_) {}
  }

  Future<void> setHideHorizontalScrollbar(bool hide) async {
    _syncedFromBackend = true;
    state = state.copyWith(hideHorizontalScrollbar: hide);
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeUserIdKey, uid);
      await prefs.setBool(_hideHbarKeyFor(uid), hide);
    } catch (_) {}
  }

  Future<void> setTimezone(String timezone) async {
    final clean = timezone.trim();
    if (clean.isEmpty) return;
    _syncedFromBackend = true;
    DateFormatter.configure(timezone: clean, isUserOverride: true);
    state = state.copyWith(timezone: clean);
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeUserIdKey, uid);
      await prefs.setString(_tzKeyFor(uid), clean);
    } catch (_) {}
  }

  Future<void> resetSessionPreferences() async {
    _syncedFromBackend = false;
    _activeUserId = null;
    DateFormatter.configure(clearUserOverride: true);
    state = const UserAppearanceState(
      themeMode: 'Light',
      primaryColorHex: '#10B981',
      desktopZoomScale: 1.0,
      hideHorizontalScrollbar: true,
      timezone: null,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_activeUserIdKey);
      await prefs.remove(_legacyThemeKey);
      await prefs.remove(_legacyColorKey);
      await prefs.remove(_legacyZoomKey);
      await prefs.remove(_legacyHideHbarKey);
    } catch (_) {}
  }

  Future<void> syncFromProfile(Map<String, dynamic> profile) async {
    final rawUid = (profile['id'] ?? profile['user_id'] ?? profile['userId'])
        ?.toString()
        .trim();
    final hasUid = rawUid != null && rawUid.isNotEmpty;
    final switchingUser = hasUid && _activeUserId != rawUid;

    final rawTheme =
        (profile['preferred_theme'] ?? profile['preferredTheme'])?.toString();
    final hasTheme = rawTheme != null && rawTheme.trim().isNotEmpty;

    final rawColor =
        (profile['preferred_primary_color'] ?? profile['preferredPrimaryColor'])
            ?.toString();
    final parsedColor = normalizeHexColor(rawColor);

    final rawZoom =
        profile['preferred_zoom_scale'] ?? profile['preferredZoomScale'];
    final hasZoom = rawZoom != null && rawZoom.toString().trim().isNotEmpty;

    final rawHideHbar = profile['preferred_hide_horizontal_scrollbar'] ??
        profile['preferredHideHorizontalScrollbar'];
    final hasHideHbar =
        rawHideHbar != null && rawHideHbar.toString().trim().isNotEmpty;

    final rawTz = profile['timezone']?.toString().trim();
    final hasTz = rawTz != null && rawTz.isNotEmpty;

    if (!switchingUser &&
        !hasTheme &&
        parsedColor == null &&
        !hasZoom &&
        !hasHideHbar &&
        !hasTz) {
      return;
    }

    _syncedFromBackend = true;
    if (switchingUser) {
      _activeUserId = rawUid;
    }

    final baseTheme = switchingUser ? 'Light' : (state.themeMode ?? 'Light');
    final baseColor = switchingUser ? '#10B981' : (state.primaryColorHex ?? '#10B981');
    final baseZoom = switchingUser ? 1.0 : state.desktopZoomScale;
    final baseHideHbar = switchingUser ? true : state.hideHorizontalScrollbar;
    final baseTz = switchingUser ? null : state.timezone;

    final nextTheme = hasTheme ? normalizeVisualMode(rawTheme) : baseTheme;
    final nextColor = parsedColor ?? baseColor;
    final nextZoom = hasZoom
        ? normalizeZoomScale(rawZoom, fallback: baseZoom)
        : baseZoom;
    final nextHideHbar = hasHideHbar
        ? parseBoolPreference(rawHideHbar, fallback: baseHideHbar)
        : baseHideHbar;
    final nextTz = hasTz ? rawTz : baseTz;
    if (nextTz != null && nextTz.isNotEmpty) {
      DateFormatter.configure(timezone: nextTz, isUserOverride: true);
    }

    if (switchingUser ||
        nextTheme != state.themeMode ||
        nextColor != state.primaryColorHex ||
        (nextZoom - state.desktopZoomScale).abs() >= 0.001 ||
        nextHideHbar != state.hideHorizontalScrollbar ||
        nextTz != state.timezone) {
      state = UserAppearanceState(
        themeMode: nextTheme,
        primaryColorHex: nextColor,
        desktopZoomScale: nextZoom,
        hideHorizontalScrollbar: nextHideHbar,
        timezone: nextTz,
      );
    }

    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeUserIdKey, uid);
      if (hasTheme || switchingUser) {
        await prefs.setString(_themeKeyFor(uid), nextTheme);
      }
      if (parsedColor != null || switchingUser) {
        await prefs.setString(_colorKeyFor(uid), nextColor);
      }
      if (hasZoom || switchingUser) {
        await prefs.setDouble(_zoomKeyFor(uid), nextZoom);
      }
      if (hasHideHbar || switchingUser) {
        await prefs.setBool(_hideHbarKeyFor(uid), nextHideHbar);
      }
      if (nextTz != null && nextTz.isNotEmpty) {
        await prefs.setString(_tzKeyFor(uid), nextTz);
      }
      // Clean legacy unscoped keys so they can never override per-user config
      await prefs.remove(_legacyThemeKey);
      await prefs.remove(_legacyColorKey);
      await prefs.remove(_legacyZoomKey);
      await prefs.remove(_legacyHideHbarKey);
    } catch (_) {}
  }
}

final userAppearanceProvider =
    StateNotifierProvider<UserAppearanceNotifier, UserAppearanceState>(
  (ref) => UserAppearanceNotifier(),
);
