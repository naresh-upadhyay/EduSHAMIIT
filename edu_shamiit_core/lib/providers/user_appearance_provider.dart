import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class UserAppearanceState {
  final String? themeMode; // 'Light', 'Dark', 'System Mode'
  final String? primaryColorHex; // e.g. '#2196F3'
  final double desktopZoomScale; // 0.50 .. 1.50 (default 1.0 = 100%)
  final bool hideHorizontalScrollbar; // global horizontal scrollbar visibility

  const UserAppearanceState({
    this.themeMode,
    this.primaryColorHex,
    this.desktopZoomScale = 1.0,
    this.hideHorizontalScrollbar = false,
  });

  UserAppearanceState copyWith({
    String? themeMode,
    String? primaryColorHex,
    double? desktopZoomScale,
    bool? hideHorizontalScrollbar,
  }) {
    return UserAppearanceState(
      themeMode: themeMode ?? this.themeMode,
      primaryColorHex: primaryColorHex ?? this.primaryColorHex,
      desktopZoomScale: desktopZoomScale ?? this.desktopZoomScale,
      hideHorizontalScrollbar:
          hideHorizontalScrollbar ?? this.hideHorizontalScrollbar,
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

bool parseBoolPreference(dynamic raw, {bool fallback = false}) {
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
  static const _themeKey = 'user_preferred_theme';
  static const _colorKey = 'user_preferred_primary_color';
  static const _zoomKey = 'user_preferred_zoom_scale';
  static const _hideHbarKey = 'user_preferred_hide_horizontal_scrollbar';

  bool _syncedFromBackend = false;

  UserAppearanceNotifier()
      : super(const UserAppearanceState(
          themeMode: 'Light',
          primaryColorHex: '#10B981',
          desktopZoomScale: 1.0,
          hideHorizontalScrollbar: false,
        )) {
    initialize();
  }

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_syncedFromBackend) return;
      final savedTheme = prefs.getString(_themeKey);
      final savedColor = normalizeHexColor(prefs.getString(_colorKey));
      final savedZoom = prefs.containsKey(_zoomKey)
          ? normalizeZoomScale(prefs.getDouble(_zoomKey))
          : state.desktopZoomScale;
      final savedHideHbar = prefs.containsKey(_hideHbarKey)
          ? (prefs.getBool(_hideHbarKey) ?? false)
          : state.hideHorizontalScrollbar;
      if (savedTheme != null ||
          savedColor != null ||
          prefs.containsKey(_zoomKey) ||
          prefs.containsKey(_hideHbarKey)) {
        state = state.copyWith(
          themeMode: savedTheme != null ? normalizeVisualMode(savedTheme) : state.themeMode,
          primaryColorHex: savedColor ?? state.primaryColorHex,
          desktopZoomScale: savedZoom,
          hideHorizontalScrollbar: savedHideHbar,
        );
      }
    } catch (_) {}
  }

  Future<void> setThemeMode(String mode) async {
    final normalized = normalizeVisualMode(mode);
    _syncedFromBackend = true;
    state = state.copyWith(themeMode: normalized);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_themeKey, normalized);
    } catch (_) {}
  }

  Future<void> setPrimaryColor(String hex) async {
    final normalizedHex = normalizeHexColor(hex) ?? hex;
    _syncedFromBackend = true;
    state = state.copyWith(primaryColorHex: normalizedHex);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_colorKey, normalizedHex);
    } catch (_) {}
  }

  Future<void> setDesktopZoomScale(double zoom) async {
    final normalizedZoom = normalizeZoomScale(zoom);
    _syncedFromBackend = true;
    state = state.copyWith(desktopZoomScale: normalizedZoom);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_zoomKey, normalizedZoom);
    } catch (_) {}
  }

  Future<void> setHideHorizontalScrollbar(bool hide) async {
    _syncedFromBackend = true;
    state = state.copyWith(hideHorizontalScrollbar: hide);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_hideHbarKey, hide);
    } catch (_) {}
  }

  Future<void> resetSessionPreferences() async {
    _syncedFromBackend = false;
    state = state.copyWith(
      desktopZoomScale: 1.0,
      hideHorizontalScrollbar: false,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_zoomKey);
      await prefs.remove(_hideHbarKey);
    } catch (_) {}
  }

  Future<void> syncFromProfile(Map<String, dynamic> profile) async {
    final rawTheme =
        (profile['preferred_theme'] ?? profile['preferredTheme'])?.toString();
    final rawColor =
        (profile['preferred_primary_color'] ?? profile['preferredPrimaryColor'])
            ?.toString();
    final hasZoom = profile.containsKey('preferred_zoom_scale') ||
        profile.containsKey('preferredZoomScale');
    final rawZoom =
        profile['preferred_zoom_scale'] ?? profile['preferredZoomScale'];
    final hasHideHbar =
        profile.containsKey('preferred_hide_horizontal_scrollbar') ||
            profile.containsKey('preferredHideHorizontalScrollbar');
    final rawHideHbar = profile['preferred_hide_horizontal_scrollbar'] ??
        profile['preferredHideHorizontalScrollbar'];

    final hasTheme = rawTheme != null && rawTheme.trim().isNotEmpty;
    final parsedColor = normalizeHexColor(rawColor);

    if (!hasTheme && parsedColor == null && !hasZoom && !hasHideHbar) return;

    _syncedFromBackend = true;
    final nextTheme = hasTheme ? normalizeVisualMode(rawTheme) : state.themeMode;
    final nextColor = parsedColor ?? state.primaryColorHex;
    final nextZoom = hasZoom && rawZoom != null
        ? normalizeZoomScale(rawZoom, fallback: state.desktopZoomScale)
        : state.desktopZoomScale;
    final nextHideHbar = hasHideHbar && rawHideHbar != null
        ? parseBoolPreference(rawHideHbar, fallback: state.hideHorizontalScrollbar)
        : state.hideHorizontalScrollbar;

    if (nextTheme != state.themeMode ||
        nextColor != state.primaryColorHex ||
        (nextZoom - state.desktopZoomScale).abs() >= 0.001 ||
        nextHideHbar != state.hideHorizontalScrollbar) {
      state = UserAppearanceState(
        themeMode: nextTheme,
        primaryColorHex: nextColor,
        desktopZoomScale: nextZoom,
        hideHorizontalScrollbar: nextHideHbar,
      );
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (nextTheme != null) await prefs.setString(_themeKey, nextTheme);
      if (nextColor != null) await prefs.setString(_colorKey, nextColor);
      await prefs.setDouble(_zoomKey, nextZoom);
      await prefs.setBool(_hideHbarKey, nextHideHbar);
    } catch (_) {}
  }
}

final userAppearanceProvider =
    StateNotifierProvider<UserAppearanceNotifier, UserAppearanceState>(
  (ref) => UserAppearanceNotifier(),
);
