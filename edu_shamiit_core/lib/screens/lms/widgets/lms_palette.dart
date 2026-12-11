import 'package:flutter/material.dart';
import '../../../config/app_config.dart';

/// Adaptive Light / Dark palette for Enterprise LMS screens.
class LmsPalette {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color text;
  final Color textMuted;
  final Color primary;
  final Color primaryDeep;
  final Color accent;
  final Color success;
  final Color warning;
  final Color danger;
  final Color purple;
  final Color xpGold;
  final Color xpBg;

  Color get teal => accent;
  Color get info => accent;

  const LmsPalette({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.text,
    required this.textMuted,
    required this.primary,
    required this.primaryDeep,
    required this.accent,
    required this.success,
    required this.warning,
    required this.danger,
    required this.purple,
    required this.xpGold,
    required this.xpBg,
  });

  factory LmsPalette.of(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      return const LmsPalette(
        isDark: true,
        bg: Color(0xFF0B1120),
        surface: Color(0xFF111827),
        surfaceAlt: Color(0xFF1E293B),
        border: Color(0xFF283548),
        text: Color(0xFFF1F5F9),
        textMuted: Color(0xFF94A3B8),
        primary: Color(0xFF3B82F6),
        primaryDeep: Color(0xFF1D4ED8),
        accent: Color(0xFF06B6D4),
        success: Color(0xFF10B981),
        warning: Color(0xFFF59E0B),
        danger: Color(0xFFEF4444),
        purple: Color(0xFFA855F7),
        xpGold: Color(0xFFFBBF24),
        xpBg: Color(0xFF2E2208),
      );
    }
    return LmsPalette(
      isDark: false,
      bg: const Color(0xFFF4F7FC),
      surface: const Color(0xFFFFFFFF),
      surfaceAlt: const Color(0xFFF8FAFC),
      border: const Color(0xFFE2E8F0),
      text: const Color(0xFF0F172A),
      textMuted: const Color(0xFF64748B),
      primary: Theme.of(context).colorScheme.primary,
      primaryDeep: const Color(0xFF1D4ED8),
      accent: const Color(0xFF0EA5E9),
      success: const Color(0xFF10B981),
      warning: const Color(0xFFF59E0B),
      danger: const Color(0xFFEF4444),
      purple: const Color(0xFF7C3AED),
      xpGold: const Color(0xFFF59E0B),
      xpBg: const Color(0xFFFEF3C7),
    );
  }

  LinearGradient get primaryGradient => LinearGradient(
        colors: [primaryDeep, primary, accent],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );

  LinearGradient get heroBannerGradient => isDark
      ? const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF0F766E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        )
      : const LinearGradient(
          colors: [Color(0xFF0F2557), Color(0xFF1D4ED8), Color(0xFF0369A1)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );

  Color levelBg(String level) {
    switch (level.toLowerCase()) {
      case 'basic':
      case 'beginner':
        return isDark
            ? const Color(0xFF064E3B).withValues(alpha: 0.45)
            : const Color(0xFFDCFCE7);
      case 'medium':
      case 'intermediate':
        return isDark
            ? const Color(0xFF78350F).withValues(alpha: 0.45)
            : const Color(0xFFFEF3C7);
      case 'hard':
        return isDark
            ? const Color(0xFF7F1D1D).withValues(alpha: 0.45)
            : const Color(0xFFFEE2E2);
      default:
        return isDark
            ? const Color(0xFF4C1D95).withValues(alpha: 0.45)
            : const Color(0xFFF3E8FF);
    }
  }

  Color levelFg(String level) {
    switch (level.toLowerCase()) {
      case 'basic':
      case 'beginner':
        return isDark ? const Color(0xFF34D399) : const Color(0xFF15803D);
      case 'medium':
      case 'intermediate':
        return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
      case 'hard':
        return isDark ? const Color(0xFFF87171) : const Color(0xFFB91C1C);
      default:
        return isDark ? const Color(0xFFC084FC) : const Color(0xFF6D28D9);
    }
  }

  static String? cachedAuthToken;
  static String? cachedInstituteId;

  static String resolveUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    var clean = raw.trim();
    final docMatch = RegExp(r'^/api/documents/([0-9a-fA-F-]{36})/download')
        .firstMatch(clean);
    if (docMatch != null) {
      clean = '/api/lms/media/${docMatch.group(1)}';
    }
    String abs;
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      abs = AppConfig.resolveUrl(clean);
    } else if (clean.startsWith('/')) {
      abs = '${AppConfig.baseUrl}$clean';
    } else {
      abs = '${AppConfig.baseUrl}/$clean';
    }
    if (abs.contains('/api/lms/media/') &&
        cachedAuthToken != null &&
        cachedAuthToken!.isNotEmpty) {
      final sep = abs.contains('?') ? '&' : '?';
      final sch = (cachedInstituteId != null && cachedInstituteId!.isNotEmpty)
          ? '&institute_id=${Uri.encodeQueryComponent(cachedInstituteId!)}'
          : '';
      return '$abs${sep}token=${Uri.encodeQueryComponent(cachedAuthToken!)}$sch';
    }
    return abs;
  }

  static String formatMinutes(int minutes) {
    if (minutes <= 0) return '15 mins';
    if (minutes < 60) return '$minutes mins';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (m == 0) return '$h hr${h > 1 ? 's' : ''}';
    return '$h hr${h > 1 ? 's' : ''} $m mins';
  }

  static String formatSecondsClock(int seconds) {
    final s = seconds.clamp(0, 86400);
    final mins = (s ~/ 60).toString().padLeft(2, '0');
    final secs = (s % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }
}
