import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_admin/platform/platform_providers.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() async {
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  // Resolve live vs local API URL flexibly before any network/Supabase init
  await AppConfig.initialize();

  // Initialize Supabase
  await SupabaseService.initialize();

  // Initialize Cache Service
  await CacheService().init();

  if (!kIsWeb) {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
      ),
    );
  }

  // Register auth callbacks for real WebRTC CallService & LiveChatRingService
  AuthNotifier.onLogin = (userId, baseUrl) {
    CallService.instance.initialize(userId, baseUrl);
    LiveChatRingService.instance.initialize(userId: userId);
  };
  AuthNotifier.onLogout = () {
    CallService.instance.dispose();
    LiveChatRingService.instance.dispose();
  };
  CallNotificationOverlay.globalNavigatorKey = rootNavigatorKey;

  final container = ProviderContainer();
  // Hydrate user's saved theme/color immediately, then restore both school & platform sessions before first frame
  await container.read(userAppearanceProvider.notifier).initialize();
  await container.read(authProvider.notifier).initialize();
  final authState = container.read(authProvider);
  await container.read(systemConfigProvider.notifier).loadConfig(
      schoolId: authState.userData?['school_id']?.toString());
  if (authState.userData != null) {
    await container
        .read(userAppearanceProvider.notifier)
        .syncFromProfile(authState.userData!);
  }
  await container.read(platformAuthProvider.notifier).ensureRestored();
  if (authState.role != UserRole.unknown) {
    container.read(roleProvider.notifier).setRole(authState.role);
  } else if (authState.userData?['role'] != null) {
    container
        .read(roleProvider.notifier)
        .setRoleFromString(authState.userData!['role'].toString());
  }

  // If user is already authenticated on app launch, initialize CallService immediately
  final currentUserId = authState.userData?['id'] as String? ?? '';
  final currentUserRole = authState.userData?['role'] as String?;
  if (currentUserId.isNotEmpty) {
    CallService.instance.initialize(currentUserId, AppConfig.baseUrl);
    LiveChatRingService.instance.initialize(userId: currentUserId, role: currentUserRole);
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const EduShamiitAdminApp(),
    ),
  );
}

class EduShamiitAdminApp extends ConsumerWidget {
  const EduShamiitAdminApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final systemConfig = ref.watch(systemConfigProvider);

    // Global interceptor for 401 Unauthorized API responses
    ApiService().onUnauthorized = () {
      Future.microtask(() {
        ref.read(authProvider.notifier).signOut();
      });
    };

    final userAppearance = ref.watch(userAppearanceProvider);

    Color? customPrimary = parseHexColor(userAppearance.primaryColorHex);
    if (customPrimary == null && systemConfig != null) {
      customPrimary = parseHexColor(systemConfig.primaryColor);
    }
    customPrimary ??= const Color(0xFF10B981);

    final fallbackThemeMode = systemConfig != null
        ? resolveThemeMode(systemConfig.theme, fallback: ThemeMode.light)
        : ThemeMode.light;
    final themeMode = resolveThemeMode(
      userAppearance.themeMode,
      fallback: fallbackThemeMode,
    );

    return MaterialApp.router(
      title: systemConfig?.systemTitle ?? 'EduSHAMIIT Admin Suite',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      scrollBehavior: const EduShamiitScrollBehavior(),
      theme: getStudentTheme(
          brightness: Brightness.light, primaryColor: customPrimary),
      darkTheme: getStudentTheme(
          brightness: Brightness.dark, primaryColor: customPrimary),
      routerConfig: router,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final double bottomSysPad =
            mq.viewInsets.bottom > 0 ? 0.0 : mq.padding.bottom;
        final bool isDark = Theme.of(context).brightness == Brightness.dark;
        final Color sysNavBg =
            isDark ? const Color(0xFF0F172A) : Colors.white;

        Widget appChild = DesktopViewportScale(
          child: CallNotificationOverlay(
            child: LiveChatRingOverlay(
              onOpenConversation: (convId) {
                rootNavigatorKey.currentContext
                    ?.go('/admin/live-chat?tab=0&conv=$convId');
              },
              child: child ?? const SizedBox.shrink(),
            ),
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
