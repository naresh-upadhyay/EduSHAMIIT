import 'package:flutter/material.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() async {
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Supabase
  await SupabaseService.initialize();

  // Initialize Cache Service
  await CacheService().init();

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
  // Await auth restoration before the app UI starts
  await container.read(authProvider.notifier).initialize();
  final authState = container.read(authProvider);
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

    Color? customPrimary;
    if (systemConfig != null) {
      try {
        final hex = systemConfig.primaryColor.replaceAll('#', '');
        customPrimary = Color(int.parse('FF$hex', radix: 16));
      } catch (_) {}
    }

    ThemeMode themeMode = ThemeMode.dark;
    if (systemConfig != null) {
      if (systemConfig.theme == "Light") {
        themeMode = ThemeMode.light;
      } else if (systemConfig.theme == "Dark") {
        themeMode = ThemeMode.dark;
      } else if (systemConfig.theme == "System Mode" ||
          systemConfig.theme == "System") {
        themeMode = ThemeMode.system;
      }
    }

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
        return CallNotificationOverlay(
          child: LiveChatRingOverlay(
            onOpenConversation: (convId) {
              rootNavigatorKey.currentContext?.go('/admin/live-chat?tab=0&conv=$convId');
            },
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}
