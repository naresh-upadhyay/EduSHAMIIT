import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_academic/app_router.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/theme/student_theme.dart';
import 'package:edu_shamiit_core/theme/teacher_theme.dart';
import 'package:edu_shamiit_core/theme/app_scroll_behavior.dart';
import 'package:edu_shamiit_core/providers/role_provider.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/providers/settings_provider.dart';
import 'package:edu_shamiit_core/providers/system_config_provider.dart';
import 'package:edu_shamiit_core/providers/user_appearance_provider.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/widgets/desktop_viewport_scale.dart';
import 'package:edu_shamiit_academic/shared/widgets/call_notification_overlay.dart';

class EduShamiitApp extends ConsumerWidget {
  const EduShamiitApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roleState = ref.watch(roleProvider);
    final router = ref.watch(routerProvider);
    final settingsState = ref.watch(settingsProvider);
    final userAppearance = ref.watch(userAppearanceProvider);
    ref.watch(systemConfigProvider);
    
    // Global interceptor for 401 Unauthorized API responses
    ApiService().onUnauthorized = () {
      Future.microtask(() {
        ref.read(authProvider.notifier).signOut();
      });
    };
    
    final customPrimary = parseHexColor(userAppearance.primaryColorHex);

    // Select theme based on user role
    ThemeData theme;
    ThemeData darkTheme;
    if (roleState.isTeacher) {
      theme = getTeacherTheme(brightness: Brightness.light);
      darkTheme = getTeacherTheme(brightness: Brightness.dark);
    } else {
      theme = getStudentTheme(
          brightness: Brightness.light, primaryColor: customPrimary);
      darkTheme = getStudentTheme(
          brightness: Brightness.dark, primaryColor: customPrimary);
    }

    final fallbackMode =
        (settingsState.settings?.darkMode ?? false) ? ThemeMode.dark : ThemeMode.light;
    final themeMode = resolveThemeMode(
      userAppearance.themeMode,
      fallback: fallbackMode,
    );

    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      scrollBehavior: const EduShamiitScrollBehavior(),
      theme: theme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      routerConfig: router,
      // Wrap the entire app with the incoming call notification overlay
      // and reserve the bottom system navigation bar inset (e.g. Android
      // 3-button navigation / gesture bar) when the soft keyboard is closed
      // so content on every screen, modal, and sheet stays unobscured.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final double bottomSysPad =
            mq.viewInsets.bottom > 0 ? 0.0 : mq.padding.bottom;
        final bool isDark = Theme.of(context).brightness == Brightness.dark;
        final Color sysNavBg =
            isDark ? const Color(0xFF0F172A) : Colors.white;

        Widget appChild = DesktopViewportScale(
          child: CallNotificationOverlay(
            child: child ?? const SizedBox.shrink(),
          ),
        );

        if (bottomSysPad > 0) {
          appChild = ColoredBox(
            color: sysNavBg,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomSysPad),
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: true,
                child: appChild,
              ),
            ),
          );
        }

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            statusBarBrightness:
                isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: sysNavBg,
            systemNavigationBarDividerColor: isDark
                ? const Color(0xFF1E293B)
                : const Color(0xFFE2E8F0),
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          child: appChild,
        );
      },
    );
  }
}
