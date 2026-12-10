import 'package:edu_shamiit_admin/student/features/shared/leave/screens/leave_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/dashboard/screens/student_dashboard.dart';
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_details_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_instructions_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/exams/screens/exam_submission_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/exams/screens/online_exam_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/screens/student_transport_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

const List<Size> _kTestViewports = [
  Size(360, 780),
  Size(768, 1024),
  Size(1280, 800),
];

bool _isBenignTestNetworkError(String msg) {
  return msg.contains('ClientException') ||
      msg.contains('SocketException') ||
      msg.contains('HttpException') ||
      msg.contains('NetworkImage') ||
      msg.contains('HTTP request failed') ||
      msg.contains('Connection refused');
}

Future<void> _pumpAcrossViewports(
  WidgetTester tester, {
  required Widget Function() builder,
  Duration settlePump = const Duration(milliseconds: 250),
}) async {
  for (final size in _kTestViewports) {
    final layoutErrors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      if (_isBenignTestNetworkError(msg)) return;
      layoutErrors.add(msg);
      prevOnError?.call(details);
    };

    try {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      final router = GoRouter(
        initialLocation: '/test',
        routes: [
          GoRoute(path: '/test', builder: (_, __) => builder()),
          GoRoute(path: '/login', builder: (_, __) => const SizedBox.shrink()),
          GoRoute(path: '/', builder: (_, __) => const SizedBox.shrink()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: const TextScaler.linear(1.2),
            ),
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      );
      await tester.pump(settlePump);

      final dynamic ex = tester.takeException();
      if (ex != null && !_isBenignTestNetworkError(ex.toString())) {
        layoutErrors.add(ex.toString());
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    expect(
      layoutErrors,
      isEmpty,
      reason: 'Layout/overflow errors at viewport $size: $layoutErrors',
    );
  }
}

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('StudentDashboard renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const StudentDashboard(),
      settlePump: const Duration(milliseconds: 500),
    );
  });

  testWidgets('LeaveScreen renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const LeaveScreen(),
    );
  });

  testWidgets('StudentTransport renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const StudentTransport(),
    );
  });

  testWidgets('OnlineExamScreen renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const OnlineExamScreen(),
    );
  });

  testWidgets('ExamDetailsScreen renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const ExamDetailsScreen(examId: 'exam-1'),
    );
  });

  testWidgets('ExamInstructionsScreen renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const ExamInstructionsScreen(examId: 'exam-1'),
    );
  });

  testWidgets('ExamSubmissionScreen renders cleanly across phone/tablet/desktop',
      (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const ExamSubmissionScreen(examId: 'exam-1'),
      settlePump: const Duration(milliseconds: 2200),
    );
  });
}
