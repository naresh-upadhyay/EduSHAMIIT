import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_analytics_screen.dart' deferred as d_platform_analytics_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_approvals_screen.dart' deferred as d_platform_approvals_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_compliance_screen.dart' deferred as d_platform_compliance_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_config_screen.dart' deferred as d_platform_config_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_dashboard_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_data_backups_screen.dart' deferred as d_platform_data_backups_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_domains_screen.dart' deferred as d_platform_domains_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_login_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_public_website_screen.dart' deferred as d_platform_public_website_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_institute_detail_screen.dart' deferred as d_platform_institute_detail_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_institute_register_screen.dart' deferred as d_platform_institute_register_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_subscriptions_screen.dart' deferred as d_platform_subscriptions_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_support_sessions_screen.dart' deferred as d_platform_support_sessions_screen;
import 'package:edu_shamiit_partners/platform/screens/platform_tickets_screen.dart' deferred as d_platform_tickets_screen;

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
    initialLocation: '/',
    refreshListenable: notifier,
    redirect: (context, state) {
      if (state.uri.path == '/' &&
          Uri.base.hasFragment &&
          Uri.base.fragment.startsWith('/careers')) {
        return Uri.base.fragment;
      }
      final platformAuth = ref.read(platformAuthProvider);
      final path = state.uri.path;

      ApiService.isPlatformMode = true;
      ApiService.platformUser = platformAuth.user;

      if (TenantDomainService.instance.isBlockedPortal) {
        return path == '/portal-unavailable' ? null : '/portal-unavailable';
      }
      if (path == '/portal-unavailable') {
        return '/login';
      }

      const authOnlyPaths = {
        '/login',
        '/platform/login',
        '/forgot-password',
        '/otp-verification',
        '/reset-password',
        '/password-reset-success',
      };
      final isPublicPortalPath = path == '/' ||
          path == '/modules' ||
          path == '/pricing' ||
          path == '/contact' ||
          path == '/privacy-policy' ||
          path == '/terms-conditions' ||
          path == '/get-started' ||
          path == '/faq' ||
          path == '/user-guides' ||
          path == '/help-center' ||
          path.startsWith('/careers');

      if (authOnlyPaths.contains(path)) {
        if ((path == '/login' || path == '/platform/login') &&
            platformAuth.isAuthenticated) {
          return platformAuth.firstPermittedRoute();
        }
        return null;
      }

      if (isPublicPortalPath) {
        if (platformAuth.isAuthenticated &&
            (path == '/' || path.isEmpty || path == '/get-started')) {
          return platformAuth.firstPermittedRoute();
        }
        // Authenticated users can preview /contact, /faq, /help-center, /user-guides, /privacy-policy, /terms-conditions, /careers
        return null;
      }

      if (!platformAuth.isAuthenticated) {
        return '/login';
      }

      // Normalize clean top-level aliases onto /platform/* shell routes
      if (!path.startsWith('/platform')) {
        if (path == '/dashboard') {
          return platformAuth.canAccessRoute('/platform/dashboard')
              ? '/platform/dashboard'
              : platformAuth.firstPermittedRoute();
        }
        if (path == '/domains') {
          return platformAuth.canAccessRoute('/platform/domains')
              ? '/platform/domains'
              : platformAuth.firstPermittedRoute();
        }
        if (path == '/institutes') {
          return platformAuth.canAccessRoute('/platform/institutes')
              ? '/platform/institutes'
              : platformAuth.firstPermittedRoute();
        }
        return platformAuth.firstPermittedRoute();
      }

      final fullTarget = state.uri.toString();
      if (!platformAuth.canAccessRoute(fullTarget)) {
        final fallback = platformAuth.firstPermittedRoute();
        if (fallback != path && fallback != fullTarget) {
          return fallback;
        }
        if (path != '/platform/profile') {
          return '/platform/profile';
        }
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/portal-unavailable',
        pageBuilder: (_, state) => NoTransitionPage(
          key: state.pageKey,
          child: const _PortalUnavailableScreen(),
        ),
      ),
      GoRoute(
        path: '/login',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const PlatformLoginScreen()),
      ),
      GoRoute(
        path: '/platform/login',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const PlatformLoginScreen()),
      ),
      GoRoute(
        path: '/forgot-password',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: (() {
          final td = TenantDomainService.instance;
          final brandName = (td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
              ? td.companyName!
              : 'EduSHAMIIT Partners';
          return SharedForgotPasswordScreen(
            isAdmin: true,
            systemName: brandName,
            systemTagline: 'SaaS Partner Operations Control Plane',
            authApiPrefix: '/platform/auth',
            loginRoute: '/login',
            resetPasswordRoute: '/reset-password',
          );
        })()),
      ),
      GoRoute(
        path: '/otp-verification',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: (() {
          final args = state.extra as Map<String, dynamic>?;
          final email = args?['email'] as String? ?? '';
          final isLogin = args?['isLogin'] as bool? ?? false;
          final td = TenantDomainService.instance;
          final brandName = (td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
              ? td.companyName!
              : 'EduSHAMIIT Partners';
          return Consumer(
            builder: (context, ref, _) => SharedOtpVerificationScreen(
              email: email,
              isLogin: isLogin,
              isAdmin: true,
              systemName: brandName,
              systemTagline: 'SaaS Partner Operations Control Plane',
              authApiPrefix: '/platform/auth',
              loginRoute: '/login',
              resetPasswordRoute: '/reset-password',
              onVerifyLoginOtp: (mail, otp) async {
                final ok = await ref
                    .read(platformAuthProvider.notifier)
                    .loginWithOtp(mail, otp);
                final pState = ref.read(platformAuthProvider);
                if (ok) {
                  return const OtpLoginResult(
                    success: true,
                    redirectRoute: '/platform/dashboard',
                  );
                }
                return OtpLoginResult(
                  success: false,
                  mfaRequired: pState.mfaRequired,
                  error: pState.error,
                );
              },
            ),
          );
        })()),
      ),
      GoRoute(
        path: '/reset-password',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: (() {
          final args = state.extra as Map<String, dynamic>?;
          final email = (args?['email'] as String?) ?? state.uri.queryParameters['email'] ?? '';
          final otp = (args?['otp'] as String?) ?? state.uri.queryParameters['otp'];
          final td = TenantDomainService.instance;
          final brandName = (td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
              ? td.companyName!
              : 'EduSHAMIIT Partners';
          return SharedResetPasswordScreen(
            email: email,
            otp: otp,
            isAdmin: true,
            systemName: brandName,
            systemTagline: 'SaaS Partner Operations Control Plane',
            authApiPrefix: '/platform/auth',
            loginRoute: '/login',
            resetSuccessRoute: '/password-reset-success',
            enforceStrongPassword: true,
          );
        })()),
      ),
      GoRoute(
        path: '/password-reset-success',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const SharedPasswordResetSuccessScreen(
          isAdmin: true,
          loginRoute: '/login',
        )),
      ),
      ShellRoute(
        builder: (context, state, child) => PublicSupportShell(
          currentPath: state.uri.path,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final partnerName = (td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                      ? td.companyName!
                      : null;
                  final cfgBrand = config?.publicWebsite.brandName.trim() ?? '';
                  final brandName = (cfgBrand.isNotEmpty && cfgBrand != 'EduSHAMIIT')
                      ? cfgBrand
                      : (partnerName ??
                          config?.systemTitle ??
                          config?.systemName ??
                          'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedHomeScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    initialSection: state.uri.queryParameters['section'],
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/modules',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final partnerName = (td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                      ? td.companyName!
                      : null;
                  final cfgBrand = config?.publicWebsite.brandName.trim() ?? '';
                  final brandName = (cfgBrand.isNotEmpty && cfgBrand != 'EduSHAMIIT')
                      ? cfgBrand
                      : (partnerName ??
                          config?.systemTitle ??
                          config?.systemName ??
                          'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedModulesScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    initialCategory: state.uri.queryParameters['category'],
                    initialModuleSlug: state.uri.queryParameters['module'],
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/contact',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      config?.systemName ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedContactUsScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    illustrationUrl: 'assets/images/contact_illustration.png',
                    initialTrackRef: state.uri.queryParameters['ref'],
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/privacy-policy',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedPrivacyPolicyScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/terms-conditions',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedTermsConditionsScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/pricing',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final partnerName = (td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                      ? td.companyName!
                      : null;
                  final cfgBrand = config?.publicWebsite.brandName.trim() ?? '';
                  final brandName = (cfgBrand.isNotEmpty && cfgBrand != 'EduSHAMIIT')
                      ? cfgBrand
                      : (partnerName ??
                          config?.systemTitle ??
                          config?.systemName ??
                          'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedHomeScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    initialSection: 'Pricing',
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/get-started',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedGetStartedScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    initialPlanCode: state.uri.queryParameters['plan'],
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/faq',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedFaqScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/user-guides',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedUserGuidesScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    initialCategory: state.uri.queryParameters['category'],
                    initialArticleId: state.uri.queryParameters['article'],
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/help-center',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedHelpCenterScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/careers',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedCareersScreen(
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    initialJobSlug: state.uri.queryParameters['job'],
                    instituteId: td.instituteId,
                  );
                },
              ),
            ),
          ),
          GoRoute(
            path: '/careers/jobs/:slug',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  final td = TenantDomainService.instance;
                  final brandName = config?.publicWebsite.brandName ??
                      config?.systemTitle ??
                      ((td.isPartnerDomain && (td.companyName ?? '').isNotEmpty)
                          ? td.companyName!
                          : 'EduSHAMIIT Partners');
                  final brandLogo = config?.publicWebsite.logoUrl ??
                      config?.systemLogo ??
                      td.logoUrl ??
                      td.branding['logo_url']?.toString();
                  return SharedJobDetailsScreen(
                    slug: state.pathParameters['slug'] ?? '',
                    systemName: brandName,
                    systemLogo: brandLogo,
                    websiteConfig: config?.publicWebsite,
                    instituteId: td.instituteId,
                  );
                },
              ),
            ),
          ),
        ],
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
            path: '/platform/institutes',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: AdminInstitutesScreen(),
            ),
          ),
          GoRoute(
            path: '/platform/institutes/register',
            pageBuilder: (_, __) => NoTransitionPage(
              child: DeferredScreen(chunkId: 'd_platform_institute_register_screen', loader: d_platform_institute_register_screen.loadLibrary, builder: (_) => d_platform_institute_register_screen.PlatformInstituteRegisterScreen()),
            ),
          ),
          GoRoute(
            path: '/platform/institutes/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              child: DeferredScreen(chunkId: 'd_platform_institute_detail_screen', loader: d_platform_institute_detail_screen.loadLibrary, builder: (_) => d_platform_institute_detail_screen.PlatformInstituteDetailScreen(
                instituteId: state.pathParameters['id']!,
              )),
            ),
          ),
          GoRoute(
            path: '/platform/institute-users',
            redirect: (_, __) => '/platform/institutes',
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
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  getLastSyncedTab('/platform/roles') ??
                  0;
              return NoTransitionPage(
                key: const ValueKey('plat_roles'),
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
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_sub_plans'),
              child: DeferredScreen(chunkId: 'd_platform_subscriptions_screen', loader: d_platform_subscriptions_screen.loadLibrary, builder: (_) => d_platform_subscriptions_screen.PlatformSubscriptionsScreen(initialTab: 0)),
            ),
          ),
          GoRoute(
            path: '/platform/subscriptions',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey(
                'plat_sub_list_${state.uri.queryParameters['institute_id'] ?? ''}_${state.uri.queryParameters['plan'] ?? ''}',
              ),
              child: DeferredScreen(chunkId: 'd_platform_subscriptions_screen', loader: d_platform_subscriptions_screen.loadLibrary, builder: (_) => d_platform_subscriptions_screen.PlatformSubscriptionsScreen(
                initialTab: 1,
                initialInstituteId: state.uri.queryParameters['institute_id'],
                initialPlanCode: state.uri.queryParameters['plan'],
              )),
            ),
          ),
          GoRoute(
            path: '/platform/billing',
            pageBuilder: (_, state) {
              final invId = state.uri.queryParameters['invoice_id'] ?? state.uri.queryParameters['id'];
              return NoTransitionPage(
                key: ValueKey(
                  'plat_sub_billing_${state.uri.queryParameters['institute_id'] ?? ''}_${invId ?? ''}',
                ),
                child: DeferredScreen(chunkId: 'd_platform_subscriptions_screen', loader: d_platform_subscriptions_screen.loadLibrary, builder: (_) => d_platform_subscriptions_screen.PlatformSubscriptionsScreen(
                  initialTab: 2,
                  initialInstituteId: state.uri.queryParameters['institute_id'],
                  initialInvoiceId: invId,
                )),
              );
            },
          ),
          GoRoute(
            path: '/platform/analytics',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('plat_analytics_$tab'),
                child: DeferredScreen(chunkId: 'd_platform_analytics_screen', loader: d_platform_analytics_screen.loadLibrary, builder: (_) => d_platform_analytics_screen.PlatformAnalyticsScreen(initialTab: tab)),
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
                'plat_ss_${state.uri.queryParameters['institute_id'] ?? ''}',
              ),
              child: DeferredScreen(chunkId: 'd_platform_support_sessions_screen', loader: d_platform_support_sessions_screen.loadLibrary, builder: (_) => d_platform_support_sessions_screen.PlatformSupportSessionsScreen(
                preselectedInstituteId: state.uri.queryParameters['institute_id'],
              )),
            ),
          ),
          GoRoute(
            path: '/platform/support-sessions/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey('plat_ss_det_${state.pathParameters['id']}'),
              child: DeferredScreen(chunkId: 'd_platform_support_sessions_screen', loader: d_platform_support_sessions_screen.loadLibrary, builder: (_) => d_platform_support_sessions_screen.PlatformSupportSessionsScreen(
                detailSessionId: state.pathParameters['id']!,
              )),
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
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_config'),
              child: DeferredScreen(chunkId: 'd_platform_config_screen', loader: d_platform_config_screen.loadLibrary, builder: (_) => d_platform_config_screen.PlatformConfigScreen()),
            ),
          ),
          GoRoute(
            path: '/platform/domains',
            pageBuilder: (_, state) => NoTransitionPage(
              key: ValueKey(
                'plat_domains_${state.uri.queryParameters['institute_id'] ?? 'all'}',
              ),
              child: DeferredScreen(chunkId: 'd_platform_domains_screen', loader: d_platform_domains_screen.loadLibrary, builder: (_) => d_platform_domains_screen.PlatformDomainsScreen(
                preselectedInstituteId: state.uri.queryParameters['institute_id'],
              )),
            ),
          ),
          GoRoute(
            path: '/platform/data-management',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_data_0'),
              child: DeferredScreen(chunkId: 'd_platform_data_backups_screen', loader: d_platform_data_backups_screen.loadLibrary, builder: (_) => d_platform_data_backups_screen.PlatformDataBackupsScreen(initialTab: 0)),
            ),
          ),
          GoRoute(
            path: '/platform/backups',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_data_1'),
              child: DeferredScreen(chunkId: 'd_platform_data_backups_screen', loader: d_platform_data_backups_screen.loadLibrary, builder: (_) => d_platform_data_backups_screen.PlatformDataBackupsScreen(initialTab: 1)),
            ),
          ),
          GoRoute(
            path: '/platform/data-management/deletions',
            pageBuilder: (_, state) {
              final reqId = state.uri.queryParameters['request_id'];
              return NoTransitionPage(
                key: ValueKey('plat_data_2_${reqId ?? 'all'}'),
                child: DeferredScreen(
                  chunkId: 'd_platform_data_backups_screen',
                  loader: d_platform_data_backups_screen.loadLibrary,
                  builder: (_) => d_platform_data_backups_screen.PlatformDataBackupsScreen(
                    initialTab: 2,
                    initialRequestId: reqId,
                  ),
                ),
              );
            },
          ),
          GoRoute(
            path: '/platform/data-management/integrity',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_data_3'),
              child: DeferredScreen(chunkId: 'd_platform_data_backups_screen', loader: d_platform_data_backups_screen.loadLibrary, builder: (_) => d_platform_data_backups_screen.PlatformDataBackupsScreen(initialTab: 3)),
            ),
          ),
          GoRoute(
            path: '/platform/tickets',
            pageBuilder: (_, state) {
              final ticketId = state.uri.queryParameters['ticket_id'];
              return NoTransitionPage(
                key: ValueKey('plat_tickets_${ticketId ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_platform_tickets_screen', loader: d_platform_tickets_screen.loadLibrary, builder: (_) => d_platform_tickets_screen.PlatformTicketsScreen(initialTicketId: ticketId)),
              );
            },
          ),
          GoRoute(
            path: '/platform/support',
            redirect: (_, __) => '/platform/tickets',
          ),
          GoRoute(
            path: '/platform/modules',
            pageBuilder: (_, state) {
              final reqId = state.uri.queryParameters['request_id'];
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (reqId != null ? 3 : 0);
              return NoTransitionPage(
                key: ValueKey('plat_modules_${tab}_${reqId ?? 'all'}'),
                child: ModuleToggleScreen(
                  initialTab: tab,
                  initialRequestId: reqId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/platform/compliance',
            redirect: (_, __) => '/platform/compliance/documents',
          ),
          GoRoute(
            path: '/platform/compliance/documents',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_comp_0'),
              child: DeferredScreen(chunkId: 'd_platform_compliance_screen', loader: d_platform_compliance_screen.loadLibrary, builder: (_) => d_platform_compliance_screen.PlatformComplianceScreen(initialTab: 0)),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/agreements',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_comp_1'),
              child: DeferredScreen(chunkId: 'd_platform_compliance_screen', loader: d_platform_compliance_screen.loadLibrary, builder: (_) => d_platform_compliance_screen.PlatformComplianceScreen(initialTab: 1)),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/data-requests',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_comp_2'),
              child: DeferredScreen(chunkId: 'd_platform_compliance_screen', loader: d_platform_compliance_screen.loadLibrary, builder: (_) => d_platform_compliance_screen.PlatformComplianceScreen(initialTab: 2)),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/retention',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_comp_3'),
              child: DeferredScreen(chunkId: 'd_platform_compliance_screen', loader: d_platform_compliance_screen.loadLibrary, builder: (_) => d_platform_compliance_screen.PlatformComplianceScreen(initialTab: 3)),
            ),
          ),
          GoRoute(
            path: '/platform/compliance/governance',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_comp_4'),
              child: DeferredScreen(chunkId: 'd_platform_compliance_screen', loader: d_platform_compliance_screen.loadLibrary, builder: (_) => d_platform_compliance_screen.PlatformComplianceScreen(initialTab: 4)),
            ),
          ),
          GoRoute(
            path: '/platform/approvals',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_approvals'),
              child: DeferredScreen(chunkId: 'd_platform_approvals_screen', loader: d_platform_approvals_screen.loadLibrary, builder: (_) => d_platform_approvals_screen.PlatformApprovalsScreen()),
            ),
          ),
          GoRoute(
            path: '/platform/notifications',
            pageBuilder: (_, __) => const NoTransitionPage(
              key: ValueKey('plat_notif'),
              child: AlertsNotificationsScreen(isPlatformPortal: true),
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
            path: '/platform/website',
            pageBuilder: (_, __) => NoTransitionPage(
              key: ValueKey('plat_website'),
              child: DeferredScreen(chunkId: 'd_platform_public_website_screen', loader: d_platform_public_website_screen.loadLibrary, builder: (_) => d_platform_public_website_screen.PlatformPublicWebsiteScreen()),
            ),
          ),
          GoRoute(
            path: '/platform/work',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('plat_work_${tab}_${itemId ?? 'all'}'),
                child: WorkManagementScreen(
                  initialTabIndex: tab,
                  initialItemId: itemId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/platform/work/board',
            pageBuilder: (_, state) {
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('plat_work_0_${itemId ?? 'all'}'),
                child: WorkManagementScreen(
                  initialTabIndex: 0,
                  initialItemId: itemId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/platform/work/list',
            pageBuilder: (_, state) {
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('plat_work_1_${itemId ?? 'all'}'),
                child: WorkManagementScreen(
                  initialTabIndex: 1,
                  initialItemId: itemId,
                ),
              );
            },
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
            pageBuilder: (_, state) {
              final eventId = state.uri.queryParameters['event_id'] ??
                  state.uri.queryParameters['schedule_id'];
              return NoTransitionPage(
                key: ValueKey('plat_cal_${eventId ?? 'all'}'),
                child: const UniversalCalendarScreen(),
              );
            },
          ),
          GoRoute(
            path: '/platform/announcements',
            pageBuilder: (_, state) {
              final noticeId = state.uri.queryParameters['notice_id'];
              return NoTransitionPage(
                key: ValueKey('plat_ann_${noticeId ?? 'all'}'),
                child: AnnouncementsScreen(initialNoticeId: noticeId),
              );
            },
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
            path: '/platform/live-chat',
            pageBuilder: (_, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0;
              final convId = state.uri.queryParameters['conv'] ??
                  state.uri.queryParameters['conv_id'];
              return NoTransitionPage(
                key: const ValueKey('plat_live_chat'),
                child: LiveChatSupportScreen(
                  initialTab: tab,
                  initialConversationId: convId,
                  basePath: '/platform/live-chat',
                  contactQueriesRoute: null,
                ),
              );
            },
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

class _PortalUnavailableScreen extends StatelessWidget {
  const _PortalUnavailableScreen();

  @override
  Widget build(BuildContext context) {
    final host = TenantDomainService.instance.activeHost;
    return Scaffold(
      backgroundColor: const Color(0xFF080D22),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 480),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: const Color(0xFF101735),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.domain_disabled_rounded, size: 52, color: Color(0xFFF59E0B)),
              const SizedBox(height: 16),
              const Text(
                'Portal Domain Not Active',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Text(
                'The domain "${host.isEmpty ? 'this host' : host}" is not currently linked to an active SHAMIIT Partner or Organization.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
