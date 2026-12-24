import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/student_colors.dart';
import 'responsive_dialog_padding.dart';

/// Crisp instant page transition for Flutter Web so route changes behave like
/// real web page loads (no center-screen zoom/popup or mobile slide animation).
class InstantWebPageTransitionsBuilder extends PageTransitionsBuilder {
  const InstantWebPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      child;
}

/// Shared high-contrast Switch theme so toggles are unmistakably distinct
/// in both ON and OFF states on Light and Dark surfaces.
SwitchThemeData buildAppSwitchTheme({
  required bool isDark,
  required Color activePrimary,
}) {
  return SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return Colors.white.withValues(alpha: 0.72);
      }
      return isDark && !states.contains(WidgetState.selected)
          ? const Color(0xFFF8FAFC)
          : Colors.white;
    }),
    trackColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        if (states.contains(WidgetState.selected)) {
          return activePrimary.withValues(alpha: 0.45);
        }
        return isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
      }
      if (states.contains(WidgetState.selected)) return activePrimary;
      return isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) {
        return activePrimary.withValues(alpha: 0.25);
      }
      return isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8);
    }),
    trackOutlineWidth: WidgetStateProperty.all(1.5),
    thumbIcon: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) {
        return Icon(
          Icons.check_rounded,
          size: 14,
          color: states.contains(WidgetState.disabled)
              ? activePrimary.withValues(alpha: 0.6)
              : activePrimary,
        );
      }
      return Icon(
        Icons.close_rounded,
        size: 11,
        color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
      );
    }),
  );
}

const PageTransitionsTheme _webAwarePageTransitionsTheme = kIsWeb
    ? PageTransitionsTheme(
        builders: {
          TargetPlatform.android: InstantWebPageTransitionsBuilder(),
          TargetPlatform.iOS: InstantWebPageTransitionsBuilder(),
          TargetPlatform.fuchsia: InstantWebPageTransitionsBuilder(),
          TargetPlatform.linux: InstantWebPageTransitionsBuilder(),
          TargetPlatform.macOS: InstantWebPageTransitionsBuilder(),
          TargetPlatform.windows: InstantWebPageTransitionsBuilder(),
        },
      )
    : PageTransitionsTheme();

InputDecorationTheme buildInputDecorationTheme({
  required Brightness brightness,
  required Color primaryColor,
}) {
  final isDark = brightness == Brightness.dark;
  return InputDecorationTheme(
    filled: true,
    fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
        width: 1.25,
      ),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8),
        width: 1.25,
      ),
    ),
    disabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
        width: 1.1,
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: primaryColor, width: 2.0),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Colors.red, width: 1.4),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Colors.red, width: 2.0),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
  );
}

ThemeData getStudentTheme({Brightness brightness = Brightness.light, Color? primaryColor}) {
  final isDark = brightness == Brightness.dark;
  final baseTheme = isDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  
  final activePrimary = primaryColor ?? StudentColors.primary;
  final bgColor = isDark ? StudentColors.darkBackground : StudentColors.background;
  final surfaceColor = isDark ? StudentColors.darkSurface : StudentColors.surface;
  final textColor = isDark ? StudentColors.darkText : StudentColors.text;
  final textColor2 = isDark ? StudentColors.darkText2 : StudentColors.text2;
  final textColor3 = isDark ? StudentColors.darkText3 : StudentColors.text3;

  return baseTheme.copyWith(
    primaryColor: activePrimary,
    scaffoldBackgroundColor: bgColor,
    pageTransitionsTheme: _webAwarePageTransitionsTheme,
    colorScheme: ColorScheme.fromSeed(
      seedColor: activePrimary,
      brightness: brightness,
      primary: activePrimary,
      secondary: StudentColors.accent,
      surface: surfaceColor,
      error: StudentColors.error,
    ),

    // Text Theme - Use Google Fonts to load Outfit and DM Sans
    textTheme: GoogleFonts.dmSansTextTheme(baseTheme.textTheme).copyWith(
      displayLarge: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.displayLarge?.copyWith(
          fontSize: 32,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
      ),
      displayMedium: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.displayMedium?.copyWith(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
      headlineLarge: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.headlineLarge?.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          color: textColor,
        ),
      ),
      headlineMedium: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.headlineMedium?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
      headlineSmall: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.headlineSmall?.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
      titleLarge: GoogleFonts.outfit(
        textStyle: baseTheme.textTheme.titleLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
      titleMedium: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
      bodyLarge: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.bodyLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: textColor,
        ),
      ),
      bodyMedium: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: textColor2,
        ),
      ),
      bodySmall: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.bodySmall?.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: textColor3,
        ),
      ),
      labelLarge: GoogleFonts.dmSans(
        textStyle: baseTheme.textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    ),

    // App Bar Theme
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: textColor),
    ),

    // Tab Bar Theme
    tabBarTheme: TabBarThemeData(
      labelColor: activePrimary,
      unselectedLabelColor: textColor2,
      indicatorColor: activePrimary,
    ),

    // Progress Indicator Theme
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: activePrimary,
      linearTrackColor: activePrimary.withValues(alpha: 0.16),
    ),

    // Switch Theme — crisp elevated white thumb on vibrant track when ON,
    // clear outlined slate track + tactile white thumb when OFF (both Light & Dark)
    switchTheme: buildAppSwitchTheme(
      isDark: isDark,
      activePrimary: activePrimary,
    ),

    // Checkbox Theme
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return activePrimary;
        return null;
      }),
    ),

    // Floating Action Button Theme
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: activePrimary,
      foregroundColor: Colors.white,
    ),

    // Text & Outlined & Filled Button Themes
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: activePrimary),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: activePrimary,
        side: BorderSide(color: activePrimary.withValues(alpha: 0.5)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: activePrimary,
        foregroundColor: Colors.white,
      ),
    ),

    // Card Theme
    cardTheme: CardThemeData(
      color: surfaceColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      margin: EdgeInsets.zero,
    ),

    // Elevated Button Theme
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: activePrimary,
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

    // Input Decoration Theme (crisp visible outer boundary in Light & Dark)
    inputDecorationTheme: buildInputDecorationTheme(
      brightness: brightness,
      primaryColor: activePrimary,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: isDark ? StudentColors.darkSurface : Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      insetPadding: const ResponsiveInsetPadding(),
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
          return activePrimary;
        }
        if (states.contains(WidgetState.hovered)) {
          return activePrimary.withValues(alpha: 0.85);
        }
        return isDark ? Colors.white.withValues(alpha: 0.35) : Colors.black.withValues(alpha: 0.3);
      }),
      trackColor: WidgetStateProperty.all(
        isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
      ),
      trackBorderColor: WidgetStateProperty.all(Colors.transparent),
    ),
  );
}