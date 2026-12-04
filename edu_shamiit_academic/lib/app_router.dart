import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_academic/features/shared/splash/screens/splash_screen.dart';
import 'package:edu_shamiit_academic/features/student/dashboard/screens/student_dashboard.dart';
import 'package:edu_shamiit_academic/features/student/results/screens/student_results.dart';
import 'package:edu_shamiit_academic/features/student/attendance/screens/student_attendance.dart';
import 'package:edu_shamiit_academic/features/student/fees/screens/student_fees.dart';
import 'package:edu_shamiit_academic/features/shared/leave/screens/leave_screen.dart';
// StudentProfileScreen replaced by shared MyProfileScreen from edu_shamiit_core
// StudentNotifications replaced by shared AlertsNotificationsScreen from edu_shamiit_core
import 'package:edu_shamiit_academic/features/student/transport/screens/student_transport_screen.dart';

import 'package:edu_shamiit_academic/features/student/achievements/screens/student_achievements_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/student_exams.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/online_exam_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_details_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/identity_verification_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_instructions_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/live_exam_taking_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_submission_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_result_screen.dart';

import 'package:edu_shamiit_academic/shared/widgets/student_shell_scaffold.dart';

import 'package:edu_shamiit_academic/shared/screens/in_app_live_room_screen.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final studentShellKey = GlobalKey<NavigatorState>(debugLabel: 'studentShell');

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
    initialLocation: '/splash',
    refreshListenable: notifier,
    redirect: (context, state) {
      if (state.uri.path == '/splash' && Uri.base.hasFragment && Uri.base.fragment.startsWith('/careers')) {
        return Uri.base.fragment;
      }
      final authState = ref.read(authProvider);
      final isAuth = authState.isAuthenticated;
      
      final path = state.uri.path;
      final isSplash = path == '/splash';
      final isLogin = path == '/login';
      final isForgot = path == '/forgot-password';
      final isOtp = path == '/otp-verification';
      final isReset = path == '/reset-password';
      final isResetSuccess = path == '/password-reset-success';
      final isCareers = path.startsWith('/careers');
      final isUnauthorized = path == '/unauthorized';
      final isPublic = isSplash || isLogin || isForgot || isOtp || isReset || isResetSuccess || isCareers;

      // If user is NOT authenticated, and trying to access a private route, force to login
      if (!isAuth && !isPublic && !isUnauthorized && !authState.isLoading) {
        final dest = state.uri.toString();
        if (dest.startsWith('/meet/')) {
          return '/login?redirect=${Uri.encodeComponent(dest)}';
        }
        return '/login';
      }

      // If user IS authenticated:
      if (isAuth) {
        final perm = ref.read(permissionProvider);
        final role = authState.role;
        final isAcademicRole = perm.isLoaded
            ? (perm.isSystemRoot ||
                ((perm.portalAccess.toUpperCase() == 'ACADEMIC' ||
                        perm.portalAccess.toUpperCase() == 'ALL') &&
                    role != UserRole.teacher) ||
                perm.canAccessRoute('/student/dashboard'))
            : (role == UserRole.student || role == UserRole.parent);

        // If wrong portal role (e.g. Admin or Teacher) logged into Academic app
        if (!isAcademicRole) {
          if (!isUnauthorized && !isCareers) {
            return '/unauthorized';
          }
          return null; // Stay on /unauthorized
        }

        const preferredHome = '/student/dashboard';

        // If a valid academic user lands on /unauthorized, route to their dashboard
        if (isUnauthorized) {
          return preferredHome;
        }

        // If user IS authenticated and trying to access a public route (like login), push to dashboard
        if (isPublic && !isSplash && !isCareers) {
          final redir = state.uri.queryParameters['redirect'];
          if (redir != null && redir.startsWith('/meet/')) {
            return redir;
          }
          return preferredHome;
        }

        // Dynamic RBAC enforcement when permissions are loaded
        if (perm.isLoaded && !perm.isSystemRoot && !isPublic && !path.startsWith('/meet/')) {
          if (!perm.canAccessRoute(path)) {
            if (path != preferredHome && perm.canAccessRoute(preferredHome)) {
              return preferredHome;
            }
            return '/unauthorized';
          }
          return null;
        }

        // Enforce student-only path constraints before permissions finish loading
        if (path.startsWith('/teacher') ||
            path.startsWith('/academic') ||
            path == '/attendance' ||
            path.startsWith('/hostel') ||
            path == '/classes' ||
            path == '/library') {
          return '/student/dashboard';
        }
      }

      return null; // No redirect needed
    },
    routes: [
    // ─────────────── SHARED ROUTES (no bottom nav) ───────────────
    GoRoute(
      path: '/',
      redirect: (context, state) {
        final authState = ref.read(authProvider);
        if (!authState.isAuthenticated) return '/login';
        final role = authState.role;
        if (role == UserRole.student || role == UserRole.parent) return '/student/dashboard';
        return '/unauthorized';
      },
    ),
    GoRoute(
      path: '/splash',
      builder: (_, __) => const SplashScreen(),
    ),
    GoRoute(
      path: '/login',
      builder: (_, __) => const SharedLoginScreen(isAdmin: false),
    ),
    GoRoute(
      path: '/unauthorized',
      builder: (_, __) => const SharedUnauthorizedRoleScreen(
        appName: 'Academic Portal',
        allowedRolesDescription: 'Students and Parents',
      ),
    ),
    GoRoute(
      path: '/dashboard',
      redirect: (context, state) {
        final role = ref.read(authProvider).role;
        if (role == UserRole.student || role == UserRole.parent) {
          return '/student/dashboard';
        }
        return '/unauthorized';
      },
    ),
    GoRoute(
      path: '/admin/dashboard',
      redirect: (context, state) => '/unauthorized',
    ),
    GoRoute(
      path: '/forgot-password',
      builder: (_, __) => const SharedForgotPasswordScreen(isAdmin: false),
    ),
    GoRoute(
      path: '/otp-verification',
      builder: (context, state) {
        final args = state.extra as Map<String, dynamic>?;
        final email = args?['email'] as String? ?? '';
        final isLogin = args?['isLogin'] as bool? ?? false;
        final role = args?['role'] as UserRole?;
        return SharedOtpVerificationScreen(
          email: email,
          isLogin: isLogin,
          role: role,
          isAdmin: false,
        );
      },
    ),
    GoRoute(
      path: '/reset-password',
      builder: (context, state) {
        final args = state.extra as Map<String, dynamic>?;
        final email = args?['email'] as String? ?? '';
        final otp = args?['otp'] as String? ?? '';
        return SharedResetPasswordScreen(email: email, otp: otp, isAdmin: false);
      },
    ),
    GoRoute(
      path: '/password-reset-success',
      builder: (_, __) => const SharedPasswordResetSuccessScreen(isAdmin: false),
    ),
    GoRoute(
      path: '/careers',
      builder: (_, __) => const SharedCareersScreen(),
    ),
    GoRoute(
      path: '/careers/jobs/:slug',
      builder: (_, state) => SharedJobDetailsScreen(
        slug: state.pathParameters['slug'] ?? '',
      ),
    ),
    GoRoute(
      path: '/calendar',
      redirect: (context, state) => '/student/calendar',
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
      path: '/live-room',
      builder: (context, state) {
        final extra = state.extra is Map<String, dynamic> ? state.extra as Map<String, dynamic> : null;
        if (extra == null) {
          return SharedNotFoundScreen(
            path: state.uri.path,
            appName: 'Academic Portal',
            isAcademicApp: true,
          );
        }
        return InAppLiveRoomScreen(
          liveClassId: (extra['liveClassId'] ?? '').toString(),
          currentUserId: (extra['currentUserId'] ?? '').toString(),
          currentUserName: (extra['currentUserName'] ?? '').toString(),
          currentUserRole: (extra['currentUserRole'] ?? '').toString(),
          title: (extra['title'] ?? 'Live Class').toString(),
        );
      },
    ),

    // ─────────────── STUDENT SHELL (persistent bottom nav) ───────────────
    ShellRoute(
      navigatorKey: studentShellKey,
      builder: (context, state, child) => StudentShellScaffold(
        location: state.uri.toString(),
        child: child,
      ),
      routes: [
        GoRoute(
          path: '/student/dashboard',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentDashboard()),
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
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentResults()),
        ),
        GoRoute(
          path: '/student/fees',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentFees()),
        ),
        GoRoute(
          path: '/student/notices',
          pageBuilder: (_, __) => const NoTransitionPage(child: UniversalNoticesScreen()),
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
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentTransport()),
        ),

        GoRoute(
          path: '/student/attendance',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentAttendance()),
        ),
        GoRoute(
          path: '/student/achievements',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentAchievements()),
        ),
        GoRoute(
          path: '/student/profile',
          pageBuilder: (_, __) => const NoTransitionPage(child: MyProfileScreen()),
        ),
        GoRoute(
          path: '/student/leave-application',
          pageBuilder: (_, __) => const NoTransitionPage(child: LeaveScreen()),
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
          pageBuilder: (_, __) => const NoTransitionPage(
            child: StudentAchievements(initialTabIndex: 1, initialRecipientType: 'STUDENT'),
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
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentExamsScreen()),
        ),
        GoRoute(
          path: '/student/exams/details/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: ExamDetailsScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/student/exams/verify/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            final passcode = state.uri.queryParameters['passcode'];
            return NoTransitionPage(child: IdentityVerificationScreen(examId: id, passcode: passcode));
          },
        ),
        GoRoute(
          path: '/student/exams/instructions/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            final passcode = state.uri.queryParameters['passcode'];
            return NoTransitionPage(child: ExamInstructionsScreen(examId: id, passcode: passcode));
          },
        ),
        GoRoute(
          path: '/student/exams/live/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            final passcode = state.uri.queryParameters['passcode'];
            return NoTransitionPage(child: LiveExamTakingScreen(examId: id, passcode: passcode));
          },
        ),
        GoRoute(
          path: '/student/exams/submit/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            final autoStr = state.uri.queryParameters['auto'];
            final autoSubmitted = autoStr == 'true';
            return NoTransitionPage(
              child: ExamSubmissionScreen(examId: id, autoSubmitted: autoSubmitted),
            );
          },
        ),
        GoRoute(
          path: '/student/exams/result/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: ExamResultScreen(examId: id));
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
          pageBuilder: (_, __) => const NoTransitionPage(child: OnlineExamScreen()),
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
          pageBuilder: (_, __) => const NoTransitionPage(child: DocumentsScreen()),
        ),
      ],
    ),
  ],
  errorBuilder: (context, state) => SharedNotFoundScreen(
    path: state.uri.path,
    appName: 'Academic Portal',
    isAcademicApp: true,
  ),
);
});
