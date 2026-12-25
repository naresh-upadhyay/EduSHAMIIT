import 'package:flutter/foundation.dart' show PlatformDispatcher, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() async {
  OAuthCallbackStore.captureInitialOAuthUri();
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[AdminError] ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[AdminUnhandled] $error\n$stack');
    return true;
  };
  ErrorWidget.builder = (details) => Material(
        color: const Color(0xFFF8FAFC),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 36),
                const SizedBox(height: 12),
                const Text('Something went wrong loading this view.', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                const SizedBox(height: 6),
                if (kDebugMode)
                  Text(details.exceptionAsString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
              ],
            ),
          ),
        ),
      );

  // Resolve live vs local API URL flexibly before any network/Supabase init
  await AppConfig.initialize();
  await TenantDomainService.instance.initialize();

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

  final container = ProviderContainer();

  // Register auth callbacks for real WebRTC CallService & LiveChatRingService
  AuthNotifier.onLogin = (userId, baseUrl) {
    CallService.instance.initialize(userId, baseUrl);
    final loginRole = container.read(authProvider).userData?['role']?.toString();
    LiveChatRingService.instance.initialize(userId: userId, role: loginRole);
    SystemLookupService.instance.ensureLoaded(force: true, platformMode: false);
  };
  AuthNotifier.onLogout = () {
    CallService.instance.dispose();
    LiveChatRingService.instance.dispose();
    SystemLookupService.instance.clearCache();
  };
  CallNotificationOverlay.globalNavigatorKey = rootNavigatorKey;

  // Hydrate user's saved theme/color and restore institute session before first frame
  await container.read(userAppearanceProvider.notifier).initialize();
  await container.read(authProvider.notifier).initialize();
  final authState = container.read(authProvider);
  await container.read(systemConfigProvider.notifier).loadConfig(
      instituteId: authState.userData?['institute_id']?.toString());
  if (authState.userData != null) {
    await container
        .read(userAppearanceProvider.notifier)
        .syncFromProfile(authState.userData!);
  }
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
    SystemLookupService.instance.ensureLoaded(platformMode: false);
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
    ApiService().onUnauthorized ??= () {
      Future.microtask(() {
        if (ref.read(authProvider).isAuthenticated) {
          ref.read(authProvider.notifier).signOut();
        }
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

        Widget appChild = HorizontalScrollbarPreferenceScope(
          hideHorizontalScrollbar: userAppearance.hideHorizontalScrollbar,
          child: DesktopViewportScale(
            scale: userAppearance.desktopZoomScale,
            child: CallNotificationOverlay(
              child: LiveChatRingOverlay(
                onOpenConversation: (convId) {
                  rootNavigatorKey.currentContext
                      ?.go('/admin/live-chat?tab=0&conv=$convId');
                },
                child: child ?? const SizedBox.shrink(),
              ),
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
