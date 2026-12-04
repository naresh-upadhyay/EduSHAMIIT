import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class UserAppearanceState {
  final String? themeMode; // 'Light', 'Dark', 'System Mode'
  final String? primaryColorHex; // e.g. '#3F51B5'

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
  if (v == 'light') return 'Light';
  if (v == 'system' || v == 'system mode') return 'System Mode';
  return 'Dark';
}

ThemeMode resolveThemeMode(String? mode, {ThemeMode fallback = ThemeMode.dark}) {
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
    final cleaned = hex.replaceAll('#', '').trim();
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

  UserAppearanceNotifier() : super(const UserAppearanceState()) {
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedTheme = prefs.getString(_themeKey);
      final savedColor = prefs.getString(_colorKey);
      if (savedTheme != null || savedColor != null) {
        state = UserAppearanceState(
          themeMode: savedTheme != null ? normalizeVisualMode(savedTheme) : null,
          primaryColorHex: savedColor,
        );
      }
    } catch (_) {}
  }

  Future<void> setThemeMode(String mode) async {
    final normalized = normalizeVisualMode(mode);
    state = state.copyWith(themeMode: normalized);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_themeKey, normalized);
    } catch (_) {}
  }

  Future<void> setPrimaryColor(String hex) async {
    state = state.copyWith(primaryColorHex: hex);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_colorKey, hex);
    } catch (_) {}
  }

  Future<void> syncFromProfile(Map<String, dynamic> profile) async {
    final rawTheme = profile['preferred_theme']?.toString();
    final rawColor = profile['preferred_primary_color']?.toString();
    final nextTheme =
        (rawTheme != null && rawTheme.trim().isNotEmpty) ? normalizeVisualMode(rawTheme) : state.themeMode;
    final nextColor =
        (rawColor != null && rawColor.trim().isNotEmpty) ? rawColor : state.primaryColorHex;

    if (nextTheme != state.themeMode || nextColor != state.primaryColorHex) {
      state = UserAppearanceState(
        themeMode: nextTheme,
        primaryColorHex: nextColor,
      );
      try {
        final prefs = await SharedPreferences.getInstance();
        if (nextTheme != null) await prefs.setString(_themeKey, nextTheme);
        if (nextColor != null) await prefs.setString(_colorKey, nextColor);
      } catch (_) {}
    }
  }
}

final userAppearanceProvider =
    StateNotifierProvider<UserAppearanceNotifier, UserAppearanceState>(
  (ref) => UserAppearanceNotifier(),
);
