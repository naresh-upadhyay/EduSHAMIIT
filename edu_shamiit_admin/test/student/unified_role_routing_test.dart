import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_admin/student/features/student/attendance/screens/student_attendance.dart';
import 'package:edu_shamiit_admin/student/features/student/dashboard/screens/student_dashboard.dart';
import 'package:edu_shamiit_admin/student/features/student/exams/screens/student_exams.dart';
import 'package:edu_shamiit_admin/student/features/student/fees/screens/student_fees.dart';
import 'package:edu_shamiit_admin/student/features/student/results/screens/student_results.dart';
import 'package:edu_shamiit_admin/student/shared/widgets/student_shell_scaffold.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Unified Portal Student Module Integration', () {
    testWidgets('StudentShellScaffold hosts StudentDashboard cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = GoRouter(
        initialLocation: '/student/dashboard',
        routes: [
          ShellRoute(
            builder: (_, state, child) => StudentShellScaffold(
              location: state.uri.toString(),
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/student/dashboard',
                builder: (_, __) => const StudentDashboard(),
              ),
              GoRoute(
                path: '/student/fees',
                builder: (_, __) => const StudentFees(),
              ),
              GoRoute(
                path: '/student/results',
                builder: (_, __) => const StudentResults(),
              ),
              GoRoute(
                path: '/student/attendance',
                builder: (_, __) => const StudentAttendance(),
              ),
              GoRoute(
                path: '/student/exams',
                builder: (_, __) => const StudentExamsScreen(),
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            routerConfig: router,
            theme: getStudentTheme(brightness: Brightness.light),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(StudentShellScaffold), findsOneWidget);
      expect(find.byType(StudentDashboard), findsOneWidget);

      router.go('/student/fees');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(StudentFees), findsOneWidget);

      router.go('/student/exams');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(StudentExamsScreen), findsOneWidget);
    });

    testWidgets('Student role routes /dashboard to /student/dashboard and blocks /admin/dashboard', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith((ref) => _FakeStudentAuthNotifier(ref)),
          roleProvider.overrideWith((ref) => RoleNotifier()..setRole(UserRole.student)),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(routerProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: getStudentTheme(brightness: Brightness.light),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      router.go('/dashboard');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(StudentDashboard), findsOneWidget);

      router.go('/admin/dashboard');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(SharedUnauthorizedRoleScreen), findsOneWidget);
    });

    testWidgets('Institute portal blocks /platform/login and routes safely to institute home/login', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith((ref) => _FakeStudentAuthNotifier(ref)),
          roleProvider.overrideWith((ref) => RoleNotifier()..setRole(UserRole.student)),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(routerProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: getStudentTheme(brightness: Brightness.light),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      router.go('/platform/login');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(StudentDashboard), findsOneWidget);
      expect(find.text('EduSHAMIIT Partners'), findsNothing);
    });
  });
}

class _FakeStudentAuthNotifier extends AuthNotifier {
  _FakeStudentAuthNotifier(super.ref) {
    state = AuthState(
      isAuthenticated: true,
      role: UserRole.student,
      token: 'fake-student-token',
      userData: const {
        'id': 'stu-1',
        'full_name': 'Test Student',
        'role': 'student',
        'institute_id': '11111111-1111-1111-1111-111111111111',
      },
    );
  }

  @override
  Future<void> initialize() async {}
}
