import 'package:flutter/foundation.dart' show PlatformDispatcher, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/app_router.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';

void main() async {
  OAuthCallbackStore.captureInitialOAuthUri();
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[PartnersError] ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[PartnersUnhandled] $error\n$stack');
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

  // Partners portal always operates in Platform Mode against the shared SaaS backend.
  ApiService.isPlatformMode = true;

  await AppConfig.initialize();
  await TenantDomainService.instance.initialize();
  await SupabaseService.initialize();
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
  CallNotificationOverlay.globalNavigatorKey = partnersRootNavigatorKey;
  AuthNotifier.onLogin = (userId, baseUrl) {
    CallService.instance.initialize(userId, baseUrl);
  };
  AuthNotifier.onLogout = () {
    CallService.instance.dispose();
  };
  await container.read(userAppearanceProvider.notifier).initialize();
  await container.read(systemConfigProvider.notifier).loadConfig(
        instituteId: TenantDomainService.instance.instituteId,
        partnerId: TenantDomainService.instance.partnerId,
      );
  await container.read(platformAuthProvider.notifier).ensureRestored();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const EduShamiitPartnersApp(),
    ),
  );
}

String _syncedPartnerLiveChatRingKey = '';

class EduShamiitPartnersApp extends ConsumerWidget {
  const EduShamiitPartnersApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(partnersRouterProvider);
    final userAppearance = ref.watch(userAppearanceProvider);
    final pAuth = ref.watch(platformAuthProvider);
    final ringUser = pAuth.user;
    final ringUserId =
        (ringUser?['id'] ?? ringUser?['user_id'] ?? '').toString().trim();
    final rolesList = ringUser?['roles'] is List ? ringUser!['roles'] as List : const [];
    final firstRoleCode = rolesList.isNotEmpty && rolesList.first is Map
        ? ((rolesList.first as Map)['code'] ?? (rolesList.first as Map)['name'] ?? '').toString().trim()
        : '';
    final ringRole = (ringUser?['role'] ??
            ringUser?['role_code'] ??
            (firstRoleCode.isNotEmpty ? firstRoleCode : null) ??
            (pAuth.isPlatformOwner ? 'platform_owner' : ''))
        .toString()
        .trim();
    final hasLiveChatRingPerm = pAuth.isPlatformOwner ||
        pAuth.isRootPlatformOwner ||
        pAuth.isPartnerScoped ||
        pAuth.hasAnyPermission(const [
          'live_chat.view',
          'live_chat.screen.main.view',
          'platform.live_chat.crud.read',
          'platform.tickets.screen.main.view',
        ]);
    final nextRingKey =
        (pAuth.isAuthenticated && ringUserId.isNotEmpty && hasLiveChatRingPerm)
            ? '$ringUserId|$ringRole'
            : '';
    if (nextRingKey != _syncedPartnerLiveChatRingKey) {
      _syncedPartnerLiveChatRingKey = nextRingKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (nextRingKey.isNotEmpty) {
          LiveChatRingService.instance.initialize(
            userId: ringUserId,
            role: ringRole,
          );
        } else {
          LiveChatRingService.instance.dispose();
        }
      });
    }

    ApiService.isPlatformMode = true;
    ApiService().onUnauthorized ??= () {
      Future.microtask(() {
        final pState = ref.read(platformAuthProvider);
        if (pState.isAuthenticated || (pState.token?.isNotEmpty ?? false)) {
          ref.read(platformAuthProvider.notifier).logout(notifyServer: false);
        }
      });
    };

    final customPrimary =
        parseHexColor(userAppearance.primaryColorHex) ?? const Color(0xFF10B981);
    final themeMode = resolveThemeMode(
      userAppearance.themeMode,
      fallback: ThemeMode.light,
    );

    return MaterialApp.router(
      title: 'EduSHAMIIT Partners Console',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      scrollBehavior: const EduShamiitScrollBehavior(),
      theme: getStudentTheme(
        brightness: Brightness.light,
        primaryColor: customPrimary,
      ),
      darkTheme: getStudentTheme(
        brightness: Brightness.dark,
        primaryColor: customPrimary,
      ),
      routerConfig: router,
      builder: (context, child) {
        final bool isDark = Theme.of(context).brightness == Brightness.dark;
        final Color sysNavBg =
            isDark ? const Color(0xFF0F172A) : Colors.white;

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            statusBarBrightness:
                isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: sysNavBg,
            systemNavigationBarDividerColor:
                isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          child: HorizontalScrollbarPreferenceScope(
            hideHorizontalScrollbar: userAppearance.hideHorizontalScrollbar,
            child: DesktopViewportScale(
              scale: userAppearance.desktopZoomScale,
              child: CallNotificationOverlay(
                navigatorKey: partnersRootNavigatorKey,
                child: LiveChatRingOverlay(
                  onOpenConversation: (convId) {
                    router.go('/platform/live-chat?tab=0&conv=$convId');
                  },
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
