import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_academic/features/shared/splash/screens/splash_screen.dart';
import 'package:edu_shamiit_academic/features/shared/settings/screens/settings_screen.dart';
import 'package:edu_shamiit_academic/features/student/dashboard/screens/student_dashboard.dart';
import 'package:edu_shamiit_academic/features/student/results/screens/student_results.dart';
import 'package:edu_shamiit_academic/features/student/homework/screens/student_homework.dart';
import 'package:edu_shamiit_academic/features/student/attendance/screens/student_attendance.dart';
import 'package:edu_shamiit_academic/features/student/fees/screens/student_fees.dart';
import 'package:edu_shamiit_academic/features/shared/leave/screens/leave_screen.dart';
// StudentProfileScreen replaced by shared MyProfileScreen from edu_shamiit_core
import 'package:edu_shamiit_academic/features/student/courses/screens/student_courses.dart';
import 'package:edu_shamiit_academic/features/student/courses/screens/student_course_details.dart';
import 'package:edu_shamiit_academic/features/teacher/my_classes/screens/teacher_class_subjects.dart';
import 'package:edu_shamiit_academic/features/teacher/courses/screens/teacher_course_details.dart';
import 'package:edu_shamiit_academic/features/student/notifications/screens/student_notifications.dart';
import 'package:edu_shamiit_academic/features/student/transport/screens/student_transport_screen.dart';

import 'package:edu_shamiit_academic/features/student/achievements/screens/student_achievements_screen.dart';
import 'package:edu_shamiit_academic/features/teacher/achievements/screens/teacher_achievements_screen.dart';
import 'package:edu_shamiit_academic/features/student/live_classes/screens/student_live_classes.dart';
import 'package:edu_shamiit_academic/features/student/settings/screens/student_settings.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/student_exams.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/online_exam_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_details_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/identity_verification_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_instructions_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/live_exam_taking_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_submission_screen.dart';
import 'package:edu_shamiit_academic/features/student/exams/screens/exam_result_screen.dart';

import 'package:edu_shamiit_academic/features/teacher/dashboard/screens/teacher_dashboard.dart';
import 'package:edu_shamiit_academic/features/teacher/homework/screens/teacher_homework.dart';
import 'package:edu_shamiit_academic/features/teacher/gradebook/screens/teacher_gradebook.dart';
import 'package:edu_shamiit_academic/features/teacher/my_classes/screens/teacher_my_classes.dart';
// TeacherProfileScreen replaced by shared MyProfileScreen from edu_shamiit_core
// Teacher exam screens are now universally imported via edu_shamiit_core
// teacher_leave.dart replaced by shared leave_screen.dart
import 'package:edu_shamiit_academic/features/teacher/salary/screens/teacher_salary.dart';
import 'package:edu_shamiit_academic/features/teacher/submissions/screens/teacher_submissions.dart';
import 'package:edu_shamiit_academic/features/teacher/notifications/screens/teacher_notifications.dart';
import 'package:edu_shamiit_academic/features/teacher/live_classes/screens/teacher_live_classes.dart';

import 'package:edu_shamiit_academic/features/teacher/student_directory/screens/teacher_student_directory.dart';
import 'package:edu_shamiit_academic/shared/widgets/student_shell_scaffold.dart';
import 'package:edu_shamiit_academic/shared/widgets/teacher_shell_scaffold.dart';

import 'package:edu_shamiit_academic/shared/screens/in_app_live_room_screen.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final studentShellKey = GlobalKey<NavigatorState>(debugLabel: 'studentShell');
final teacherShellKey = GlobalKey<NavigatorState>(debugLabel: 'teacherShell');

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
        final role = authState.role;
        final isAcademicRole = role == UserRole.teacher || role == UserRole.student || role == UserRole.parent;

        // If wrong role (e.g. Admin, Super Admin, Finance) logged into Academic app
        if (!isAcademicRole) {
          if (!isUnauthorized && !isCareers) {
            return '/unauthorized';
          }
          return null; // Stay on /unauthorized
        }

        // If a valid academic user lands on /unauthorized, route to their dashboard
        if (isUnauthorized) {
          return role == UserRole.teacher ? '/teacher/dashboard' : '/student/dashboard';
        }

        // If user IS authenticated and trying to access a public route (like login), push to dashboard
        if (isPublic && !isSplash && !isCareers) {
          final redir = state.uri.queryParameters['redirect'];
          if (redir != null && redir.startsWith('/meet/')) {
            return redir;
          }
          return role == UserRole.teacher ? '/teacher/dashboard' : '/student/dashboard';
        }

        // Enforce role constraints and path mismatches
        final isTeacher = role == UserRole.teacher;
        if (isTeacher && path.startsWith('/student')) {
          if (path == '/student/settings') return '/teacher/settings';
          return '/teacher/dashboard';
        }
        if (!isTeacher && path.startsWith('/teacher')) {
          if (path == '/teacher/settings') return '/student/settings';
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
        if (role == UserRole.teacher) return '/teacher/dashboard';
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
        allowedRolesDescription: 'Teachers, Students, and Parents',
      ),
    ),
    GoRoute(
      path: '/dashboard',
      redirect: (context, state) {
        final role = ref.read(authProvider).role;
        if (role == UserRole.teacher) {
          return '/teacher/dashboard';
        } else if (role == UserRole.student || role == UserRole.parent) {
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
      path: '/settings',
      redirect: (context, state) {
        final authState = ref.read(authProvider);
        final isTeacher = authState.role.value == 'teacher';
        return isTeacher ? '/teacher/settings' : '/student/settings';
      },
    ),
    GoRoute(
      path: '/calendar',
      redirect: (context, state) {
        final authState = ref.read(authProvider);
        final isTeacher = authState.role.value == 'teacher';
        return isTeacher ? '/teacher/calendar' : '/student/calendar';
      },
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
        final extra = state.extra as Map<String, dynamic>;
        return InAppLiveRoomScreen(
          liveClassId: extra['liveClassId'] as String,
          currentUserId: extra['currentUserId'] as String,
          currentUserName: extra['currentUserName'] as String,
          currentUserRole: extra['currentUserRole'] as String,
          title: extra['title'] as String,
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
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentHomework()),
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
          path: '/student/courses',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentCourses()),
        ),
        GoRoute(
          path: '/student/courses/:courseId/details',
          pageBuilder: (context, state) {
            final courseId = state.pathParameters['courseId']!;
            return NoTransitionPage(child: StudentCourseDetailsScreen(courseId: courseId));
          },
        ),
        GoRoute(
          path: '/student/notifications',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentNotifications()),
        ),
        GoRoute(
          path: '/student/live-classes',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentLiveClasses()),
          routes: [
            GoRoute(
              path: 'play/:id',
              pageBuilder: (context, state) {
                final classId = state.pathParameters['id']!;
                return NoTransitionPage(
                  child: StudentLiveClassPlayerScreen(classId: classId),
                );
              },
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
          path: '/student/settings',
          pageBuilder: (_, __) => const NoTransitionPage(child: StudentSettings()),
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

    // ─────────────── TEACHER SHELL (persistent bottom nav) ───────────────
    // ─────────────── TEACHER SHELL (persistent bottom nav) ───────────────
    ShellRoute(
      navigatorKey: teacherShellKey,
      builder: (context, state, child) => TeacherShellScaffold(
        location: state.uri.toString(),
        child: child,
      ),
      routes: [
        GoRoute(
          path: '/teacher/dashboard',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherDashboardScreen()),
        ),
        GoRoute(
          path: '/teacher/calendar',
          pageBuilder: (_, __) => const NoTransitionPage(child: UniversalCalendarScreen()),
        ),
        GoRoute(
          path: '/teacher/timetable',
          redirect: (_, __) => '/teacher/calendar',
        ),
        GoRoute(
          path: '/teacher/attendance',
          pageBuilder: (_, __) => const NoTransitionPage(child: AttendanceManagementScreen()),
        ),
        GoRoute(
          path: '/academic/attendance',
          pageBuilder: (_, __) => const NoTransitionPage(child: AttendanceManagementScreen()),
        ),
        GoRoute(
          path: '/attendance',
          pageBuilder: (_, __) => const NoTransitionPage(child: AttendanceManagementScreen()),
        ),
        GoRoute(
          path: '/teacher/homework',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherHomework()),
        ),
        GoRoute(
          path: '/teacher/gradebook',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherGradebook()),
        ),
        GoRoute(
          path: '/teacher/results-assessment',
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
          path: '/teacher/my-classes',
          pageBuilder: (_, __) => const NoTransitionPage(child: ClassManagementScreen()),
        ),
        GoRoute(
          path: '/academic/hostel',
          pageBuilder: (_, __) => const NoTransitionPage(child: HostelManagementScreen()),
        ),
        GoRoute(
          path: '/teacher/hostel',
          pageBuilder: (_, __) => const NoTransitionPage(child: HostelManagementScreen()),
        ),
        GoRoute(
          path: '/hostel',
          pageBuilder: (_, __) => const NoTransitionPage(child: HostelManagementScreen()),
        ),
        GoRoute(
          path: '/hostel/rooms',
          pageBuilder: (_, __) => const NoTransitionPage(child: HostelManagementScreen()),
        ),
        GoRoute(
          path: '/academic/classes',
          pageBuilder: (_, __) => const NoTransitionPage(child: ClassManagementScreen()),
        ),
        GoRoute(
          path: '/classes',
          pageBuilder: (_, __) => const NoTransitionPage(child: ClassManagementScreen()),
        ),
        GoRoute(
          path: '/teacher/library',
          pageBuilder: (_, __) => const NoTransitionPage(child: LibraryManagementScreen()),
        ),
        GoRoute(
          path: '/academic/library',
          pageBuilder: (_, __) => const NoTransitionPage(child: LibraryManagementScreen()),
        ),
        GoRoute(
          path: '/library',
          pageBuilder: (_, __) => const NoTransitionPage(child: LibraryManagementScreen()),
        ),
        GoRoute(
          path: '/teacher/my-classes/:classId/subjects',
          pageBuilder: (context, state) {
            final classId = state.pathParameters['classId']!;
            return NoTransitionPage(child: TeacherClassSubjectsScreen(classId: classId));
          },
        ),
        GoRoute(
          path: '/teacher/courses/:courseId/details',
          pageBuilder: (context, state) {
            final courseId = state.pathParameters['courseId']!;
            return NoTransitionPage(child: TeacherCourseDetailsScreen(courseId: courseId));
          },
        ),
        GoRoute(
          path: '/teacher/lms',
          pageBuilder: (_, state) {
            final mode = state.uri.queryParameters['mode'] ?? 'general';
            return NoTransitionPage(
              child: LmsHomeScreen(
                initialMode: mode,
                courseRoutePrefix: '/teacher/lms/courses',
                studioRoute: '/teacher/lms/studio',
                xpRoute: '/teacher/achievements',
                isStaffOverride: true,
              ),
            );
          },
        ),
        GoRoute(
          path: '/teacher/lms/studio',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(
              courseRoutePrefix: '/teacher/lms/courses',
              discoverRoute: '/teacher/lms',
            ),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/content-health',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 0, initialContentSubView: 1),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/content-library',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 0, initialContentSubView: 2, initialHubMode: 0),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/question-bank',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 0, initialContentSubView: 2, initialHubMode: 1),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/paper-builder',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 0, initialContentSubView: 2, initialHubMode: 2),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/assignments',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 1),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/enrolments',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 2),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/discussions',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsTeacherStudioScreen(courseRoutePrefix: '/teacher/lms/courses', discoverRoute: '/teacher/lms', initialMainTab: 4),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'course_progress', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports/students',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'student_progress', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports/modules',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'lesson_module_progress', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports/assignments',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'assignment_reports', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports/quizzes',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'quiz_reports', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports/engagement',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'engagement_activity', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/reports/certificates',
          pageBuilder: (_, __) => const NoTransitionPage(
            child: LmsProgressReportsHubView(initialReportKind: 'completion_certificates', isStandaloneRoute: true, courseRoutePrefix: '/teacher/lms/courses', studioRoutePrefix: '/teacher/lms'),
          ),
        ),
        GoRoute(
          path: '/teacher/lms/courses/:id',
          pageBuilder: (context, state) {
            final cid = state.pathParameters['id']!;
            final tid = state.uri.queryParameters['topicId'];
            return NoTransitionPage(
              child: LmsCourseDetailScreen(courseId: cid, initialTopicId: tid),
            );
          },
        ),
        GoRoute(
          path: '/teacher/class-detail',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherMyClasses()),
        ),
        GoRoute(
          path: '/teacher/achievements',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherAchievementsScreen()),
        ),
        GoRoute(
          path: '/teacher/notices',
          pageBuilder: (_, __) => const NoTransitionPage(child: UniversalNoticesScreen()),
        ),
        GoRoute(
          path: '/teacher/profile',
          pageBuilder: (_, __) => const NoTransitionPage(child: MyProfileScreen()),
        ),
        GoRoute(
          path: '/teacher/grading',
          redirect: (context, state) => '/teacher/gradebook',
        ),
        GoRoute(
          path: '/teacher/grading-config',
          redirect: (context, state) => '/teacher/gradebook',
        ),
        GoRoute(
          path: '/teacher/exams',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherExams()),
        ),
        GoRoute(
          path: '/teacher/exams/create',
          pageBuilder: (_, __) => const NoTransitionPage(child: CreateExamScreen()),
        ),
        GoRoute(
          path: '/teacher/exams/edit/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: CreateExamScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/teacher/exams/question-bank',
          pageBuilder: (_, __) => const NoTransitionPage(child: QuestionBankScreen()),
        ),
        GoRoute(
          path: '/teacher/exams/paper-builder',
          pageBuilder: (context, state) {
            final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
            return NoTransitionPage(child: ExamPaperBuilderScreen(examId: examId));
          },
        ),
        GoRoute(
          path: '/teacher/exams/instructions',
          pageBuilder: (context, state) {
            final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
            return NoTransitionPage(child: ExamPrestartScreen(examId: examId));
          },
        ),
        GoRoute(
          path: '/teacher/exams/take',
          pageBuilder: (context, state) {
            final examId = state.uri.queryParameters['examId'] ?? state.uri.queryParameters['exam_id'];
            return NoTransitionPage(child: TakeExamScreen(examId: examId));
          },
        ),
        GoRoute(
          path: '/teacher/exams/assign/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: AssignExamScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/teacher/exams/monitor/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: LiveMonitoringScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/teacher/exams/evaluate/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: ManualEvaluationScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/teacher/exams/publish/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: PublishResultScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/teacher/exams/analytics/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            return NoTransitionPage(child: TeacherExamAnalyticsScreen(examId: id));
          },
        ),
        GoRoute(
          path: '/teacher/exams/review/:id',
          pageBuilder: (context, state) {
            final id = state.pathParameters['id']!;
            final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
            return NoTransitionPage(child: ExamReviewEcosystemScreen(examId: id, initialTab: tab));
          },
        ),
        GoRoute(
          path: '/teacher/leave',
          pageBuilder: (_, __) => const NoTransitionPage(child: LeaveScreen()),
        ),
        GoRoute(
          path: '/teacher/salary',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherSalary()),
        ),
        GoRoute(
          path: '/teacher/submissions',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherSubmissions()),
        ),
        GoRoute(
          path: '/teacher/review-submissions',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherSubmissions()),
        ),
        GoRoute(
          path: '/teacher/notifications',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherNotifications()),
        ),
        GoRoute(
          path: '/teacher/live-classes',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherLiveClasses()),
          routes: [
            GoRoute(
              path: 'play/:id',
              pageBuilder: (context, state) {
                final classId = state.pathParameters['id']!;
                return NoTransitionPage(
                  child: StudentLiveClassPlayerScreen(classId: classId),
                );
              },
            ),
          ],
        ),
        GoRoute(
          path: '/teacher/live-session',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherLiveClasses()),
        ),

        GoRoute(
          path: '/teacher/student-directory',
          pageBuilder: (_, __) => const NoTransitionPage(child: TeacherStudentDirectory()),
        ),
        GoRoute(
          path: '/teacher/settings',
          pageBuilder: (_, __) => const NoTransitionPage(child: SettingsScreen()),
        ),
        GoRoute(
          path: '/teacher/ai-chat',
          pageBuilder: (context, state) {
            final from = state.uri.queryParameters['from'];
            return NoTransitionPage(child: AiChatScreen(launchedFrom: from));
          },
        ),
        GoRoute(
          path: '/teacher/documents',
          pageBuilder: (_, __) => const NoTransitionPage(child: DocumentsScreen()),
        ),
        GoRoute(
          path: '/teacher/messaging',
          pageBuilder: (context, state) {
            final chatId = state.uri.queryParameters['chat_id'];
            return NoTransitionPage(
              child: MessagingScreen(
                role: 'teacher',
                initialChatId: chatId,
              ),
            );
          },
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
