import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/app_router.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';

void main() async {
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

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
  await container.read(userAppearanceProvider.notifier).initialize();
  await container.read(platformAuthProvider.notifier).ensureRestored();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const EduShamiitPartnersApp(),
    ),
  );
}

class EduShamiitPartnersApp extends ConsumerWidget {
  const EduShamiitPartnersApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(partnersRouterProvider);
    final userAppearance = ref.watch(userAppearanceProvider);

    ApiService.isPlatformMode = true;
    ApiService().onUnauthorized = () {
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
          child: DesktopViewportScale(
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}
