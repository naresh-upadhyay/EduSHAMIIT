import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_analytics_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_compliance_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_config_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_dashboard_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_data_backups_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_domains_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_login_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_school_detail_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_school_register_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_subscriptions_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_support_sessions_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_tickets_screen.dart';

final partnersRootNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'partnersRoot',
);
final platformShellKey = GlobalKey<NavigatorState>(
  debugLabel: 'platformShell',
);

class _PartnersRouterNotifier extends ChangeNotifier {
  final Ref _ref;
  _PartnersRouterNotifier(this._ref) {
    _ref.listen<PlatformAuthState>(
      platformAuthProvider,
      (_, __) => notifyListeners(),
    );
  }
}

final partnersRouterProvider = Provider<GoRouter>((ref) {
  final notifier = _PartnersRouterNotifier(ref);

  return GoRouter(
    navigatorKey: partnersRootNavigatorKey,
    initialLocation: '/login',
    refreshListenable: notifier,
    redirect: (context, state) {
      final platformAuth = ref.read(platformAuthProvider);
      final path = state.uri.path;

      ApiService.isPlatformMode = true;
      ApiService.platformUser = platformAuth.user;

      final isLoginRoute = path == '/login' || path == '/platform/login';
      if (isLoginRoute) {
        if (platformAuth.isAuthenticated) return '/platform/dashboard';
        return null;
      }

      if (path == '/' || path.isEmpty) {
        return platformAuth.isAuthenticated ? '/platform/dashboard' : '/login';
      }

      if (!platformAuth.isAuthenticated) {
        return '/login';
      }

      // Normalize clean top-level aliases onto /platform/* shell routes
      if (!path.startsWith('/platform')) {
        if (path == '/dashboard') return '/platform/dashboard';
        if (path == '/domains') return '/platform/domains';
        if (path == '/schools') return '/platform/schools';
        return '/platform/dashboard';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        builder: (_, __) => const PlatformLoginScreen(),
      ),
      GoRoute(
        path: '/platform/login',
        builder: (_, __) => const PlatformLoginScreen(),
      ),
      ShellRoute(
        navigatorKey: platformShellKey,
        builder: (context, state, child) => PlatformShellScreen(child: child),
        routes: [
          GoRoute(
            path: '/platform',
            redirect: (_, __) => '/platform/dashboard',
          ),
          GoRoute(
            path: '/platform/dashboard',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: PlatformDashboardScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/schools',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: AdminSchoolsScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/schools/register',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: PlatformSchoolRegisterScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/schools/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              child: PlatformSchoolDetailScreen(
                schoolId: state.pathParameters['id']!,
              ),
            ),
          ),
          GoRoute(
            path: '/platform/school-users',
            redirect: (_, __) => '/platform/schools',
          ),
          GoRoute(
            path: '/platform/users',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_users'),
              child: AdminUsersScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/roles',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_roles_$tab'),
                child: AdminRolesScreen(initialTab: tab),
              );
            },
          ),
          GoRoute(
            path: '/platform/roles/matrix',
            redirect: (_, __) => '/platform/roles?tab=2',
          ),
          GoRoute(
            path: '/platform/subscriptions/plans',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_sub_plans'),
              child: PlatformSubscriptionsScreen(initialTab: 0),
            ),
          ),
          GoRoute(
            path: '/platform/subscriptions',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey(
                'plat_sub_list_${state.uri.queryParameters['school_id'] ?? ''}_${state.uri.queryParameters['plan'] ?? ''}',
              ),
              child: PlatformSubscriptionsScreen(
                initialTab: 1,
                initialSchoolId: state.uri.queryParameters['school_id'],
                initialPlanCode: state.uri.queryParameters['plan'],
              ),
            ),
          ),
          GoRoute(
            path: '/platform/billing',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey(
                'plat_sub_billing_${state.uri.queryParameters['school_id'] ?? ''}',
              ),
              child: PlatformSubscriptionsScreen(
                initialTab: 2,
                initialSchoolId: state.uri.queryParameters['school_id'],
              ),
            ),
          ),
          GoRoute(
            path: '/platform/analytics',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_analytics_$tab'),
                child: PlatformAnalyticsScreen(initialTab: tab),
              );
            },
          ),
          GoRoute(
            path: '/platform/analytics/revenue',
            redirect: (_, __) => '/platform/analytics?tab=0',
          ),
          GoRoute(
            path: '/platform/analytics/usage',
            redirect: (_, __) => '/platform/analytics?tab=1',
          ),
          GoRoute(
            path: '/platform/support-sessions',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey(
                'plat_ss_${state.uri.queryParameters['school_id'] ?? ''}',
              ),
              child: PlatformSupportSessionsScreen(
                preselectedSchoolId: state.uri.queryParameters['school_id'],
              ),
            ),
          ),
          GoRoute(
            path: '/platform/support-sessions/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey('plat_ss_det_${state.pathParameters['id']}'),
              child: PlatformSupportSessionsScreen(
                detailSessionId: state.pathParameters['id']!,
              ),
            ),
          ),
          GoRoute(
            path: '/platform/audit-logs',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_audit'),
              child: AuditLogScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/config',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_config'),
              child: PlatformConfigScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/domains',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey(
                'plat_domains_${state.uri.queryParameters['school_id'] ?? 'all'}',
              ),
              child: PlatformDomainsScreen(
                preselectedSchoolId: state.uri.queryParameters['school_id'],
              ),
            ),
          ),
          GoRoute(
            path: '/platform/data-management',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_data_0'),
              child: PlatformDataBackupsScreen(initialTab: 0),
            ),
          ),
          GoRoute(
            path: '/platform/backups',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_data_1'),
              child: PlatformDataBackupsScreen(initialTab: 1),
            ),
          ),
          GoRoute(
            path: '/platform/data-management/deletions',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_data_2'),
              child: PlatformDataBackupsScreen(initialTab: 2),
            ),
          ),
          GoRoute(
            path: '/platform/data-management/integrity',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_data_3'),
              child: PlatformDataBackupsScreen(initialTab: 3),
            ),
          ),
          GoRoute(
            path: '/platform/tickets',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_tickets'),
              child: PlatformTicketsScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/support',
            redirect: (_, __) => '/platform/tickets',
          ),
          GoRoute(
            path: '/platform/modules',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_modules_$tab'),
                child: ModuleToggleScreen(initialTab: tab),
              );
            },
          ),
          GoRoute(
            path: '/platform/compliance',
            redirect: (_, __) => '/platform/compliance/documents',
          ),
          GoRoute(
            path: '/platform/compliance/documents',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_comp_0'),
              child: PlatformComplianceScreen(initialTab: 0),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/agreements',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_comp_1'),
              child: PlatformComplianceScreen(initialTab: 1),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/data-requests',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_comp_2'),
              child: PlatformComplianceScreen(initialTab: 2),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/retention',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_comp_3'),
              child: PlatformComplianceScreen(initialTab: 3),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/governance',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_comp_4'),
              child: PlatformComplianceScreen(initialTab: 4),
            ),
          ),
          GoRoute(
            path: '/platform/notifications',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_notif'),
              child: AlertsNotificationsScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/infra',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_infra'),
              child: AdminInfraMonitorScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/apis',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_apis'),
              child: ApisScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/lookups',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_lookups'),
              child: LookupManagementScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/work',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_work_$tab'),
                child: WorkManagementScreen(initialTabIndex: tab),
              );
            },
          ),
          GoRoute(
            path: '/platform/work/board',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_work_0'),
              child: WorkManagementScreen(initialTabIndex: 0),
            ),
          ),
          GoRoute(
            path: '/platform/work/list',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_work_1'),
              child: WorkManagementScreen(initialTabIndex: 1),
            ),
          ),
          GoRoute(
            path: '/platform/work/backlog',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_work_2'),
              child: WorkManagementScreen(initialTabIndex: 2),
            ),
          ),
          GoRoute(
            path: '/platform/work/sprints',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_work_3'),
              child: WorkManagementScreen(initialTabIndex: 3),
            ),
          ),
          GoRoute(
            path: '/platform/work/team',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_work_4'),
              child: WorkManagementScreen(initialTabIndex: 4),
            ),
          ),
          GoRoute(
            path: '/platform/vault',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: VaultSecretsScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/calendar',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: UniversalCalendarScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/announcements',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: AnnouncementsScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/messages',
            pageBuilder: (_, state) => NoTransitionPage(
              child: MessagingScreen(
                initialChatId: state.uri.queryParameters['chat_id'],
                role: 'platform_owner',
              ),
            ),
          ),
          GoRoute(
            path: '/platform/ai-chat',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: AiChatScreen(launchedFrom: 'platform'),
            ),
          ),
          GoRoute(
            path: '/platform/security',
            redirect: (_, __) => '/platform/profile',
          ),
          GoRoute(
            path: '/platform/profile',
            pageBuilder: (_, __) => NoTransitionPage(
              key: const ValueKey('plat_profile'),
              child: Consumer(
                builder: (context, ref, _) => MyProfileScreen(
                  onSignOut: () async {
                    await ref.read(platformAuthProvider.notifier).logout();
                    if (context.mounted) context.go('/login');
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    ],
  );
});
