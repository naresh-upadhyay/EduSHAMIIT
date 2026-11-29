import 'package:flutter/material.dart';

/// Theme-aware palette & responsive breakpoints for the Post-Exam Review Ecosystem.
/// Automatically adapts between EduSHAMIIT Light Mode and Dark Mode.
class ReviewPalette {
  final bool isDark;
  const ReviewPalette(this.isDark);

  factory ReviewPalette.of(BuildContext context) {
    return ReviewPalette(Theme.of(context).brightness == Brightness.dark);
  }

  Color get scaffoldBg => isDark ? const Color(0xFF0A1022) : const Color(0xFFF4F7FC);
  Color get cardBg => isDark ? const Color(0xFF131D38) : Colors.white;
  Color get subtleBg => isDark ? const Color(0xFF0E172E) : const Color(0xFFF8FAFC);
  Color get mutedBg => isDark ? const Color(0xFF1A2747) : const Color(0xFFF1F5F9);
  Color get border => isDark ? const Color(0xFF233258) : const Color(0xFFE2E8F0);
  Color get divider => isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);

  Color get textPrimary => isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color get textBody => isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
  Color get textSecondary => isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  Color get blue => isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
  Color get blueDark => const Color(0xFF1D4ED8);
  Color get blueSoft => isDark ? const Color(0xFF1E3A8A).withValues(alpha: 0.35) : const Color(0xFFEFF6FF);
  Color get blueBorder => isDark ? const Color(0xFF3B82F6).withValues(alpha: 0.45) : const Color(0xFFBFDBFE);

  Color get green => isDark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A);
  Color get greenSoft => isDark ? const Color(0xFF064E3B).withValues(alpha: 0.45) : const Color(0xFFECFDF5);
  Color get greenBorder => isDark ? const Color(0xFF22C55E).withValues(alpha: 0.45) : const Color(0xFF86EFAC);

  Color get red => isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
  Color get redSoft => isDark ? const Color(0xFF7F1D1D).withValues(alpha: 0.45) : const Color(0xFFFEF2F2);
  Color get redBorder => isDark ? const Color(0xFFEF4444).withValues(alpha: 0.45) : const Color(0xFFFCA5A5);

  Color get amber => isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
  Color get amberSoft => isDark ? const Color(0xFF78350F).withValues(alpha: 0.45) : const Color(0xFFFFFBEB);
  Color get amberBorder => isDark ? const Color(0xFFF59E0B).withValues(alpha: 0.45) : const Color(0xFFFDE68A);

  Color get purple => isDark ? const Color(0xFFC084FC) : const Color(0xFF7C3AED);
  Color get purpleSoft => isDark ? const Color(0xFF4C1D95).withValues(alpha: 0.38) : const Color(0xFFF5F3FF);
  Color get purpleBorder => isDark ? const Color(0xFFA855F7).withValues(alpha: 0.45) : const Color(0xFFDDD6FE);

  Color get neutralSoft => isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);

  BoxDecoration cardDecoration({Color? borderColor, double radius = 14}) {
    return BoxDecoration(
      color: cardBg,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor ?? border),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.04),
          blurRadius: 12,
          offset: const Offset(0, 3),
        ),
      ],
    );
  }

  static bool isMobile(double width) => width < 700;
  static bool isTablet(double width) => width >= 700 && width < 1120;
  static bool isDesktop(double width) => width >= 1120;
}
