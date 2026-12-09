import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/super_admin_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_timetable_screen.dart';
// MyProfileScreen is now universally imported from edu_shamiit_core
import 'package:edu_shamiit_admin/screens/modules/schools/schools_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/infra/infra_monitor_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/users/users_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/config/system_config_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/roles/admin_roles_screen.dart';
import 'package:edu_shamiit_admin/screens/tabs/finance_tab.dart';
import 'package:edu_shamiit_admin/screens/modules/tickets/contact_queries_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/tickets/live_chat_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/quick_access_screens.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/emergency_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/driver_management_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/route_management_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/recruit/recruitment_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_overview_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_onboarding_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_training_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_policies_screen.dart';
import 'package:edu_shamiit_admin/platform/platform_providers.dart';
import 'package:edu_shamiit_admin/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_login_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/school_activation_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_dashboard_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_school_register_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_school_detail_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_subscriptions_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_analytics_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_support_sessions_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_config_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_data_backups_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_tickets_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_compliance_screen.dart';

final adminShellKey = GlobalKey<NavigatorState>(debugLabel: 'adminShell');
final platformShellKey = GlobalKey<NavigatorState>(debugLabel: 'platformShell');
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'adminRoot');

class RouterNotifier extends ChangeNotifier {
  final Ref _ref;
  RouterNotifier(this._ref) {
    _ref.listen<AuthState>(
      authProvider,
      (previous, next) {
        if (previous?.isAuthenticated != next.isAuthenticated) {
          notifyListeners();
        }
      },
    );
    _ref.listen<PlatformAuthState>(
      platformAuthProvider,
      (previous, next) {
        if (previous?.isAuthenticated != next.isAuthenticated ||
            previous?.permissions.length != next.permissions.length) {
          notifyListeners();
        }
      },
    );
    _ref.listen<SupportSessionState>(
      supportSessionProvider,
      (previous, next) {
        if (previous?.isActive != next.isActive) {
          notifyListeners();
        }
      },
    );
    _ref.listen<PermissionState>(
      permissionProvider,
      (previous, next) {
        if (previous?.isLoaded != next.isLoaded ||
            previous?.permVersion != next.permVersion ||
            previous?.roleName != next.roleName) {
          notifyListeners();
        }
      },
    );
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = RouterNotifier(ref);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: notifier,
    redirect: (context, state) {
      if (state.uri.path == '/' && Uri.base.hasFragment && Uri.base.fragment.startsWith('/careers')) {
        return Uri.base.fragment;
      }
      final authState = ref.read(authProvider);
      final platformAuth = ref.read(platformAuthProvider);
      final supportSess = ref.read(supportSessionProvider);
      final loggedIn = authState.isAuthenticated;
      final path = state.uri.path;
      ApiService.isPlatformMode = path.startsWith('/platform');
      ApiService.platformUser = platformAuth.user;

      // Dedicated Platform Owner Administration Route Guard (strictly isolated)
      if (path == '/activate-school-admin') {
        return null;
      }
      if (path == '/platform/login') {
        if (platformAuth.isAuthenticated) return '/platform/dashboard';
        return null;
      }
      if (path.startsWith('/platform')) {
        if (!platformAuth.isAuthenticated) return '/platform/login';
        return null;
      }
      if (path == '/admin/schools' || path == '/admin/infra' || path == '/admin/apis') {
        if (platformAuth.isAuthenticated) {
          return '/platform/${path.split('/').last}';
        }
        return loggedIn ? '/admin/dashboard' : '/login';
      }
      if (path == '/admin/modules') {
        if (platformAuth.isAuthenticated) {
          return state.uri.hasQuery ? '/platform/modules?${state.uri.query}' : '/platform/modules';
        }
        return loggedIn ? '/admin/dashboard' : '/login';
      }
      if (path == '/admin/support') {
        if (platformAuth.isAuthenticated) {
          return '/platform/tickets';
        }
        return loggedIn ? '/admin/dashboard' : '/login';
      }

      // Allow active audited support session into School ERP routes
      if (supportSess.isActive && platformAuth.isAuthenticated && path.startsWith('/admin')) {
        return null;
      }

      final isPublic = path == '/' ||
          path == '/login' ||
          path == '/forgot-password' ||
          path == '/otp-verification' ||
          path == '/reset-password' ||
          path == '/password-reset-success' ||
          path == '/contact' ||
          path == '/privacy-policy' ||
          path == '/terms-conditions' ||
          path == '/get-started' ||
          path == '/faq' ||
          path == '/user-guides' ||
          path == '/help-center' ||
          path.startsWith('/careers');

      if (!loggedIn && !isPublic) {
        final dest = state.uri.toString();
        if (dest.startsWith('/meet/')) {
          return '/login?redirect=${Uri.encodeComponent(dest)}';
        }
        return '/login';
      }
      if (loggedIn && isPublic) {
        final redir = state.uri.queryParameters['redirect'];
        if (redir != null && redir.startsWith('/meet/')) {
          return redir;
        }
        if (path.startsWith('/careers') ||
            path == '/contact' ||
            path == '/help-center' ||
            path == '/privacy-policy' ||
            path == '/terms-conditions' ||
            path == '/faq' ||
            path == '/user-guides') {
          return null; // Allow authenticated users to preview / view public informational portals
        }
        final perm = ref.read(permissionProvider);
        if (perm.isLoaded) {
          if (!perm.isSystemRoot &&
              perm.canAccessRoute('/driver/dashboard') &&
              !perm.canAccessRoute('/admin/dashboard')) {
            return '/driver/dashboard';
          }
          return '/admin/dashboard';
        }
        final role = authState.userData?['role']?.toString().toLowerCase();
        if (role == 'driver') {
          return '/driver/dashboard';
        }
        return '/admin/dashboard';
      }
      if (loggedIn && !isPublic) {
        final perm = ref.read(permissionProvider);
        if (perm.isLoaded) {
          if (!perm.isSystemRoot) {
            if ((path.startsWith('/admin') || path == '/dashboard') &&
                perm.portalAccess.toUpperCase() == 'ACADEMIC') {
              return '/unauthorized';
            }
            if (path != '/unauthorized' &&
                !path.startsWith('/meet/') &&
                !path.startsWith('/careers') &&
                path != '/dashboard' &&
                !perm.canAccessRoute(path)) {
              if (perm.canAccessRoute('/driver/dashboard') &&
                  !perm.canAccessRoute('/admin/dashboard')) {
                return '/driver/dashboard';
              }
              if (path != '/admin/dashboard' &&
                  perm.canAccessRoute('/admin/dashboard')) {
                return '/admin/dashboard';
              }
              return '/unauthorized';
            }
          }
          return null;
        }
        final role = authState.userData?['role']?.toString().toLowerCase() ?? '';
        if (role == 'driver' && !path.startsWith('/driver') && !path.startsWith('/meet/') && !path.startsWith('/careers')) {
          return '/driver/dashboard';
        }
        if ((role == 'student' || role == 'parent' || role == 'teacher') &&
            (path.startsWith('/admin') || path == '/dashboard')) {
          return '/unauthorized';
        }
      }
      return null;
    },
    routes: [
      ShellRoute(
        builder: (context, state, child) => PublicSupportShell(
          currentPath: state.uri.path,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedHomeScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                );
              },
            ),
          ),
          GoRoute(
            path: '/contact',
            builder: (context, state) {
              final trackRef = state.uri.queryParameters['ref'];
              return Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  return SharedContactUsScreen(
                    systemName: config?.systemName,
                    systemLogo: config?.systemLogo,
                    illustrationUrl: 'assets/images/contact_illustration.png',
                    initialTrackRef: trackRef,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/privacy-policy',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedPrivacyPolicyScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                  illustrationUrl: 'assets/images/privacy_illustration.png',
                );
              },
            ),
          ),
          GoRoute(
            path: '/terms-conditions',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedTermsConditionsScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                  illustrationUrl: 'assets/images/terms_illustration.png',
                );
              },
            ),
          ),
          GoRoute(
            path: '/get-started',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedGetStartedScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                );
              },
            ),
          ),
          GoRoute(
            path: '/faq',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedFaqScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                  illustrationUrl: 'assets/images/faq_illustration.png',
                );
              },
            ),
          ),
          GoRoute(
            path: '/user-guides',
            builder: (context, state) {
              final category = state.uri.queryParameters['category'];
              final article = state.uri.queryParameters['article'];
              return Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  return SharedUserGuidesScreen(
                    systemName: config?.systemName,
                    systemLogo: config?.systemLogo,
                    illustrationUrl: 'assets/images/user_guide_illustration.png',
                    videoIllustrationUrl: 'assets/images/video_tutorials_illustration.png',
                    initialCategory: category,
                    initialArticleId: article,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/help-center',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedHelpCenterScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                  illustrationUrl: 'assets/images/help_center_illustration.png',
                );
              },
            ),
          ),
          GoRoute(
            path: '/careers',
            builder: (context, state) => Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedCareersScreen(
                  systemName: config?.systemName,
                  systemLogo: config?.systemLogo,
                );
              },
            ),
          ),
          GoRoute(
            path: '/careers/jobs/:slug',
            builder: (context, state) {
              final slug = state.pathParameters['slug'] ?? '';
              return Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  return SharedJobDetailsScreen(
                    slug: slug,
                    systemName: config?.systemName,
                    systemLogo: config?.systemLogo,
                  );
                },
              );
            },
          ),
        ],
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => const AdminLoginScreen(),
      ),
      GoRoute(
        path: '/platform/login',
        builder: (context, state) => const PlatformLoginScreen(),
      ),
      GoRoute(
        path: '/activate-school-admin',
        builder: (context, state) => SchoolActivationScreen(
          initialToken: state.uri.queryParameters['token'],
        ),
      ),
      ShellRoute(
        navigatorKey: platformShellKey,
        builder: (context, state, child) => PlatformShellScreen(child: child),
        routes: [
          GoRoute(path: '/platform', redirect: (_, __) => '/platform/dashboard'),
          GoRoute(path: '/platform/dashboard', pageBuilder: (_, __) => const NoTransitionPage(child: PlatformDashboardScreen())),
          GoRoute(path: '/platform/schools', pageBuilder: (_, __) => const NoTransitionPage(child: AdminSchoolsScreen())),
          GoRoute(path: '/platform/schools/register', pageBuilder: (_, __) => const NoTransitionPage(child: PlatformSchoolRegisterScreen())),
          GoRoute(
            path: '/platform/schools/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              child: PlatformSchoolDetailScreen(schoolId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(path: '/platform/school-users', redirect: (_, __) => '/platform/schools'),
          GoRoute(path: '/platform/users', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_users'), child: AdminUsersScreen())),
          GoRoute(
            path: '/platform/roles',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(key: ValueKey('plat_roles_$tab'), child: AdminRolesScreen(initialTab: tab));
            },
          ),
          GoRoute(path: '/platform/roles/matrix', redirect: (_, __) => '/platform/roles?tab=2'),
          GoRoute(path: '/platform/subscriptions/plans', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_sub_plans'), child: PlatformSubscriptionsScreen(initialTab: 0))),
          GoRoute(
            path: '/platform/subscriptions',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey('plat_sub_list_${state.uri.queryParameters['school_id'] ?? ''}_${state.uri.queryParameters['plan'] ?? ''}'),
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
              key: ValueKey('plat_sub_billing_${state.uri.queryParameters['school_id'] ?? ''}'),
              child: PlatformSubscriptionsScreen(
                initialTab: 2,
                initialSchoolId: state.uri.queryParameters['school_id'],
              ),
            ),
          ),
          GoRoute(
            path: '/platform/analytics',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_analytics_$tab'),
                child: PlatformAnalyticsScreen(initialTab: tab),
              );
            },
          ),
          GoRoute(path: '/platform/analytics/revenue', redirect: (_, __) => '/platform/analytics?tab=0'),
          GoRoute(path: '/platform/analytics/usage', redirect: (_, __) => '/platform/analytics?tab=1'),
          GoRoute(
            path: '/platform/support-sessions',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey('plat_ss_${state.uri.queryParameters['school_id'] ?? ''}'),
              child: PlatformSupportSessionsScreen(preselectedSchoolId: state.uri.queryParameters['school_id']),
            ),
          ),
          GoRoute(
            path: '/platform/support-sessions/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey('plat_ss_det_${state.pathParameters['id']}'),
              child: PlatformSupportSessionsScreen(detailSessionId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(path: '/platform/audit-logs', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_audit'), child: AuditLogScreen())),
          GoRoute(path: '/platform/config', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_config'), child: PlatformConfigScreen())),
          GoRoute(path: '/platform/data-management', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_data_0'), child: PlatformDataBackupsScreen(initialTab: 0))),
          GoRoute(path: '/platform/backups', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_data_1'), child: PlatformDataBackupsScreen(initialTab: 1))),
          GoRoute(path: '/platform/data-management/deletions', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_data_2'), child: PlatformDataBackupsScreen(initialTab: 2))),
          GoRoute(path: '/platform/data-management/integrity', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_data_3'), child: PlatformDataBackupsScreen(initialTab: 3))),
          GoRoute(path: '/platform/tickets', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_tickets'), child: PlatformTicketsScreen())),
          GoRoute(path: '/platform/support', redirect: (_, __) => '/platform/tickets'),
          GoRoute(
            path: '/platform/modules',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_modules_$tab'),
                child: ModuleToggleScreen(initialTab: tab),
              );
            },
          ),
          GoRoute(path: '/platform/compliance', redirect: (_, __) => '/platform/compliance/documents'),
          GoRoute(path: '/platform/compliance/documents', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_comp_0'), child: PlatformComplianceScreen(initialTab: 0))),
          GoRoute(path: '/platform/compliance/agreements', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_comp_1'), child: PlatformComplianceScreen(initialTab: 1))),
          GoRoute(path: '/platform/compliance/data-requests', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_comp_2'), child: PlatformComplianceScreen(initialTab: 2))),
          GoRoute(path: '/platform/compliance/retention', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_comp_3'), child: PlatformComplianceScreen(initialTab: 3))),
          GoRoute(path: '/platform/compliance/governance', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_comp_4'), child: PlatformComplianceScreen(initialTab: 4))),
          GoRoute(path: '/platform/notifications', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_notif'), child: AlertsNotificationsScreen())),
          GoRoute(path: '/platform/infra', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_infra'), child: AdminInfraMonitorScreen())),
          GoRoute(path: '/platform/apis', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_apis'), child: ApisScreen())),
          GoRoute(path: '/platform/lookups', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_lookups'), child: LookupManagementScreen())),
          GoRoute(
            path: '/platform/work',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(key: ValueKey('plat_work_$tab'), child: WorkManagementScreen(initialTabIndex: tab));
            },
          ),
          GoRoute(path: '/platform/work/board', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_work_0'), child: WorkManagementScreen(initialTabIndex: 0))),
          GoRoute(path: '/platform/work/list', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_work_1'), child: WorkManagementScreen(initialTabIndex: 1))),
          GoRoute(path: '/platform/work/backlog', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_work_2'), child: WorkManagementScreen(initialTabIndex: 2))),
          GoRoute(path: '/platform/work/sprints', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_work_3'), child: WorkManagementScreen(initialTabIndex: 3))),
          GoRoute(path: '/platform/work/team', pageBuilder: (_, __) => const NoTransitionPage(key: ValueKey('plat_work_4'), child: WorkManagementScreen(initialTabIndex: 4))),
          GoRoute(path: '/platform/vault', pageBuilder: (_, __) => const NoTransitionPage(child: VaultSecretsScreen())),
          GoRoute(path: '/platform/calendar', pageBuilder: (_, __) => const NoTransitionPage(child: UniversalCalendarScreen())),
          GoRoute(path: '/platform/announcements', pageBuilder: (_, __) => const NoTransitionPage(child: AnnouncementsScreen())),
          GoRoute(path: '/platform/messages', pageBuilder: (_, state) => NoTransitionPage(child: MessagingScreen(initialChatId: state.uri.queryParameters['chat_id'], role: 'platform_owner'))),
          GoRoute(path: '/platform/ai-chat', pageBuilder: (_, __) => const NoTransitionPage(child: AiChatScreen(launchedFrom: 'platform'))),
          GoRoute(path: '/platform/security', redirect: (_, __) => '/platform/profile'),
          GoRoute(
            path: '/platform/profile',
            pageBuilder: (_, __) => NoTransitionPage(
              key: const ValueKey('plat_profile'),
              child: Consumer(
                builder: (context, ref, _) => MyProfileScreen(
                  onSignOut: () async {
                    await ref.read(platformAuthProvider.notifier).logout();
                    if (context.mounted) context.go('/platform/login');
                  },
                ),
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/meet/:meetingRef',
        builder: (context, state) {
          final meetingRef = state.pathParameters['meetingRef'] ?? '';
          final token = state.uri.queryParameters['token'];
          final start = state.uri.queryParameters['start'] == '1';
          return MeetingRoomScreen(
            meetingRef: meetingRef,
            launchToken: token,
            startIfHost: start,
          );
        },
      ),
      GoRoute(
        path: '/forgot-password',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) {
            final config = ref.watch(systemConfigProvider);
            return SharedForgotPasswordScreen(
              isAdmin: true,
              systemName: config?.systemName,
              systemLogo: config?.systemLogo,
              illustrationUrl: config?.forgotPasswordIllustration,
            );
          },
        ),
      ),
      GoRoute(
        path: '/otp-verification',
        builder: (context, state) {
          final args = state.extra as Map<String, dynamic>?;
          final email = args?['email'] as String? ?? '';
          final isLogin = args?['isLogin'] as bool? ?? false;
          final role = args?['role'] as UserRole?;
          return Consumer(
            builder: (context, ref, _) {
              final config = ref.watch(systemConfigProvider);
              return SharedOtpVerificationScreen(
                email: email,
                isLogin: isLogin,
                role: role,
                isAdmin: true,
                systemName: config?.systemName,
                systemLogo: config?.systemLogo,
                illustrationUrl: config?.otpVerificationIllustration,
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/reset-password',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) {
            final config = ref.watch(systemConfigProvider);
            final args = state.extra as Map<String, dynamic>?;
            final email = args?['email'] as String? ?? '';
            final otp = args?['otp'] as String? ?? '';
            return SharedResetPasswordScreen(
              email: email,
              otp: otp,
              isAdmin: true,
              systemName: config?.systemName,
              systemLogo: config?.systemLogo,
              illustrationUrl: config?.resetPasswordIllustration,
            );
          },
        ),
      ),
      GoRoute(
        path: '/password-reset-success',
        builder: (context, state) => const SharedPasswordResetSuccessScreen(isAdmin: true),
      ),
      GoRoute(
        path: '/dashboard',
        redirect: (context, state) {
          final perm = ref.read(permissionProvider);
          if (perm.isLoaded &&
              !perm.isSystemRoot &&
              perm.canAccessRoute('/driver/dashboard') &&
              !perm.canAccessRoute('/admin/dashboard')) {
            return '/driver/dashboard';
          }
          final authState = ref.read(authProvider);
          final role = authState.userData?['role']?.toString().toLowerCase();
          if (role == 'driver') {
            return '/driver/dashboard';
          }
          return '/admin/dashboard';
        },
      ),
      ShellRoute(
        navigatorKey: adminShellKey,
        builder: (context, state, child) => AdminDashboardScreen(child: child),
        routes: [
          GoRoute(
            path: '/driver/dashboard',
            pageBuilder: (_, __) => const NoTransitionPage(child: DriverDashboardScreen()),
          ),
          GoRoute(
            path: '/driver/timetable',
            pageBuilder: (_, __) => const NoTransitionPage(child: DriverTimetableScreen()),
          ),
          GoRoute(
            path: '/admin/calendar',
            pageBuilder: (_, __) => const NoTransitionPage(child: UniversalCalendarScreen()),
          ),
          GoRoute(
            path: '/calendar',
            pageBuilder: (_, __) => const NoTransitionPage(child: UniversalCalendarScreen()),
          ),
          GoRoute(
            path: '/admin/messaging',
            pageBuilder: (context, state) {
              final chatId = state.uri.queryParameters['chat_id'];
              return NoTransitionPage(
                child: MessagingScreen(
                  initialChatId: chatId,
                  role: 'admin',
                  primaryColor: const Color(0xFF4F46E5),
                ),
              );
            },
          ),
          GoRoute(
            path: '/admin/messages',
            redirect: (_, state) {
              final chatId = state.uri.queryParameters['chat_id'];
              return chatId != null ? '/admin/messaging?chat_id=$chatId' : '/admin/messaging';
            },
          ),
          GoRoute(
            path: '/admin/ai-chat',
            pageBuilder: (context, state) {
              final from = state.uri.queryParameters['from'];
              return NoTransitionPage(child: AiChatScreen(launchedFrom: from));
            },
          ),
          GoRoute(
            path: '/admin/documents',
            pageBuilder: (_, __) => const NoTransitionPage(child: DocumentsScreen()),
          ),
          GoRoute(
            path: '/admin/dashboard',
            pageBuilder: (context, state) {
              final authState = ref.read(authProvider);
              final role = authState.userData?['role']?.toString().toLowerCase();
              if (role == 'driver') {
                return const NoTransitionPage(child: DriverDashboardScreen());
              }
              return const NoTransitionPage(child: SuperAdminDashboardScreen());
            },
          ),
          GoRoute(
            path: '/admin/schools',
            redirect: (_, __) => '/admin/dashboard',
          ),
          GoRoute(
            path: '/admin/users',
            pageBuilder: (_, state) {
              final role = state.uri.queryParameters['role'];
              return NoTransitionPage(child: AdminUsersScreen(initialRole: role));
            },
          ),
          GoRoute(
            path: '/admin/infra',
            redirect: (_, __) => '/admin/dashboard',
          ),
          GoRoute(
            path: '/admin/config',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: AdminSystemConfigScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/roles',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: AdminRolesScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/lookups',
            pageBuilder: (_, __) => const NoTransitionPage(child: LookupManagementScreen()),
          ),
          GoRoute(
            path: '/lookups',
            pageBuilder: (_, __) => const NoTransitionPage(child: LookupManagementScreen()),
          ),
          GoRoute(
            path: '/admin/classes',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: ClassManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/classes',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: ClassManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/timetable',
            pageBuilder: (_, state) => const NoTransitionPage(child: ClassManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/admin/timetables',
            pageBuilder: (_, state) => const NoTransitionPage(child: ClassManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/timetable',
            pageBuilder: (_, state) => const NoTransitionPage(child: ClassManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/timetables',
            pageBuilder: (_, state) => const NoTransitionPage(child: ClassManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/admin/library',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: LibraryManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: LibraryManagementScreen(initialTab: tab));
            },
          ),
          // Exams & Question Bank
          GoRoute(
            path: '/admin/lms',
            pageBuilder: (_, state) {
              final mode = state.uri.queryParameters['mode'] ?? 'general';
              return NoTransitionPage(
                child: LmsHomeScreen(
                  initialMode: mode,
                  courseRoutePrefix: '/admin/lms/courses',
                  studioRoute: '/admin/lms/studio',
                  xpRoute: '/admin/leaderboard-xp',
                  isStaffOverride: true,
                ),
              );
            },
          ),
          GoRoute(
            path: '/admin/lms/studio',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(
                courseRoutePrefix: '/admin/lms/courses',
                discoverRoute: '/admin/lms',
              ),
            ),
          ),
          GoRoute(
            path: '/admin/lms/content-health',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 0, initialContentSubView: 1),
            ),
          ),
          GoRoute(
            path: '/admin/lms/content-library',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 0, initialContentSubView: 2, initialHubMode: 0),
            ),
          ),
          GoRoute(
            path: '/admin/lms/question-bank',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 0, initialContentSubView: 2, initialHubMode: 1),
            ),
          ),
          GoRoute(
            path: '/admin/lms/paper-builder',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 0, initialContentSubView: 2, initialHubMode: 2),
            ),
          ),
          GoRoute(
            path: '/admin/lms/assignments',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 1),
            ),
          ),
          GoRoute(
            path: '/admin/lms/enrolments',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 2),
            ),
          ),
          GoRoute(
            path: '/admin/lms/discussions',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsTeacherStudioScreen(courseRoutePrefix: '/admin/lms/courses', discoverRoute: '/admin/lms', initialMainTab: 4),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'course_progress', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports/students',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'student_progress', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports/modules',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'lesson_module_progress', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports/assignments',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'assignment_reports', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports/quizzes',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'quiz_reports', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports/engagement',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'engagement_activity', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/reports/certificates',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: LmsProgressReportsHubView(initialReportKind: 'completion_certificates', isStandaloneRoute: true, courseRoutePrefix: '/admin/lms/courses', studioRoutePrefix: '/admin/lms'),
            ),
          ),
          GoRoute(
            path: '/admin/lms/courses/:id',
            pageBuilder: (context, state) {
              final cid = state.pathParameters['id']!;
              final tid = state.uri.queryParameters['topicId'];
              return NoTransitionPage(
                child: LmsCourseDetailScreen(courseId: cid, initialTopicId: tid),
              );
            },
          ),
          GoRoute(
            path: '/admin/exams',
            pageBuilder: (_, __) => const NoTransitionPage(child: ExamsManagementScreen()),
          ),
          GoRoute(
            path: '/exams',
            pageBuilder: (_, __) => const NoTransitionPage(child: ExamsManagementScreen()),
          ),
          GoRoute(
            path: '/admin/exams/create',
            pageBuilder: (_, __) => const NoTransitionPage(child: CreateExamScreen()),
          ),
          GoRoute(
            path: '/exams/create',
            pageBuilder: (_, __) => const NoTransitionPage(child: CreateExamScreen()),
          ),
          GoRoute(
            path: '/admin/exams/edit/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: CreateExamScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/exams/edit/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: CreateExamScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/admin/exams/question-bank',
            pageBuilder: (_, __) => const NoTransitionPage(child: QuestionBankScreen()),
          ),
          GoRoute(
            path: '/exams/question-bank',
            pageBuilder: (_, __) => const NoTransitionPage(child: QuestionBankScreen()),
          ),
          GoRoute(
            path: '/admin/exams/paper-builder',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: ExamPaperBuilderScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/exams/paper-builder',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: ExamPaperBuilderScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/admin/exams/instructions',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: ExamPrestartScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/exams/instructions',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: ExamPrestartScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/admin/exams/take',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: TakeExamScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/exams/take',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: TakeExamScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/admin/exams/assign/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: AssignExamScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/exams/assign/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: AssignExamScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/admin/exams/monitor/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: LiveMonitoringScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/exams/monitor/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: LiveMonitoringScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/admin/exams/evaluate/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: ManualEvaluationScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/exams/evaluate/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: ManualEvaluationScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/admin/exams/publish/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: PublishResultScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/exams/publish/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: PublishResultScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/admin/exams/analytics/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: ExamAnalyticsScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/exams/analytics/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: ExamAnalyticsScreen(examId: id));
            },
          ),
          GoRoute(
            path: '/admin/exams/review/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: ExamReviewEcosystemScreen(examId: id, initialTab: tab));
            },
          ),
          GoRoute(
            path: '/exams/review/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: ExamReviewEcosystemScreen(examId: id, initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/hostel',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: HostelManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/hostel',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: HostelManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/hostel/rooms',
            pageBuilder: (_, __) => const NoTransitionPage(child: HostelManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/hostel/rooms',
            pageBuilder: (_, __) => const NoTransitionPage(child: HostelManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/admin/visitors',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: VisitorsManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/visitors',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: VisitorsManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/inventory',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: InventoryManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/inventory',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: InventoryManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/campus',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: CampusManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/work',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: WorkManagementScreen(initialTabIndex: tab));
            },
          ),
          GoRoute(
            path: '/work',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: WorkManagementScreen(initialTabIndex: tab));
            },
          ),
          GoRoute(
            path: '/admin/work/board',
            pageBuilder: (_, __) => const NoTransitionPage(child: WorkManagementScreen(initialTabIndex: 0)),
          ),
          GoRoute(
            path: '/admin/work/list',
            pageBuilder: (_, __) => const NoTransitionPage(child: WorkManagementScreen(initialTabIndex: 1)),
          ),
          GoRoute(
            path: '/admin/work/backlog',
            pageBuilder: (_, __) => const NoTransitionPage(child: WorkManagementScreen(initialTabIndex: 2)),
          ),
          GoRoute(
            path: '/admin/work/sprints',
            pageBuilder: (_, __) => const NoTransitionPage(child: WorkManagementScreen(initialTabIndex: 3)),
          ),
          GoRoute(
            path: '/admin/work/team',
            pageBuilder: (_, __) => const NoTransitionPage(child: WorkManagementScreen(initialTabIndex: 4)),
          ),
          GoRoute(
            path: '/campus',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: CampusManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/campus/buildings-rooms',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 0)),
          ),
          GoRoute(
            path: '/admin/campus/facilities',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 1)),
          ),
          GoRoute(
            path: '/admin/campus/space-booking',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 2)),
          ),
          GoRoute(
            path: '/admin/campus/maintenance',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 3)),
          ),
          GoRoute(
            path: '/admin/campus/safety-compliance',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 4)),
          ),
          GoRoute(
            path: '/admin/campus/device-management',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 5)),
          ),
          GoRoute(
            path: '/admin/campus/utilities-services',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 6)),
          ),
          GoRoute(
            path: '/admin/campus/reports',
            pageBuilder: (_, __) => const NoTransitionPage(child: CampusManagementScreen(initialTab: 7)),
          ),
          GoRoute(
            path: '/admin/student-fees',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/student-fees',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/admin/fee-management',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/admin/fees',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/admin/fee',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/fee-management',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/fees',
            pageBuilder: (_, __) => const NoTransitionPage(child: StudentFeeManagementScreen()),
          ),
          GoRoute(
            path: '/admin/staff-salary',
            pageBuilder: (_, __) => const NoTransitionPage(child: StaffSalaryManagementScreen()),
          ),
          GoRoute(
            path: '/staff-salary',
            pageBuilder: (_, __) => const NoTransitionPage(child: StaffSalaryManagementScreen()),
          ),
          // Sub-routes for the operational tabs
          GoRoute(
            path: '/admin/finance',
            pageBuilder: (_, state) {
              final tabIdx = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: FinanceTab(initialTab: tabIdx));
            },
          ),
          GoRoute(
            path: '/admin/support',
            redirect: (_, __) => ref.read(platformAuthProvider).isAuthenticated ? '/platform/tickets' : '/admin/dashboard',
          ),
          GoRoute(
            path: '/admin/live-chat',
            pageBuilder: (_, state) {
              final tabIdx = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final convId = state.uri.queryParameters['conv'];
              return NoTransitionPage(
                child: LiveChatSupportScreen(initialTab: tabIdx, initialConversationId: convId),
              );
            },
          ),
          GoRoute(
            path: '/admin/contact-queries',
            pageBuilder: (_, state) {
              final tabIdx = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: ContactQueriesScreen(initialTab: tabIdx));
            },
          ),

          // HR Management Suite
          GoRoute(
            path: '/admin/hr',
            redirect: (_, __) => '/admin/hr/overview',
          ),
          GoRoute(
            path: '/hr',
            redirect: (_, __) => '/admin/hr/overview',
          ),
          GoRoute(
            path: '/admin/hr/overview',
            pageBuilder: (_, __) => const NoTransitionPage(child: HROverviewScreen()),
          ),
          GoRoute(
            path: '/hr/overview',
            pageBuilder: (_, __) => const NoTransitionPage(child: HROverviewScreen()),
          ),
          GoRoute(
            path: '/admin/hr/recruitment',
            pageBuilder: (_, __) => const NoTransitionPage(child: RecruitmentScreen()),
          ),
          GoRoute(
            path: '/hr/recruitment',
            pageBuilder: (_, __) => const NoTransitionPage(child: RecruitmentScreen()),
          ),
          GoRoute(
            path: '/admin/hr/onboarding',
            pageBuilder: (_, __) => const NoTransitionPage(child: HROnboardingScreen()),
          ),
          GoRoute(
            path: '/hr/onboarding',
            pageBuilder: (_, __) => const NoTransitionPage(child: HROnboardingScreen()),
          ),
          GoRoute(
            path: '/admin/hr/training',
            pageBuilder: (_, __) => const NoTransitionPage(child: HRTrainingScreen()),
          ),
          GoRoute(
            path: '/hr/training',
            pageBuilder: (_, __) => const NoTransitionPage(child: HRTrainingScreen()),
          ),
          GoRoute(
            path: '/admin/hr/policies',
            pageBuilder: (_, __) => const NoTransitionPage(child: HRPoliciesScreen()),
          ),
          GoRoute(
            path: '/hr/policies',
            pageBuilder: (_, __) => const NoTransitionPage(child: HRPoliciesScreen()),
          ),

          GoRoute(
            path: '/admin/modules',
            redirect: (_, state) {
              if (ref.read(platformAuthProvider).isAuthenticated) {
                return state.uri.hasQuery ? '/platform/modules?${state.uri.query}' : '/platform/modules';
              }
              return '/admin/dashboard';
            },
          ),

          GoRoute(
            path: '/admin/insights',
            pageBuilder: (_, __) => const NoTransitionPage(child: SmartInsightsScreen()),
          ),

          GoRoute(
            path: '/admin/apis',
            redirect: (_, __) => '/admin/dashboard',
          ),
          GoRoute(
            path: '/admin/vault',
            pageBuilder: (_, __) => const NoTransitionPage(child: VaultSecretsScreen()),
          ),
          GoRoute(
            path: '/admin/audit-log',
            pageBuilder: (context, state) {
              final search = state.uri.queryParameters['search'];
              return NoTransitionPage(child: AuditLogScreen(initialSearch: search));
            },
          ),
          GoRoute(
            path: '/admin/my-profile',
            pageBuilder: (_, __) => const NoTransitionPage(child: MyProfileScreen()),
          ),
          GoRoute(
            path: '/admin/alerts-notifications',
            pageBuilder: (_, __) => const NoTransitionPage(child: AlertsNotificationsScreen()),
          ),
          GoRoute(
            path: '/admin/emergency',
            pageBuilder: (_, __) => const NoTransitionPage(child: EmergencyScreen()),
          ),


          GoRoute(
            path: '/admin/announcements',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: UniversalNoticesScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/notices',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: UniversalNoticesScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/notices',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: UniversalNoticesScreen(initialTab: tab));
            },
          ),

          GoRoute(
            path: '/admin/vehicle-dashboard',
            pageBuilder: (_, __) => const NoTransitionPage(child: VehicleLiveDashboardScreen()),
          ),

          GoRoute(
            path: '/admin/fleet',
            pageBuilder: (context, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: FleetManagementScreen(key: const ValueKey('admin_fleet_screen'), initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/driver-management',
            pageBuilder: (context, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: DriverManagementScreen(key: const ValueKey('admin_driver_screen'), initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/route-management',
            pageBuilder: (context, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: RouteManagementScreen(key: const ValueKey('admin_route_screen'), initialIndex: tab));
            },
          ),
          GoRoute(
            path: '/admin/trips-schedule',
            redirect: (_, __) => '/admin/route-management?tab=2',
          ),
          GoRoute(
            path: '/admin/stops',
            redirect: (_, __) => '/admin/route-management?tab=4',
          ),
          GoRoute(
            path: '/admin/students',
            redirect: (_, __) => '/admin/route-management?tab=5',
          ),
          GoRoute(
            path: '/admin/attendance',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: AttendanceManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/attendance',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: AttendanceManagementScreen(initialTab: tab));
            },
          ),
          GoRoute(
            path: '/admin/live-classes',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('live_classes_$tab'),
                child: LiveClassManagementScreen(initialTabIndex: tab),
              );
            },
          ),
          GoRoute(
            path: '/live-classes',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('live_classes_alias_$tab'),
                child: LiveClassManagementScreen(initialTabIndex: tab),
              );
            },
          ),
          GoRoute(
            path: '/admin/live-classes/join',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('live_classes_join'),
              child: LiveClassManagementScreen(initialTabIndex: 0),
            ),
          ),
          GoRoute(
            path: '/admin/live-classes/recordings',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('live_classes_recordings'),
              child: LiveClassManagementScreen(initialTabIndex: 1),
            ),
          ),
          GoRoute(
            path: '/admin/live-classes/white-board',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('live_classes_whiteboard'),
              child: LiveClassManagementScreen(initialTabIndex: 2),
            ),
          ),
          GoRoute(
            path: '/admin/live-classes/whiteboard',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('live_classes_whiteboard_alias'),
              child: LiveClassManagementScreen(initialTabIndex: 2),
            ),
          ),
          GoRoute(
            path: '/admin/live-classes/attendance',
            redirect: (_, __) => '/admin/attendance',
          ),
          GoRoute(
            path: '/admin/leaderboard-xp',
            pageBuilder: (_, state) {
              final tabIdx = parseXpTabIndex(state.uri.queryParameters['tab']);
              return NoTransitionPage(
                child: Consumer(
                  builder: (_, ref, __) {
                    final user = ref.watch(authProvider).userData;
                    return LeaderboardXpScreen(
                      initialTabIndex: tabIdx,
                      currentUserId: user?['id']?.toString(),
                      currentUserRole: user?['role']?.toString(),
                      routeBasePath: '/admin/leaderboard-xp',
                    );
                  },
                ),
              );
            },
          ),
          GoRoute(
            path: '/leaderboard-xp',
            pageBuilder: (_, state) {
              final tabIdx = parseXpTabIndex(state.uri.queryParameters['tab']);
              return NoTransitionPage(
                child: Consumer(
                  builder: (_, ref, __) {
                    final user = ref.watch(authProvider).userData;
                    return LeaderboardXpScreen(
                      initialTabIndex: tabIdx,
                      currentUserId: user?['id']?.toString(),
                      currentUserRole: user?['role']?.toString(),
                      routeBasePath: '/leaderboard-xp',
                    );
                  },
                ),
              );
            },
          ),
          GoRoute(
            path: '/admin/results-assessment',
            pageBuilder: (_, state) {
              final q = state.uri.queryParameters;
              final tabIdx = int.tryParse(q['tab'] ?? '0') ?? 0;
              final subIdx = int.tryParse(q['sub'] ?? '0') ?? 0;
              return NoTransitionPage(
                child: ResultsAssessmentScreen(
                  initialTabIndex: tabIdx,
                  initialSettingsSubTab: subIdx,
                  initialExamId: q['examId'],
                  initialAcademicYear: q['ay'],
                  initialTermCode: q['term'],
                  initialClassName: q['cls'],
                  initialSectionName: q['sec'],
                  initialSubjectName: q['subj'],
                  initialAssessmentTypeCode: q['type'],
                  initialSearchQuery: q['q'],
                ),
              );
            },
          ),
          GoRoute(
            path: '/results-assessment',
            pageBuilder: (_, state) {
              final q = state.uri.queryParameters;
              final tabIdx = int.tryParse(q['tab'] ?? '0') ?? 0;
              final subIdx = int.tryParse(q['sub'] ?? '0') ?? 0;
              return NoTransitionPage(
                child: ResultsAssessmentScreen(
                  initialTabIndex: tabIdx,
                  initialSettingsSubTab: subIdx,
                  initialExamId: q['examId'],
                  initialAcademicYear: q['ay'],
                  initialTermCode: q['term'],
                  initialClassName: q['cls'],
                  initialSectionName: q['sec'],
                  initialSubjectName: q['subj'],
                  initialAssessmentTypeCode: q['type'],
                  initialSearchQuery: q['q'],
                ),
              );
            },
          ),

          GoRoute(
            path: '/admin/parent-requests',
            pageBuilder: (_, __) => const NoTransitionPage(child: ContactQueriesScreen()),
          ),
          GoRoute(
            path: '/admin/incidents',
            redirect: (_, __) => '/admin/driver-management?tab=4',
          ),
          GoRoute(
            path: '/admin/maintenance',
            redirect: (_, __) => '/admin/fleet?tab=1',
          ),
          GoRoute(
            path: '/admin/fuel-management',
            redirect: (_, __) => '/admin/fleet?tab=0',
          ),
          GoRoute(
            path: '/admin/reports',
            redirect: (_, __) => '/admin/route-management?tab=3',
          ),
          GoRoute(
            path: '/admin/notifications',
            pageBuilder: (_, __) => const NoTransitionPage(child: AlertsNotificationsScreen()),
          ),
          GoRoute(
            path: '/admin/geofencing',
            pageBuilder: (_, __) => const NoTransitionPage(child: RouteManagementScreen(key: ValueKey('geofencing'), initialIndex: 4)),
          ),
          GoRoute(
            path: '/admin/settings',
            pageBuilder: (_, __) => const NoTransitionPage(child: AdminSystemConfigScreen()),
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => SharedNotFoundScreen(
      path: state.uri.path,
      appName: 'Admin Portal',
      isAcademicApp: false,
    ),
  );
});

class PlaceholderScreen extends StatelessWidget {
  final String title;
  const PlaceholderScreen({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? Colors.white10 : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: bg,
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.2 : 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.construction_rounded,
                  color: Color(0xFF4F46E5),
                  size: 40,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: textPrimary,
                  fontFamily: 'Inter',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                'This sub-module is fully integrated into the administrative console.',
                style: TextStyle(
                  fontSize: 14,
                  color: textSecondary,
                  fontFamily: 'Inter',
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
