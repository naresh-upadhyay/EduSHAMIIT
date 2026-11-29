import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/exams/screens/exam_review_ecosystem_screen.dart';

Map<String, dynamic> _sampleReviewPayload({bool locked = false}) {
  return {
    'exam': {
      'id': 'e20eb0e2-ad40-4c27-9966-08935c529395',
      'title': 'Science – Unit 2: Human Respiratory System (Online Quiz)',
      'subject_name': 'Science',
      'class_display': 'Grade VIII',
      'exam_date': '2026-11-28',
      'duration_minutes': 30,
      'total_marks': 25,
      'passing_marks': 10,
    },
    'student': {
      'id': 'u-1',
      'full_name': 'Aarav Sharma',
      'class_name': 'Grade VIII - A',
    },
    'completion_header': {
      'is_completed': true,
      'title': 'Quiz Completed!',
      'subtitle': 'Your attempt has been submitted successfully.',
      'submission_type': 'Manual Submission',
      'evaluation_status': 'Auto Evaluated',
      'review_availability': locked ? 'locked_window' : 'available',
    },
    'review_access': {
      'policy': 'after_window_closes',
      'availability_state': locked ? 'locked_window' : 'available',
      'lock_reason': locked
          ? 'Answer review is locked until the examination time window closes for all students.'
          : null,
      'seconds_until_unlock': locked ? 600 : 0,
      'can_view_answers': !locked,
      'show_student_answer': true,
      'show_correct_answer': !locked,
      'show_explanation': !locked,
      'show_marks_awarded': true,
      'show_teacher_remarks': true,
      'show_question_performance': true,
      'show_topic_performance': true,
      'show_answer_key': !locked,
      'allow_download': true,
      'allow_print': true,
      'is_staff_view': false,
    },
    'summary': {
      'total_questions': 2,
      'correct_count': 1,
      'incorrect_count': 1,
      'unanswered_count': 0,
      'partial_count': 0,
      'total_marks': 2,
      'marks_obtained': 1.0,
      'percentage': 50.0,
      'attempt_accuracy_pct': 50.0,
      'completion_rate_pct': 100.0,
      'result_status': 'Pass',
      'is_pass': true,
      'time_taken_seconds': 80,
      'time_taken_display': '01:20',
      'has_question_timings': true,
      'avg_time_per_question_sec': 40.0,
      'fastest_answer': {'question_number': 1, 'seconds': 25.0},
      'slowest_answer': {'question_number': 2, 'seconds': 55.0},
    },
    'questions': [
      {
        'id': 'q1',
        'number': 1,
        'question_type': 'mcq',
        'question_text': 'Which organ filters and warms incoming air?',
        'options': [
          {'label': 'A', 'text': 'Nasal Cavity', 'value': 'Nasal Cavity'},
          {'label': 'B', 'text': 'Stomach', 'value': 'Stomach'},
        ],
        'topic': 'Structure of Respiratory System',
        'difficulty': 'Easy',
        'max_marks': 1.0,
        'marks_obtained': 1.0,
        'status': 'correct',
        'is_flagged': false,
        'time_spent_sec': 25,
        'student_answer': 'Nasal Cavity',
        'student_answer_display': 'Nasal Cavity',
        'correct_answer': locked ? null : 'Nasal Cavity',
        'correct_answer_display': locked ? null : 'Nasal Cavity',
        'explanation': locked ? null : 'The nasal cavity filters dust and warms air.',
        'is_bookmarked': false,
        'notes': [],
      },
      {
        'id': 'q2',
        'number': 2,
        'question_type': 'mcq',
        'question_text': 'Which part of the human respiratory system exchanges gases?',
        'options': [
          {'label': 'A', 'text': 'Trachea', 'value': 'Trachea'},
          {'label': 'B', 'text': 'Alveoli', 'value': 'Alveoli'},
          {'label': 'C', 'text': 'Larynx', 'value': 'Larynx'},
        ],
        'topic': 'Gas Exchange',
        'difficulty': 'Moderate',
        'max_marks': 1.0,
        'marks_obtained': 0.0,
        'status': 'incorrect',
        'is_flagged': true,
        'time_spent_sec': 55,
        'student_answer': 'Larynx',
        'student_answer_display': 'Larynx',
        'correct_answer': locked ? null : 'Alveoli',
        'correct_answer_display': locked ? null : 'Alveoli',
        'explanation': locked ? null : 'Alveoli are thin-walled air sacs for gas exchange.',
        'is_bookmarked': false,
        'notes': [],
      },
    ],
    'analytics': {
      'option_choice_counts': {'A': 1, 'C': 1},
      'difficulty_analysis': [
        {'difficulty': 'Easy', 'total': 1, 'correct': 1, 'accuracy_pct': 100.0},
        {'difficulty': 'Moderate', 'total': 1, 'correct': 0, 'accuracy_pct': 0.0},
      ],
      'performance_trend': [
        {'exam_id': 'e1', 'title': 'Unit 1 Quiz', 'percentage': 64.0, 'is_current': false},
        {'exam_id': 'e20eb0e2', 'title': 'Unit 2 Quiz', 'percentage': 50.0, 'is_current': true},
      ],
      'strengths': ['Strong grasp of Structure of Respiratory System (100% accuracy).'],
      'areas_for_improvement': ['Revise Gas Exchange (1 incorrect — 0% accuracy).'],
      'next_steps': [
        {'id': 'review_incorrect', 'title': 'Review Incorrect Questions', 'subtitle': '1 Question(s)', 'target_tab': 0, 'filter': 'incorrect'},
        {'id': 'revise_topics', 'title': 'Revise Weak Topics', 'subtitle': '1 Topic(s)', 'target_tab': 2, 'topic_name': 'Gas Exchange'},
        {'id': 'practice_similar', 'title': 'Practice Topic Questions', 'subtitle': 'Targeted Quiz', 'target_tab': 3, 'action': 'open_practice', 'topic_name': 'Gas Exchange'},
        {'id': 'study_resources', 'title': 'Explore Learning Resources', 'subtitle': '2 Topic(s)', 'target_tab': 3, 'topic_name': 'Gas Exchange'},
      ],
    },
    'topics': [
      {
        'topic_name': 'Structure of Respiratory System',
        'subject_name': 'Science',
        'total_questions': 1,
        'correct': 1,
        'incorrect': 0,
        'unanswered': 0,
        'marks_obtained': 1.0,
        'max_marks': 1.0,
        'accuracy_pct': 100.0,
        'performance_level': 'Excellent',
        'performance_tier': 'excellent',
      },
      {
        'topic_name': 'Gas Exchange',
        'subject_name': 'Science',
        'total_questions': 1,
        'correct': 0,
        'incorrect': 1,
        'unanswered': 0,
        'marks_obtained': 0.0,
        'max_marks': 1.0,
        'accuracy_pct': 0.0,
        'performance_level': 'High Priority',
        'performance_tier': 'high_priority',
      },
    ],
    'lookups': {},
    'candidates': [],
  };
}

Future<void> _pumpReviewAtSize(
  WidgetTester tester,
  Size size, {
  ThemeMode themeMode = ThemeMode.light,
  bool locked = false,
  int initialTab = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;

  final errors = <FlutterErrorDetails>[];
  final orig = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        themeMode: themeMode,
        theme: ThemeData.light(useMaterial3: true),
        darkTheme: ThemeData.dark(useMaterial3: true),
        home: ExamReviewEcosystemScreen(
          examId: 'e20eb0e2-ad40-4c27-9966-08935c529395',
          initialTab: initialTab,
          initialReviewDataForTest: _sampleReviewPayload(locked: locked),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  FlutterError.onError = orig;

  expect(errors, isEmpty, reason: 'Unexpected Flutter layout/overflow errors at $size ($themeMode): $errors');
}

void main() {
  testWidgets('ExamReviewEcosystemScreen renders cleanly on Desktop, Tablet & Mobile in Light & Dark themes', (tester) async {
    for (final sz in [const Size(1440, 900), const Size(820, 1080), const Size(390, 844)]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        await _pumpReviewAtSize(tester, sz, themeMode: mode);
        expect(find.text('Quiz Completed!'), findsOneWidget);
        expect(find.text('Question Review'), findsOneWidget);
        expect(find.text('Summary & Analysis'), findsOneWidget);
        expect(find.text('Topic Wise Performance'), findsOneWidget);
        expect(find.text('Learning Resources'), findsOneWidget);
      }
    }
    addTearDown(tester.view.resetPhysicalSize);
  });

  testWidgets('Tabs 1, 2, 3, 4 render charts, topic performance, learning resources and security lock cleanly', (tester) async {
    await _pumpReviewAtSize(tester, const Size(1280, 900), initialTab: 0, locked: true);
    expect(find.text('Answer Key & Explanations Protected'), findsOneWidget);

    await tester.tap(find.text('Summary & Analysis').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Overall Performance'), findsOneWidget);
    expect(find.text('Time Analysis'), findsOneWidget);

    await tester.tap(find.text('Topic Wise Performance').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Topic Overview'), findsOneWidget);
    expect(find.text('Topic Performance Details'), findsOneWidget);

    await tester.tap(find.text('Learning Resources').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Topics & Learning Progress'), findsOneWidget);
    expect(find.text('AI Study Assistant'), findsOneWidget);
    expect(find.text('Your Personalized Study Plan'), findsOneWidget);

    addTearDown(tester.view.resetPhysicalSize);
  });
}
