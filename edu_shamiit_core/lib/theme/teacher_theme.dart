import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/teacher_colors.dart';
import 'responsive_dialog_padding.dart';
import 'student_theme.dart' show InstantWebPageTransitionsBuilder;

ThemeData getTeacherTheme({Brightness brightness = Brightness.light}) {
  final isDark = brightness == Brightness.dark;
  const primaryColor = TeacherColors.primary;
  final baseTheme = isDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  
  return baseTheme.copyWith(
    primaryColor: TeacherColors.primary,
    scaffoldBackgroundColor: TeacherColors.background,
    pageTransitionsTheme: kIsWeb
        ? const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: InstantWebPageTransitionsBuilder(),
              TargetPlatform.iOS: InstantWebPageTransitionsBuilder(),
              TargetPlatform.fuchsia: InstantWebPageTransitionsBuilder(),
              TargetPlatform.linux: InstantWebPageTransitionsBuilder(),
              TargetPlatform.macOS: InstantWebPageTransitionsBuilder(),
              TargetPlatform.windows: InstantWebPageTransitionsBuilder(),
            },
          )
        : const PageTransitionsTheme(),
    colorScheme: ColorScheme.fromSeed(
      seedColor: TeacherColors.primary,
      brightness: brightness,
      primary: TeacherColors.primary,
      secondary: TeacherColors.accent,
      surface: TeacherColors.surface,
      error: TeacherColors.error,
    ),

    // Text Theme - Use Google Fonts to load Outfit and DM Sans
    textTheme: GoogleFonts.dmSansTextTheme(baseTheme.textTheme).copyWith(
      displayLarge: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.displayLarge?.copyWith(
          fontSize: 32,
          fontWeight: FontWeight.w800,
          color: TeacherColors.text,
        ),
      ),
      displayMedium: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.displayMedium?.copyWith(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: TeacherColors.text,
        ),
      ),
      headlineLarge: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.headlineLarge?.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          color: TeacherColors.text,
        ),
      ),
      headlineMedium: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.headlineMedium?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: TeacherColors.text,
        ),
      ),
      headlineSmall: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.headlineSmall?.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: TeacherColors.text,
        ),
      ),
      titleLarge: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.titleLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: TeacherColors.text,
        ),
      ),
      titleMedium: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: TeacherColors.text,
        ),
      ),
      bodyLarge: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.bodyLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: TeacherColors.text,
        ),
      ),
      bodyMedium: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: TeacherColors.text2,
        ),
      ),
      bodySmall: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.bodySmall?.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: TeacherColors.text3,
        ),
      ),
      labelLarge: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    ),

    // App Bar Theme
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: TeacherColors.text),
    ),

    // Card Theme
    cardTheme: CardThemeData(
      color: TeacherColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      margin: EdgeInsets.zero,
    ),

    // Elevated Button Theme
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: TeacherColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: GoogleFonts.dmSans(
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      insetPadding: ResponsiveInsetPadding(),
    ),
    scrollbarTheme: ScrollbarThemeData(
      interactive: true,
      thickness: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered) || states.contains(WidgetState.dragged)) {
          return 10.0;
        }
        return 8.0;
      }),
      radius: const Radius.circular(4),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.dragged)) {
          return primaryColor;
        }
        if (states.contains(WidgetState.hovered)) {
          return primaryColor.withValues(alpha: 0.85);
        }
        return isDark ? Colors.white.withValues(alpha: 0.35) : Colors.black.withValues(alpha: 0.3);
      }),
      trackColor: WidgetStateProperty.all(
        isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
      ),
      trackBorderColor: WidgetStateProperty.all(Colors.transparent),
    ),

    // Switch Theme
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white.withValues(alpha: 0.72);
          }
          return isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8);
        }
        if (states.contains(WidgetState.selected)) return Colors.white;
        return isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B);
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          if (states.contains(WidgetState.selected)) {
            return primaryColor.withValues(alpha: 0.45);
          }
          return isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
        }
        if (states.contains(WidgetState.selected)) return primaryColor;
        return isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8);
      }),
      trackOutlineWidth: WidgetStateProperty.all(1.5),
      thumbIcon: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return Icon(
            Icons.check_rounded,
            size: 14,
            color: states.contains(WidgetState.disabled)
                ? primaryColor.withValues(alpha: 0.6)
                : primaryColor,
          );
        }
        return null;
      }),
    ),
  );
}