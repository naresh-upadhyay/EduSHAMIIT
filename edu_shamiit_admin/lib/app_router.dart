import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/super_admin_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_timetable_screen.dart' deferred as d_driver_timetable_screen;
// MyProfileScreen, AdminUsersScreen, AdminRolesScreen & InstituteActivationScreen are imported from edu_shamiit_core
import 'package:edu_shamiit_admin/screens/modules/config/system_config_screen.dart' deferred as d_system_config_screen;
import 'package:edu_shamiit_admin/screens/tabs/finance_tab.dart' deferred as d_finance_tab;
import 'package:edu_shamiit_admin/screens/modules/tickets/contact_queries_screen.dart' deferred as d_contact_queries_screen;
import 'package:edu_shamiit_admin/screens/modules/tickets/live_chat_screen.dart' deferred as d_live_chat_screen;
import 'package:edu_shamiit_admin/screens/modules/quick_access/quick_access_screens.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/approvals_inbox_screen.dart' deferred as d_approvals_inbox_screen;
import 'package:edu_shamiit_admin/screens/modules/quick_access/emergency_screen.dart' deferred as d_emergency_screen;
import 'package:edu_shamiit_admin/screens/modules/fleet/driver_management_screen.dart' deferred as d_driver_management_screen;
import 'package:edu_shamiit_admin/screens/modules/fleet/route_management_screen.dart' deferred as d_route_management_screen;
import 'package:edu_shamiit_admin/screens/modules/recruit/recruitment_screen.dart' deferred as d_recruitment_screen;
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_overview_screen.dart' deferred as d_hr_overview_screen show HROverviewScreen;
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_onboarding_screen.dart' deferred as d_hr_onboarding_screen;
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_training_screen.dart' deferred as d_hr_training_screen;
import 'package:edu_shamiit_admin/screens/modules/recruit/hr_policies_screen.dart' deferred as d_hr_policies_screen;
import 'package:edu_shamiit_admin/student/shared/screens/in_app_live_room_screen.dart' deferred as d_in_app_live_room_screen;
import 'package:edu_shamiit_admin/student/shared/widgets/student_shell_scaffold.dart';
import 'package:edu_shamiit_admin/student/features/shared/leave/screens/leave_screen.dart' deferred as d_leave_screen;
import 'package:edu_shamiit_admin/student/features/student/achievements/screens/student_achievements_screen.dart' deferred as d_student_achievements_screen;
import 'package:edu_shamiit_admin/student/features/student/attendance/screens/student_attendance.dart' deferred as d_student_attendance;
import 'package:edu_shamiit_admin/student/features/student/dashboard/screens/student_dashboard.dart' deferred as d_student_dashboard;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_details_screen.dart' deferred as d_exam_details_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_instructions_screen.dart' deferred as d_exam_instructions_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_result_screen.dart' deferred as d_exam_result_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_submission_screen.dart' deferred as d_exam_submission_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/identity_verification_screen.dart' deferred as d_identity_verification_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/live_exam_taking_screen.dart' deferred as d_live_exam_taking_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/online_exam_screen.dart' deferred as d_online_exam_screen;
import 'package:edu_shamiit_admin/student/features/student/exams/screens/student_exams.dart' deferred as d_student_exams;
import 'package:edu_shamiit_admin/student/features/student/fees/screens/student_fees.dart' deferred as d_student_fees;
import 'package:edu_shamiit_admin/student/features/student/hostel/screens/student_hostel_outing_screen.dart' deferred as d_student_hostel_outing_screen;
import 'package:edu_shamiit_admin/student/features/student/requests/screens/student_my_requests_screen.dart' deferred as d_student_my_requests_screen;
import 'package:edu_shamiit_admin/student/features/student/results/screens/student_results.dart' deferred as d_student_results;
import 'package:edu_shamiit_admin/student/features/student/transport/screens/student_transport_screen.dart' deferred as d_student_transport_screen;

final adminShellKey = GlobalKey<NavigatorState>(debugLabel: 'adminShell');
final studentShellKey = GlobalKey<NavigatorState>(debugLabel: 'studentShell');
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'adminRoot');

bool _isStudentPortalUser(Ref ref) {
  final authState = ref.read(authProvider);
  final role = (authState.userData?['role']?.toString() ?? authState.role.value)
      .trim()
      .toLowerCase();
  if (role == 'student' || role == 'parent') return true;
  final perm = ref.read(permissionProvider);
  if (perm.isLoaded &&
      !perm.isSystemRoot &&
      perm.portalAccess.toUpperCase() == 'ACADEMIC' &&
      role != 'teacher') {
    return true;
  }
  return false;
}

String _resolveHomeRoute(Ref ref) {
  if (_isStudentPortalUser(ref)) return '/student/dashboard';
  final perm = ref.read(permissionProvider);
  if (perm.isLoaded && !perm.isSystemRoot) {
    if (perm.canAccessRoute('/driver/dashboard') &&
        !perm.canAccessRoute('/admin/dashboard')) {
      return '/driver/dashboard';
    }
    final first = perm.firstPermittedRoute(const [
      '/admin/dashboard',
      '/admin/work',
      '/admin/approvals',
      '/admin/calendar',
      '/admin/messaging',
      '/admin/alerts-notifications',
      '/admin/users',
      '/admin/roles',
      '/admin/classes',
      '/admin/attendance',
      '/admin/live-classes',
      '/admin/library',
      '/admin/hostel',
      '/admin/visitors',
      '/admin/inventory',
      '/admin/campus',
      '/admin/lms',
      '/admin/lms/studio',
      '/admin/exams',
      '/admin/results-assessment',
      '/admin/leaderboard-xp',
      '/admin/student-fees',
      '/admin/staff-salary',
      '/admin/finance',
      '/admin/hr/overview',
      '/admin/announcements',
      '/admin/live-chat',
      '/admin/contact-queries',
      '/admin/audit-log',
      '/admin/config',
      '/admin/website',
      '/admin/lookups',
      '/admin/my-profile',
    ]);
    if (first != null && first.isNotEmpty) return first;
  }
  final role = ref.read(authProvider).userData?['role']?.toString().toLowerCase();
  if (role == 'driver') return '/driver/dashboard';
  return '/admin/dashboard';
}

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
      final supportSess = ref.read(supportSessionProvider);
      final loggedIn = authState.isAuthenticated;
      final path = state.uri.path;
      ApiService.isPlatformMode = false;
      ApiService.platformUser = null;

      if (TenantDomainService.instance.isBlockedPortal) {
        return path == '/portal-unavailable' ? null : '/portal-unavailable';
      }
      if (path == '/portal-unavailable') {
        return '/login';
      }

      if (path == '/activate-institute-admin') {
        return null;
      }
      // Platform console now runs as separate app edu_shamiit_partners; block /platform* routes on institute portals
      if (path.startsWith('/platform')) {
        return loggedIn ? _resolveHomeRoute(ref) : '/login';
      }
      if (path == '/admin/institutes' ||
          path == '/admin/infra' ||
          path == '/admin/apis' ||
          path == '/admin/modules' ||
          path == '/admin/support') {
        return loggedIn ? '/admin/dashboard' : '/login';
      }

      // Allow active audited support session into Institute ERP routes
      if (supportSess.isActive && path.startsWith('/admin')) {
        return null;
      }

      final isPublic = path == '/' ||
          path == '/home' ||
          path == '/login' ||
          path == '/forgot-password' ||
          path == '/otp-verification' ||
          path == '/reset-password' ||
          path == '/password-reset-success' ||
          path == '/contact' ||
          path == '/privacy-policy' ||
          path == '/terms-conditions' ||
          path.startsWith('/news-events') ||
          path == '/get-started' ||
          path == '/faq' ||
          path == '/user-guides' ||
          path == '/help-center' ||
          path.startsWith('/about') ||
          path.startsWith('/academics') ||
          path.startsWith('/admissions') ||
          path.startsWith('/campus-life') ||
          path.startsWith('/facilities') ||
          path.startsWith('/page/') ||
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
        final previewRequested = state.uri.queryParameters['preview'] == '1';
        if (path == '/home' ||
            (path == '/' && previewRequested) ||
            path.startsWith('/careers') ||
            path == '/contact' ||
            path.startsWith('/news-events') ||
            path == '/privacy-policy' ||
            path == '/terms-conditions' ||
            path.startsWith('/about') ||
            path.startsWith('/academics') ||
            path.startsWith('/admissions') ||
            path.startsWith('/campus-life') ||
            path.startsWith('/facilities') ||
            path.startsWith('/page/')) {
          return null; // Allow authenticated users to preview / view public institutional website
        }
        return _resolveHomeRoute(ref);
      }
      if (loggedIn && !isPublic) {
        final isStudentUser = _isStudentPortalUser(ref);
        final preferredHome = _resolveHomeRoute(ref);
        final perm = ref.read(permissionProvider);
        if (perm.isLoaded) {
          if (!perm.isSystemRoot) {
            if ((path.startsWith('/admin') || path == '/dashboard') &&
                (perm.portalAccess.toUpperCase() == 'ACADEMIC' || isStudentUser)) {
              return path == '/dashboard' ? '/student/dashboard' : '/unauthorized';
            }
            if (isStudentUser &&
                (path.startsWith('/student') ||
                    path == '/live-room' ||
                    path.startsWith('/meet/') ||
                    path.startsWith('/careers') ||
                    path == '/calendar' ||
                    path == '/unauthorized')) {
              return null;
            }
            if (path == '/dashboard') {
              return preferredHome;
            }
            if (path != '/unauthorized' &&
                !path.startsWith('/meet/') &&
                path != '/live-room' &&
                !path.startsWith('/careers') &&
                !perm.canAccessRoute(path)) {
              if (path != preferredHome && perm.canAccessRoute(preferredHome)) {
                return preferredHome;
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
        if ((role == 'student' || role == 'parent') &&
            !path.startsWith('/student') &&
            path != '/live-room' &&
            !path.startsWith('/meet/') &&
            !path.startsWith('/careers') &&
            path != '/calendar' &&
            path != '/unauthorized') {
          if (path == '/dashboard') return '/student/dashboard';
          if (path.startsWith('/admin')) return '/unauthorized';
          return '/student/dashboard';
        }
        if (role == 'teacher' &&
            (path.startsWith('/admin') || path == '/dashboard')) {
          return '/unauthorized';
        }
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/portal-unavailable',
        pageBuilder: (_, state) => NoTransitionPage(
          key: state.pageKey,
          child: const _AdminPortalUnavailableScreen(),
        ),
      ),
      ShellRoute(
        builder: (context, state, child) => PublicSupportShell(
          currentPath: state.uri.path,
          child: InstituteWebsiteShell(
            currentPath: state.uri.path,
            child: child,
          ),
        ),
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteHomeScreen()),
          ),
          GoRoute(
            path: '/home',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteHomeScreen()),
          ),
          // About Us module
          GoRoute(path: '/about', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAboutScreen(subPage: 'overview'))),
          GoRoute(path: '/about/principal-message', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAboutScreen(subPage: 'principal-message'))),
          GoRoute(path: '/about/leadership', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAboutScreen(subPage: 'leadership'))),
          GoRoute(path: '/about/journey', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAboutScreen(subPage: 'journey'))),
          GoRoute(path: '/about/accreditations', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAboutScreen(subPage: 'accreditations'))),
          GoRoute(path: '/about/policies', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAboutScreen(subPage: 'policies'))),
          // Academics module
          GoRoute(path: '/academics', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'overview'))),
          GoRoute(path: '/academics/programmes', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'programmes'))),
          GoRoute(path: '/academics/grades', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'grades'))),
          GoRoute(path: '/academics/assessment', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'assessment'))),
          GoRoute(path: '/academics/calendar', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'calendar'))),
          GoRoute(path: '/academics/teaching-learning', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'teaching-learning'))),
          GoRoute(path: '/academics/student-support', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAcademicsScreen(subPage: 'student-support'))),
          // Admissions module + complete 7-step journey
          GoRoute(path: '/admissions', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'overview'))),
          GoRoute(path: '/admissions/process', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'process'))),
          GoRoute(path: '/admissions/eligibility', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'eligibility'))),
          GoRoute(path: '/admissions/fees', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'fees'))),
          GoRoute(path: '/admissions/important-dates', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'important-dates'))),
          GoRoute(path: '/admissions/downloads', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'downloads'))),
          GoRoute(path: '/admissions/faqs', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'faqs'))),
          GoRoute(path: '/admissions/contact', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionsScreen(subPage: 'contact'))),
          GoRoute(path: '/admissions/apply', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionWizardScreen())),
          GoRoute(
            path: '/admissions/apply/success',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAdmissionSuccessScreen(
                appNumber: state.uri.queryParameters['app'] ?? '',
                trackingToken: state.uri.queryParameters['token'] ?? '',
              ),
            ),
          ),
          GoRoute(path: '/admissions/track', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteAdmissionTrackScreen())),
          GoRoute(path: '/admissions/assessment', redirect: (_, __) => '/admissions/track'),
          GoRoute(path: '/admissions/offer', redirect: (_, __) => '/admissions/track'),
          GoRoute(
            path: '/admissions/pay',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAdmissionPayScreen(
                appNumber: state.uri.queryParameters['app'] ?? '',
                trackingToken: state.uri.queryParameters['token'] ?? '',
                amount: state.uri.queryParameters['amount'] ?? '75000',
              ),
            ),
          ),
          GoRoute(
            path: '/admissions/payment-success',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAdmissionPaymentSuccessScreen(
                appNumber: state.uri.queryParameters['app'] ?? '',
                orderId: state.uri.queryParameters['order'] ?? '',
                amount: state.uri.queryParameters['amount'] ?? '75000',
                method: state.uri.queryParameters['method'] ?? 'Online',
              ),
            ),
          ),
          GoRoute(path: '/admissions/enrollment', redirect: (_, __) => '/admissions/track'),
          // Campus Life module
          GoRoute(path: '/campus-life', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'overview'))),
          GoRoute(path: '/campus-life/co-curricular', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'co_curricular'))),
          GoRoute(path: '/campus-life/sports', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'sports'))),
          GoRoute(path: '/campus-life/clubs', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'club'))),
          GoRoute(path: '/campus-life/arts-culture', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'arts_culture'))),
          GoRoute(path: '/campus-life/community-service', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'community_service'))),
          GoRoute(path: '/campus-life/trips', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'trip'))),
          GoRoute(path: '/campus-life/events', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'events'))),
          GoRoute(path: '/campus-life/gallery', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'gallery'))),
          GoRoute(path: '/campus-life/student-life', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCampusLifeScreen(sectionType: 'student_life'))),
          GoRoute(path: '/campus-life/birthday', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteBirthdayScreen())),
          // Facilities module
          GoRoute(path: '/facilities', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'overview'))),
          GoRoute(path: '/facilities/classrooms', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'classrooms'))),
          GoRoute(path: '/facilities/laboratories', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'laboratories'))),
          GoRoute(path: '/facilities/library', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'library'))),
          GoRoute(path: '/facilities/sports', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'sports'))),
          GoRoute(path: '/facilities/arts-spaces', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'arts_spaces'))),
          GoRoute(path: '/facilities/technology', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'technology'))),
          GoRoute(path: '/facilities/health-safety', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'health_safety'))),
          GoRoute(path: '/facilities/transport', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'transport'))),
          GoRoute(path: '/facilities/cafeteria', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'cafeteria'))),
          GoRoute(path: '/facilities/campus-security', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteFacilitiesScreen(category: 'campus_security'))),
          // News & Events, Announcements, Achievements, Careers, Contact, Custom CMS pages
          GoRoute(path: '/news-events', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteNewsEventsScreen())),
          GoRoute(
            path: '/news-events/announcements',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAnnouncementsPublicScreen(initialCategory: state.uri.queryParameters['category']),
            ),
          ),
          GoRoute(
            path: '/news-events/announcements/:slug',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAnnouncementDetailScreen(slug: state.pathParameters['slug'] ?? ''),
            ),
          ),
          GoRoute(
            path: '/news-events/achievements',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAchievementsPublicScreen(
                academicMode: false,
                initialCategory: state.uri.queryParameters['category'],
              ),
            ),
          ),
          GoRoute(
            path: '/news-events/achievements/academic',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const InstituteAchievementsPublicScreen(academicMode: true),
            ),
          ),
          GoRoute(
            path: '/news-events/achievements/:slug',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteAchievementDetailScreen(slug: state.pathParameters['slug'] ?? ''),
            ),
          ),
          GoRoute(path: '/careers', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteCustomCmsPageScreen(slug: 'careers'))),
          GoRoute(path: '/contact', pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const InstituteContactScreen())),
          GoRoute(
            path: '/page/:slug',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: InstituteCustomCmsPageScreen(slug: state.pathParameters['slug'] ?? ''),
            ),
          ),
          // Redirect obsolete legacy marketing pages cleanly
          GoRoute(path: '/get-started', redirect: (_, __) => '/admissions/apply'),
          GoRoute(path: '/faq', redirect: (_, __) => '/admissions/faqs'),
          GoRoute(path: '/user-guides', redirect: (_, __) => '/academics/student-support'),
          GoRoute(path: '/help-center', redirect: (_, __) => '/contact'),
        ],
      ),
      // Retained standalone public pages (with their own header/footer + floating AI Chatbot)
      ShellRoute(
        builder: (context, state, child) => PublicSupportShell(
          currentPath: state.uri.path,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/privacy-policy',
            pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedPrivacyPolicyScreen(
                  systemName: config?.publicWebsite.brandName ?? config?.systemName,
                  systemLogo: config?.publicWebsite.logoUrl ?? config?.systemLogo,
                  websiteConfig: config?.publicWebsite,
                  illustrationUrl: 'assets/images/privacy_illustration.png',
                );
              },
            )),
          ),
          GoRoute(
            path: '/terms-conditions',
            pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedTermsConditionsScreen(
                  systemName: config?.publicWebsite.brandName ?? config?.systemName,
                  systemLogo: config?.publicWebsite.logoUrl ?? config?.systemLogo,
                  websiteConfig: config?.publicWebsite,
                  illustrationUrl: 'assets/images/terms_illustration.png',
                );
              },
            )),
          ),
          GoRoute(
            path: '/careers',
            pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: Consumer(
              builder: (context, ref, _) {
                final config = ref.watch(systemConfigProvider);
                return SharedCareersScreen(
                  systemName: config?.publicWebsite.brandName ?? config?.systemName,
                  systemLogo: config?.publicWebsite.logoUrl ?? config?.systemLogo,
                  websiteConfig: config?.publicWebsite,
                );
              },
            )),
          ),
          GoRoute(
            path: '/careers/jobs/:slug',
            pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: (() {
              final slug = state.pathParameters['slug'] ?? '';
              return Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(systemConfigProvider);
                  return SharedJobDetailsScreen(
                    slug: slug,
                    systemName: config?.publicWebsite.brandName ?? config?.systemName,
                    systemLogo: config?.publicWebsite.logoUrl ?? config?.systemLogo,
                    websiteConfig: config?.publicWebsite,
                  );
                },
              );
            })()),
          ),
        ],
      ),
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: const AdminLoginScreen()),
      ),
      GoRoute(
        path: '/activate-institute-admin',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: InstituteActivationScreen(
          initialToken: state.uri.queryParameters['token'],
        )),
      ),
      GoRoute(
        path: '/meet/:meetingRef',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: (() {
          final meetingRef = state.pathParameters['meetingRef'] ?? '';
          final token = state.uri.queryParameters['token'];
          final start = state.uri.queryParameters['start'] == '1';
          return MeetingRoomScreen(
            meetingRef: meetingRef,
            launchToken: token,
            startIfHost: start,
          );
        })()),
      ),
      GoRoute(
        path: '/forgot-password',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: Consumer(
          builder: (context, ref, _) {
            final config = ref.watch(systemConfigProvider);
            return SharedForgotPasswordScreen(
              isAdmin: true,
              systemName: config?.systemName,
              systemLogo: config?.systemLogo,
              illustrationUrl: config?.forgotPasswordIllustration,
            );
          },
        )),
      ),
      GoRoute(
        path: '/otp-verification',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: (() {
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
        })()),
      ),
      GoRoute(
        path: '/reset-password',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: Consumer(
          builder: (context, ref, _) {
            final config = ref.watch(systemConfigProvider);
            final args = state.extra as Map<String, dynamic>?;
            final email = (args?['email'] as String?) ?? state.uri.queryParameters['email'] ?? '';
            final otp = (args?['otp'] as String?) ?? state.uri.queryParameters['otp'] ?? '';
            return SharedResetPasswordScreen(
              email: email,
              otp: otp,
              isAdmin: true,
              systemName: config?.systemName,
              systemLogo: config?.systemLogo,
              illustrationUrl: config?.resetPasswordIllustration,
            );
          },
        )),
      ),
      GoRoute(
        path: '/password-reset-success',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: const SharedPasswordResetSuccessScreen(isAdmin: true)),
      ),
      GoRoute(
        path: '/unauthorized',
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const SharedUnauthorizedRoleScreen(
          appName: 'EduSHAMIIT Portal',
          allowedRolesDescription: 'Authorized Roles',
        )),
      ),
      GoRoute(
        path: '/dashboard',
        redirect: (context, state) => _resolveHomeRoute(ref),
      ),
      GoRoute(
        path: '/live-room',
        pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: (() {
          final extra = state.extra is Map<String, dynamic>
              ? state.extra as Map<String, dynamic>
              : null;
          if (extra == null) {
            return SharedNotFoundScreen(
              path: state.uri.path,
              appName: 'EduSHAMIIT Portal',
              isAcademicApp: false,
            );
          }
          return DeferredScreen(chunkId: 'd_in_app_live_room_screen', loader: d_in_app_live_room_screen.loadLibrary, builder: (_) => d_in_app_live_room_screen.InAppLiveRoomScreen(
            liveClassId: (extra['liveClassId'] ?? '').toString(),
            currentUserId: (extra['currentUserId'] ?? '').toString(),
            currentUserName: (extra['currentUserName'] ?? '').toString(),
            currentUserRole: (extra['currentUserRole'] ?? '').toString(),
            title: (extra['title'] ?? 'Live Class').toString(),
          ));
        })()),
      ),
      // ─────────────── STUDENT / PARENT PORTAL SHELL ───────────────
      ShellRoute(
        navigatorKey: studentShellKey,
        builder: (context, state, child) => StudentShellScaffold(
          location: state.uri.toString(),
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/student/dashboard',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_student_dashboard', loader: d_student_dashboard.loadLibrary, builder: (_) => d_student_dashboard.StudentDashboard())),
          ),
          GoRoute(
            path: '/student/lms',
            pageBuilder: (_, state) {
              final mode = state.uri.queryParameters['mode'] ?? 'general';
              return NoTransitionPage(
                child: LmsHomeScreen(
                  initialMode: mode,
                  courseRoutePrefix: '/student/lms/courses',
                  xpRoute: '/student/achievements',
                ),
              );
            },
          ),
          GoRoute(
            path: '/student/lms/courses/:id',
            pageBuilder: (context, state) {
              final cid = state.pathParameters['id']!;
              final tid = state.uri.queryParameters['topicId'];
              return NoTransitionPage(
                child: LmsCourseDetailScreen(courseId: cid, initialTopicId: tid),
              );
            },
          ),
          GoRoute(
            path: '/student/calendar',
            pageBuilder: (_, __) => const NoTransitionPage(child: UniversalCalendarScreen()),
          ),
          GoRoute(
            path: '/student/timetable',
            redirect: (_, __) => '/student/calendar',
          ),
          GoRoute(
            path: '/student/results',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_student_results', loader: d_student_results.loadLibrary, builder: (_) => d_student_results.StudentResults())),
          ),
          GoRoute(
            path: '/student/fees',
            pageBuilder: (_, state) {
              final invId = state.uri.queryParameters['invoice_id'] ?? state.uri.queryParameters['id'];
              return NoTransitionPage(
                key: ValueKey('stu_fees_${invId ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_student_fees', loader: d_student_fees.loadLibrary, builder: (_) => d_student_fees.StudentFees(initialInvoiceId: invId)),
              );
            },
          ),
          GoRoute(
            path: '/student/notices',
            pageBuilder: (_, state) {
              final noticeId = state.uri.queryParameters['notice_id'];
              return NoTransitionPage(
                key: ValueKey('stu_notices_${noticeId ?? 'all'}'),
                child: UniversalNoticesScreen(initialNoticeId: noticeId),
              );
            },
          ),
          GoRoute(
            path: '/student/homework',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: WorkManagementScreen(initialTabIndex: tab));
            },
          ),
          GoRoute(
            path: '/student/work',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: WorkManagementScreen(initialTabIndex: tab));
            },
          ),
          GoRoute(
            path: '/student/transport',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final tripId = state.uri.queryParameters['trip_id'];
              return NoTransitionPage(
                key: ValueKey('stu_tr_${tab}_${tripId ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_student_transport_screen', loader: d_student_transport_screen.loadLibrary, builder: (_) => d_student_transport_screen.StudentTransport(initialTab: tab, initialTripId: tripId)),
              );
            },
          ),
          GoRoute(
            path: '/student/attendance',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_student_attendance', loader: d_student_attendance.loadLibrary, builder: (_) => d_student_attendance.StudentAttendance())),
          ),
          GoRoute(
            path: '/student/achievements',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_student_achievements_screen', loader: d_student_achievements_screen.loadLibrary, builder: (_) => d_student_achievements_screen.StudentAchievements())),
          ),
          GoRoute(
            path: '/student/profile',
            pageBuilder: (_, __) => const NoTransitionPage(child: MyProfileScreen()),
          ),
          GoRoute(
            path: '/student/leave-application',
            pageBuilder: (_, state) {
              final leaveId = state.uri.queryParameters['leave_id'] ?? state.uri.queryParameters['id'];
              return NoTransitionPage(
                key: ValueKey('stu_leave_${leaveId ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_leave_screen', loader: d_leave_screen.loadLibrary, builder: (_) => d_leave_screen.LeaveScreen(initialLeaveId: leaveId)),
              );
            },
          ),
          GoRoute(
            path: '/student/hostel',
            pageBuilder: (_, state) {
              final reqId = state.uri.queryParameters['request_id'] ?? state.uri.queryParameters['id'];
              return NoTransitionPage(
                key: ValueKey('stu_hostel_${reqId ?? 'all'}'),
                child: DeferredScreen(
                  chunkId: 'd_student_hostel_outing_screen',
                  loader: d_student_hostel_outing_screen.loadLibrary,
                  builder: (_) => d_student_hostel_outing_screen.StudentHostelOutingScreen(initialRequestId: reqId),
                ),
              );
            },
          ),
          GoRoute(
            path: '/student/my-requests',
            pageBuilder: (_, __) => NoTransitionPage(
              key: const ValueKey('stu_my_requests'),
              child: DeferredScreen(
                chunkId: 'd_student_my_requests_screen',
                loader: d_student_my_requests_screen.loadLibrary,
                builder: (_) => d_student_my_requests_screen.StudentMyRequestsScreen(),
              ),
            ),
          ),
          GoRoute(
            path: '/student/library',
            pageBuilder: (_, __) => const NoTransitionPage(child: LibraryManagementScreen()),
          ),
          GoRoute(
            path: '/student/alerts-notifications',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: AlertsNotificationsScreen(
                isAcademicPortal: true,
                supportRoute: '/student/ai-chat',
              ),
            ),
          ),
          GoRoute(
            path: '/student/notifications',
            pageBuilder: (_, __) => const NoTransitionPage(
              child: AlertsNotificationsScreen(
                isAcademicPortal: true,
                supportRoute: '/student/ai-chat',
              ),
            ),
          ),
          GoRoute(
            path: '/student/live-classes',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(
                key: ValueKey('student_live_classes_$tab'),
                child: LiveClassManagementScreen(initialTabIndex: tab),
              );
            },
            routes: [
              GoRoute(
                path: 'recordings',
                pageBuilder: (_, __) => const NoTransitionPage(
                  key: ValueKey('student_live_classes_recordings'),
                  child: LiveClassManagementScreen(initialTabIndex: 1),
                ),
              ),
              GoRoute(
                path: 'whiteboard',
                pageBuilder: (_, __) => const NoTransitionPage(
                  key: ValueKey('student_live_classes_whiteboard'),
                  child: LiveClassManagementScreen(initialTabIndex: 2),
                ),
              ),
              GoRoute(
                path: 'play/:id',
                pageBuilder: (_, __) => const NoTransitionPage(
                  key: ValueKey('student_live_classes_play'),
                  child: LiveClassManagementScreen(initialTabIndex: 1),
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/student/leaderboard',
            pageBuilder: (_, __) => NoTransitionPage(
              child: DeferredScreen(chunkId: 'd_student_achievements_screen', loader: d_student_achievements_screen.loadLibrary, builder: (_) => d_student_achievements_screen.StudentAchievements(initialTabIndex: 1, initialRecipientType: 'STUDENT')),
            ),
          ),
          GoRoute(
            path: '/student/messaging',
            pageBuilder: (context, state) {
              final chatId = state.uri.queryParameters['chat_id'];
              return NoTransitionPage(
                child: MessagingScreen(
                  role: 'student',
                  initialChatId: chatId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/student/exams',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_student_exams', loader: d_student_exams.loadLibrary, builder: (_) => d_student_exams.StudentExamsScreen())),
          ),
          GoRoute(
            path: '/student/exams/details/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_exam_details_screen', loader: d_exam_details_screen.loadLibrary, builder: (_) => d_exam_details_screen.ExamDetailsScreen(examId: id)));
            },
          ),
          GoRoute(
            path: '/student/exams/verify/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final passcode = state.uri.queryParameters['passcode'];
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_identity_verification_screen', loader: d_identity_verification_screen.loadLibrary, builder: (_) => d_identity_verification_screen.IdentityVerificationScreen(examId: id, passcode: passcode)));
            },
          ),
          GoRoute(
            path: '/student/exams/instructions/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final passcode = state.uri.queryParameters['passcode'];
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_exam_instructions_screen', loader: d_exam_instructions_screen.loadLibrary, builder: (_) => d_exam_instructions_screen.ExamInstructionsScreen(examId: id, passcode: passcode)));
            },
          ),
          GoRoute(
            path: '/student/exams/live/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final passcode = state.uri.queryParameters['passcode'];
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_live_exam_taking_screen', loader: d_live_exam_taking_screen.loadLibrary, builder: (_) => d_live_exam_taking_screen.LiveExamTakingScreen(examId: id, passcode: passcode)));
            },
          ),
          GoRoute(
            path: '/student/exams/submit/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final autoStr = state.uri.queryParameters['auto'];
              return NoTransitionPage(
                child: DeferredScreen(chunkId: 'd_exam_submission_screen', loader: d_exam_submission_screen.loadLibrary, builder: (_) => d_exam_submission_screen.ExamSubmissionScreen(examId: id, autoSubmitted: autoStr == 'true')),
              );
            },
          ),
          GoRoute(
            path: '/student/exams/result/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_exam_result_screen', loader: d_exam_result_screen.loadLibrary, builder: (_) => d_exam_result_screen.ExamResultScreen(examId: id)));
            },
          ),
          GoRoute(
            path: '/student/exams/review/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: ExamReviewEcosystemScreen(examId: id, initialTab: tab));
            },
          ),
          GoRoute(
            path: '/student/online-exam',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_online_exam_screen', loader: d_online_exam_screen.loadLibrary, builder: (_) => d_online_exam_screen.OnlineExamScreen())),
          ),
          GoRoute(
            path: '/student/exams/instructions',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: ExamPrestartScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/student/exams/take',
            pageBuilder: (context, state) {
              final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
              return NoTransitionPage(child: TakeExamScreen(examId: examId));
            },
          ),
          GoRoute(
            path: '/student/ai-chat',
            pageBuilder: (context, state) {
              final from = state.uri.queryParameters['from'];
              return NoTransitionPage(child: AiChatScreen(launchedFrom: from));
            },
          ),
          GoRoute(
            path: '/student/documents',
            pageBuilder: (_, state) {
              final docId = state.uri.queryParameters['doc_id'];
              return NoTransitionPage(
                key: ValueKey('stu_docs_${docId ?? 'all'}'),
                child: DocumentsScreen(initialDocId: docId),
              );
            },
          ),
        ],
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
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_driver_timetable_screen', loader: d_driver_timetable_screen.loadLibrary, builder: (_) => d_driver_timetable_screen.DriverTimetableScreen())),
          ),
          GoRoute(
            path: '/admin/calendar',
            pageBuilder: (_, state) {
              final eventId = state.uri.queryParameters['event_id'] ??
                  state.uri.queryParameters['schedule_id'];
              return NoTransitionPage(
                key: ValueKey('adm_cal_${eventId ?? 'all'}'),
                child: const UniversalCalendarScreen(),
              );
            },
          ),
          GoRoute(
            path: '/calendar',
            redirect: (_, __) => _isStudentPortalUser(ref) ? '/student/calendar' : '/admin/calendar',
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
            pageBuilder: (_, state) {
              final docId = state.uri.queryParameters['doc_id'] ?? state.uri.queryParameters['id'];
              return NoTransitionPage(
                key: ValueKey('adm_docs_${docId ?? 'all'}'),
                child: DocumentsScreen(initialDocId: docId),
              );
            },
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
            path: '/admin/institutes',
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
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_system_config_screen', loader: d_system_config_screen.loadLibrary, builder: (_) => d_system_config_screen.AdminSystemConfigScreen(initialTab: tab)));
            },
          ),
          GoRoute(
            path: '/admin/website',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsDashboardScreen()),
          ),
          GoRoute(
            path: '/admin/website/pages',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsPagesScreen(openCreateOnLoad: state.uri.queryParameters['create'] == 'true'),
            ),
          ),
          GoRoute(
            path: '/admin/website/pages/:id/edit',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsPageBuilderScreen(
                pageId: state.pathParameters['id'],
                openSettingsOnLoad: true,
              ),
            ),
          ),
          GoRoute(
            path: '/admin/website/builder',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsPageBuilderScreen()),
          ),
          GoRoute(
            path: '/admin/website/builder/:id',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsPageBuilderScreen(pageId: state.pathParameters['id']),
            ),
          ),
          GoRoute(
            path: '/admin/website/content',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsContentScreen()),
          ),
          GoRoute(
            path: '/admin/website/news-events/announcements',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsNewsEventsAnnouncementsScreen(
                initialTab: 0,
                initialEditId: state.uri.queryParameters['editId'],
              ),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/announcement-categories',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const WebsiteCmsNewsEventsAnnouncementsScreen(initialTab: 1),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/announcement-details',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const WebsiteCmsNewsEventsAnnouncementsScreen(initialTab: 2),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/achievements',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsNewsEventsAchievementsScreen(
                initialTab: 0,
                initialEditId: state.uri.queryParameters['editId'],
              ),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/achievement-categories',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const WebsiteCmsNewsEventsAchievementsScreen(initialTab: 1),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/achievement-levels',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const WebsiteCmsNewsEventsAchievementsScreen(initialTab: 2),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/achievement-gallery',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const WebsiteCmsNewsEventsAchievementsScreen(initialTab: 3),
            ),
          ),
          GoRoute(
            path: '/admin/website/news-events/achievement-settings',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: const WebsiteCmsNewsEventsAchievementsScreen(initialTab: 4),
            ),
          ),
          GoRoute(
            path: '/admin/website/media',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsMediaLibraryScreen()),
          ),
          GoRoute(
            path: '/admin/website/navigation',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsNavigationScreen()),
          ),
          GoRoute(
            path: '/admin/website/theme',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsThemeScreen()),
          ),
          GoRoute(
            path: '/admin/website/forms',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsFormsScreen(initialEnquiryId: state.uri.queryParameters['enquiryId']),
            ),
          ),
          GoRoute(
            path: '/admin/website/forms/:id/builder',
            pageBuilder: (_, state) => NoTransitionPage(
              key: state.pageKey,
              child: WebsiteCmsFormsScreen(initialFormId: state.pathParameters['id']),
            ),
          ),
          GoRoute(
            path: '/admin/website/seo',
            pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const WebsiteCmsSeoAnalyticsScreen()),
          ),
          GoRoute(
            path: '/admin/website/settings',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(key: state.pageKey, child: WebsiteCmsSettingsScreen(initialTab: tab));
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
              final reqId = state.uri.queryParameters['request_id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (reqId != null ? 3 : 0);
              return NoTransitionPage(
                key: ValueKey('adm_lib_${tab}_${reqId ?? 'all'}'),
                child: LibraryManagementScreen(
                  initialTab: tab,
                  initialRequestId: reqId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (_, state) {
              final reqId = state.uri.queryParameters['request_id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (reqId != null ? 3 : 0);
              return NoTransitionPage(
                key: ValueKey('lib_${tab}_${reqId ?? 'all'}'),
                child: LibraryManagementScreen(
                  initialTab: tab,
                  initialRequestId: reqId,
                ),
              );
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
              final rawTab = state.uri.queryParameters['tab']?.toLowerCase().trim();
              final reqId = state.uri.queryParameters['request_id'];
              final refId = state.uri.queryParameters['refund_id'];
              final tab = rawTab == 'outing'
                  ? 5
                  : (rawTab == 'refunds' || rawTab == 'fees'
                      ? 4
                      : (int.tryParse(rawTab ?? '') ?? (reqId != null ? 5 : (refId != null ? 4 : 0))));
              final subTab = (rawTab == 'refunds' || refId != null) ? 7 : null;
              return NoTransitionPage(
                key: ValueKey('adm_hostel_${tab}_${subTab ?? 0}_${reqId ?? ''}_${refId ?? ''}'),
                child: HostelManagementScreen(
                  initialTab: tab,
                  initialSubTab: subTab,
                  initialRequestId: reqId,
                  initialRefundId: refId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/hostel',
            pageBuilder: (_, state) {
              final rawTab = state.uri.queryParameters['tab']?.toLowerCase().trim();
              final reqId = state.uri.queryParameters['request_id'];
              final refId = state.uri.queryParameters['refund_id'];
              final tab = rawTab == 'outing'
                  ? 5
                  : (rawTab == 'refunds' || rawTab == 'fees'
                      ? 4
                      : (int.tryParse(rawTab ?? '') ?? (reqId != null ? 5 : (refId != null ? 4 : 0))));
              final subTab = (rawTab == 'refunds' || refId != null) ? 7 : null;
              return NoTransitionPage(
                key: ValueKey('hostel_${tab}_${subTab ?? 0}_${reqId ?? ''}_${refId ?? ''}'),
                child: HostelManagementScreen(
                  initialTab: tab,
                  initialSubTab: subTab,
                  initialRequestId: reqId,
                  initialRefundId: refId,
                ),
              );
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
              final apptId = state.uri.queryParameters['appointment_id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (apptId != null ? 1 : 0);
              return NoTransitionPage(
                key: ValueKey('adm_visitors_${tab}_${apptId ?? 'all'}'),
                child: VisitorsManagementScreen(
                  initialTab: tab,
                  initialAppointmentId: apptId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/visitors',
            pageBuilder: (_, state) {
              final apptId = state.uri.queryParameters['appointment_id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (apptId != null ? 1 : 0);
              return NoTransitionPage(
                key: ValueKey('visitors_${tab}_${apptId ?? 'all'}'),
                child: VisitorsManagementScreen(
                  initialTab: tab,
                  initialAppointmentId: apptId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/admin/inventory',
            pageBuilder: (_, state) {
              final poId = state.uri.queryParameters['po_id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (poId != null ? 2 : 0);
              return NoTransitionPage(
                key: ValueKey('adm_inv_${tab}_${poId ?? 'all'}'),
                child: InventoryManagementScreen(
                  initialTab: tab,
                  initialPoId: poId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/inventory',
            pageBuilder: (_, state) {
              final poId = state.uri.queryParameters['po_id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (poId != null ? 2 : 0);
              return NoTransitionPage(
                key: ValueKey('inv_${tab}_${poId ?? 'all'}'),
                child: InventoryManagementScreen(
                  initialTab: tab,
                  initialPoId: poId,
                ),
              );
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
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('adm_work_${tab}_${itemId ?? 'all'}'),
                child: WorkManagementScreen(initialTabIndex: tab, initialItemId: itemId),
              );
            },
          ),
          GoRoute(
            path: '/work',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('work_${tab}_${itemId ?? 'all'}'),
                child: WorkManagementScreen(initialTabIndex: tab, initialItemId: itemId),
              );
            },
          ),
          GoRoute(
            path: '/admin/work/board',
            pageBuilder: (_, state) {
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('adm_work_0_${itemId ?? 'all'}'),
                child: WorkManagementScreen(initialTabIndex: 0, initialItemId: itemId),
              );
            },
          ),
          GoRoute(
            path: '/admin/work/list',
            pageBuilder: (_, state) {
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('adm_work_1_${itemId ?? 'all'}'),
                child: WorkManagementScreen(initialTabIndex: 1, initialItemId: itemId),
              );
            },
          ),
          GoRoute(
            path: '/admin/work/backlog',
            pageBuilder: (_, state) {
              final itemId = state.uri.queryParameters['item_id'];
              return NoTransitionPage(
                key: ValueKey('adm_work_2_${itemId ?? 'all'}'),
                child: WorkManagementScreen(initialTabIndex: 2, initialItemId: itemId),
              );
            },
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
            pageBuilder: (_, state) {
              final bookingId = state.uri.queryParameters['booking_id'];
              return NoTransitionPage(
                key: ValueKey('adm_space_${bookingId ?? 'all'}'),
                child: CampusManagementScreen(initialTab: 2, initialBookingId: bookingId),
              );
            },
          ),
          GoRoute(
            path: '/admin/space-booking',
            redirect: (_, state) {
              final bookingId = state.uri.queryParameters['booking_id'];
              return bookingId != null
                  ? '/admin/campus/space-booking?booking_id=$bookingId'
                  : '/admin/campus/space-booking';
            },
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
            pageBuilder: (_, state) {
              final id = state.uri.queryParameters['id'] ?? state.uri.queryParameters['invoice_id'];
              return NoTransitionPage(
                key: ValueKey('adm_fees_${id ?? 'all'}'),
                child: StudentFeeManagementScreen(initialTargetId: id),
              );
            },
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
              final voucherId = state.uri.queryParameters['id'];
              final tabIdx = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (voucherId != null ? 4 : 0);
              return NoTransitionPage(
                key: ValueKey('adm_fin_${tabIdx}_${voucherId ?? 'all'}'),
                child: DeferredScreen(
                  chunkId: 'd_finance_tab',
                  loader: d_finance_tab.loadLibrary,
                  builder: (_) => d_finance_tab.FinanceTab(
                    initialTab: tabIdx,
                    initialVoucherId: voucherId,
                  ),
                ),
              );
            },
          ),
          GoRoute(
            path: '/admin/support',
            redirect: (_, __) => '/admin/dashboard',
          ),
          GoRoute(
            path: '/admin/live-chat',
            pageBuilder: (_, state) {
              final tabIdx = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final convId = state.uri.queryParameters['conv'];
              return NoTransitionPage(
                child: DeferredScreen(chunkId: 'd_live_chat_screen', loader: d_live_chat_screen.loadLibrary, builder: (_) => d_live_chat_screen.LiveChatSupportScreen(initialTab: tabIdx, initialConversationId: convId)),
              );
            },
          ),
          GoRoute(
            path: '/admin/tickets',
            pageBuilder: (_, state) {
              final ticketId = state.uri.queryParameters['ticket_id'];
              return NoTransitionPage(
                key: ValueKey('adm_tkt_${ticketId ?? 'all'}'),
                child: SupportTab(initialTicketId: ticketId),
              );
            },
          ),
          GoRoute(
            path: '/admin/contact-queries',
            pageBuilder: (_, state) {
              final tabIdx = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final qid = state.uri.queryParameters['query_id'];
              return NoTransitionPage(
                key: ValueKey('adm_cq_${tabIdx}_${qid ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_contact_queries_screen', loader: d_contact_queries_screen.loadLibrary, builder: (_) => d_contact_queries_screen.ContactQueriesScreen(initialTab: tabIdx, initialQueryId: qid)),
              );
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
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_hr_overview_screen', loader: d_hr_overview_screen.loadLibrary, builder: (_) => d_hr_overview_screen.HROverviewScreen())),
          ),
          GoRoute(
            path: '/hr/overview',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_hr_overview_screen', loader: d_hr_overview_screen.loadLibrary, builder: (_) => d_hr_overview_screen.HROverviewScreen())),
          ),
          GoRoute(
            path: '/admin/hr/recruitment',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_recruitment_screen', loader: d_recruitment_screen.loadLibrary, builder: (_) => d_recruitment_screen.RecruitmentScreen())),
          ),
          GoRoute(
            path: '/hr/recruitment',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_recruitment_screen', loader: d_recruitment_screen.loadLibrary, builder: (_) => d_recruitment_screen.RecruitmentScreen())),
          ),
          GoRoute(
            path: '/admin/hr/onboarding',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_hr_onboarding_screen', loader: d_hr_onboarding_screen.loadLibrary, builder: (_) => d_hr_onboarding_screen.HROnboardingScreen())),
          ),
          GoRoute(
            path: '/hr/onboarding',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_hr_onboarding_screen', loader: d_hr_onboarding_screen.loadLibrary, builder: (_) => d_hr_onboarding_screen.HROnboardingScreen())),
          ),
          GoRoute(
            path: '/admin/hr/training',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_hr_training_screen', loader: d_hr_training_screen.loadLibrary, builder: (_) => d_hr_training_screen.HRTrainingScreen())),
          ),
          GoRoute(
            path: '/hr/training',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_hr_training_screen', loader: d_hr_training_screen.loadLibrary, builder: (_) => d_hr_training_screen.HRTrainingScreen())),
          ),
          GoRoute(
            path: '/admin/hr/policies',
            pageBuilder: (_, state) {
              final polId = state.uri.queryParameters['policy_id'];
              return NoTransitionPage(
                key: ValueKey('adm_pol_${polId ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_hr_policies_screen', loader: d_hr_policies_screen.loadLibrary, builder: (_) => d_hr_policies_screen.HRPoliciesScreen(initialPolicyId: polId)),
              );
            },
          ),
          GoRoute(
            path: '/hr/policies',
            pageBuilder: (_, state) {
              final polId = state.uri.queryParameters['policy_id'];
              return NoTransitionPage(
                key: ValueKey('hr_pol_${polId ?? 'all'}'),
                child: DeferredScreen(chunkId: 'd_hr_policies_screen', loader: d_hr_policies_screen.loadLibrary, builder: (_) => d_hr_policies_screen.HRPoliciesScreen(initialPolicyId: polId)),
              );
            },
          ),

          GoRoute(
            path: '/admin/modules',
            redirect: (_, __) => '/admin/dashboard',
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
            path: '/admin/approvals',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_approvals_inbox_screen', loader: d_approvals_inbox_screen.loadLibrary, builder: (_) => d_approvals_inbox_screen.AdminApprovalsInboxScreen())),
          ),
          GoRoute(
            path: '/admin/emergency',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_emergency_screen', loader: d_emergency_screen.loadLibrary, builder: (_) => d_emergency_screen.EmergencyScreen())),
          ),


          GoRoute(
            path: '/admin/announcements',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final nid = state.uri.queryParameters['notice_id'];
              return NoTransitionPage(
                key: ValueKey('adm_ann_${tab}_${nid ?? 'all'}'),
                child: UniversalNoticesScreen(initialTab: tab, initialNoticeId: nid),
              );
            },
          ),
          GoRoute(
            path: '/admin/notices',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final nid = state.uri.queryParameters['notice_id'];
              return NoTransitionPage(
                key: ValueKey('adm_notices_${tab}_${nid ?? 'all'}'),
                child: UniversalNoticesScreen(initialTab: tab, initialNoticeId: nid),
              );
            },
          ),
          GoRoute(
            path: '/notices',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final nid = state.uri.queryParameters['notice_id'];
              return NoTransitionPage(
                key: ValueKey('notices_${tab}_${nid ?? 'all'}'),
                child: UniversalNoticesScreen(initialTab: tab, initialNoticeId: nid),
              );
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
              final leaveId = state.uri.queryParameters['leave_id'] ?? state.uri.queryParameters['id'];
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '') ??
                  (leaveId != null ? 5 : 0);
              return NoTransitionPage(
                key: ValueKey('admin_driver_screen_${tab}_${leaveId ?? 'all'}'),
                child: DeferredScreen(
                  chunkId: 'd_driver_management_screen',
                  loader: d_driver_management_screen.loadLibrary,
                  builder: (_) => d_driver_management_screen.DriverManagementScreen(
                    key: ValueKey('admin_driver_widget_${tab}_${leaveId ?? 'all'}'),
                    initialTab: tab,
                    initialLeaveId: leaveId,
                  ),
                ),
              );
            },
          ),
          GoRoute(
            path: '/admin/route-management',
            pageBuilder: (context, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              return NoTransitionPage(child: DeferredScreen(chunkId: 'd_route_management_screen', loader: d_route_management_screen.loadLibrary, builder: (_) => d_route_management_screen.RouteManagementScreen(key: ValueKey('admin_route_screen'), initialIndex: tab)));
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
              final leaveId = state.uri.queryParameters['leave_id'];
              return NoTransitionPage(
                key: ValueKey('adm_att_${tab}_${leaveId ?? 'all'}'),
                child: AttendanceManagementScreen(
                  initialTab: tab,
                  initialLeaveId: leaveId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/attendance',
            pageBuilder: (_, state) {
              final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final leaveId = state.uri.queryParameters['leave_id'];
              return NoTransitionPage(
                key: ValueKey('att_${tab}_${leaveId ?? 'all'}'),
                child: AttendanceManagementScreen(
                  initialTab: tab,
                  initialLeaveId: leaveId,
                ),
              );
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
            path: '/admin/leaderboard',
            redirect: (_, state) {
              final tab = state.uri.queryParameters['tab'];
              return tab != null
                  ? '/admin/leaderboard-xp?tab=$tab'
                  : '/admin/leaderboard-xp';
            },
          ),
          GoRoute(
            path: '/admin/leaderboard-xp',
            pageBuilder: (_, state) {
              final rawTab = state.uri.queryParameters['tab'];
              final tabIdx = parseXpTabIndex(rawTab);
              return NoTransitionPage(
                key: ValueKey('adm_xp_${rawTab ?? '0'}'),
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
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_contact_queries_screen', loader: d_contact_queries_screen.loadLibrary, builder: (_) => d_contact_queries_screen.ContactQueriesScreen())),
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
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_route_management_screen', loader: d_route_management_screen.loadLibrary, builder: (_) => d_route_management_screen.RouteManagementScreen(key: ValueKey('geofencing'), initialIndex: 4))),
          ),
          GoRoute(
            path: '/admin/settings',
            pageBuilder: (_, __) => NoTransitionPage(child: DeferredScreen(chunkId: 'd_system_config_screen', loader: d_system_config_screen.loadLibrary, builder: (_) => d_system_config_screen.AdminSystemConfigScreen())),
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

class _AdminPortalUnavailableScreen extends StatelessWidget {
  const _AdminPortalUnavailableScreen();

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
                'The domain "${host.isEmpty ? 'this host' : host}" is not currently linked to an active institution or partner organization.',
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
