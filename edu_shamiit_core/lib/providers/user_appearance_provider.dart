import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class UserAppearanceState {
  final String? themeMode; // 'Light', 'Dark', 'System Mode'
  final String? primaryColorHex; // e.g. '#2196F3'

  const UserAppearanceState({
    this.themeMode,
    this.primaryColorHex,
  });

  UserAppearanceState copyWith({
    String? themeMode,
    String? primaryColorHex,
  }) {
    return UserAppearanceState(
      themeMode: themeMode ?? this.themeMode,
      primaryColorHex: primaryColorHex ?? this.primaryColorHex,
    );
  }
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

  bool _syncedFromBackend = false;

  UserAppearanceNotifier()
      : super(const UserAppearanceState(
          themeMode: 'Light',
          primaryColorHex: '#10B981',
        )) {
    initialize();
  }

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_syncedFromBackend) return;
      final savedTheme = prefs.getString(_themeKey);
      final savedColor = normalizeHexColor(prefs.getString(_colorKey));
      if (savedTheme != null || savedColor != null) {
        state = UserAppearanceState(
          themeMode: savedTheme != null ? normalizeVisualMode(savedTheme) : state.themeMode,
          primaryColorHex: savedColor ?? state.primaryColorHex,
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

  Future<void> syncFromProfile(Map<String, dynamic> profile) async {
    final rawTheme =
        (profile['preferred_theme'] ?? profile['preferredTheme'])?.toString();
    final rawColor =
        (profile['preferred_primary_color'] ?? profile['preferredPrimaryColor'])
            ?.toString();

    final hasTheme = rawTheme != null && rawTheme.trim().isNotEmpty;
    final parsedColor = normalizeHexColor(rawColor);

    if (!hasTheme && parsedColor == null) return;

    _syncedFromBackend = true;
    final nextTheme = hasTheme ? normalizeVisualMode(rawTheme) : state.themeMode;
    final nextColor = parsedColor ?? state.primaryColorHex;

    if (nextTheme != state.themeMode || nextColor != state.primaryColorHex) {
      state = UserAppearanceState(
        themeMode: nextTheme,
        primaryColorHex: nextColor,
      );
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (nextTheme != null) await prefs.setString(_themeKey, nextTheme);
      if (nextColor != null) await prefs.setString(_colorKey, nextColor);
    } catch (_) {}
  }
}

final userAppearanceProvider =
    StateNotifierProvider<UserAppearanceNotifier, UserAppearanceState>(
  (ref) => UserAppearanceNotifier(),
);
