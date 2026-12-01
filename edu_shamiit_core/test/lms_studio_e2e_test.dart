import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_content_health_view.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_content_hub_container.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_module_lesson_modals.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_studio_operations_tabs.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_studio_shared_widgets.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_lesson_players.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_palette.dart';

void main() {
  final sampleFilters = <String, dynamic>{
    'categories': [
      {'code': 'SCIENCE', 'label': 'Science'},
    ],
    'levels': [
      {'code': 'basic', 'label': 'Basic'},
      {'code': 'medium', 'label': 'Medium'},
    ],
    'lesson_types': [
      {'code': 'video', 'label': 'Video'},
      {'code': 'text', 'label': 'Text / Reading'},
      {'code': 'pdf', 'label': 'PDF Document'},
      {'code': 'audio', 'label': 'Audio'},
      {'code': 'presentation', 'label': 'Presentation'},
      {'code': 'interactive', 'label': 'Interactive'},
      {'code': 'quiz', 'label': 'Quiz'},
    ],
    'completion_criteria': [
      {'code': 'WATCH_90', 'label': 'Watch at least 90% of the video'},
      {'code': 'READ_90', 'label': 'Read at least 90% of the content'},
      {'code': 'VIEW_PDF_90', 'label': 'View at least 90% of the PDF'},
      {'code': 'PASS_QUIZ', 'label': 'Pass the linked assessment quiz'},
      {'code': 'COMPLETE_ACTIVITY_100', 'label': 'Complete the interactive activity (100%)'},
    ],
    'interactive_types': [
      {'code': 'HTML5_CUSTOM', 'label': 'HTML5 Interactive (Custom)'},
      {'code': 'DRAG_DROP', 'label': 'Drag & Drop Matching'},
    ],
    'languages': [
      {'code': 'EN', 'label': 'English'},
    ],
    'publication_statuses': [
      {'code': 'draft', 'label': 'Draft'},
      {'code': 'published', 'label': 'Published'},
    ],
    'academic_sessions': [
      {'code': '2026-27', 'label': '2026-27'},
    ],
    'assignment_types': [
      {'code': 'mandatory', 'label': 'Mandatory'},
    ],
    'priorities': [
      {'code': 'HIGH', 'label': 'High'},
    ],
    'subjects': [
      {'id': 'sub-1', 'name': 'Science'},
    ],
    'classes': [
      {'id': 'cls-8', 'name': 'Class 8'},
    ],
    'sections': [
      {'id': 'sec-8a', 'class_id': 'cls-8', 'name': '8-A'},
    ],
    'instructors': [
      {'id': 't-1', 'name': 'Dr. Meera Singh'},
    ],
    'sort_options': [
      {'code': 'recently_added', 'label': 'Recently Updated'},
    ],
  };

  final sampleDashboard = <String, dynamic>{
    'kpis': {
      'total_courses': 9,
      'published_courses': 8,
      'draft_courses': 1,
      'under_review_courses': 0,
      'total_modules': 9,
      'total_lessons': 17,
      'total_resources': 5,
      'total_enrolled': 12,
      'active_learners': 4,
      'completed_courses': 1,
      'pending_assignments': 2,
      'avg_completion_pct': 76,
    },
    'recent_courses': [
      {
        'id': 'c-1',
        'title': 'Human Respiratory System',
        'subject_name': 'Science',
        'module_count': 5,
        'lesson_count': 6,
        'enrolled_count': 320,
      },
    ],
    'recent_activity': [],
    'content_health': [
      {
        'course_id': 'c-1',
        'course_title': 'Draft Science Lab',
        'missing_thumbnail': true,
        'empty_lessons_count': 1,
      },
    ],
  };

  Widget wrap(Widget child, {Brightness brightness = Brightness.light, Size size = const Size(1440, 900)}) {
    return MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(
        theme: ThemeData(brightness: brightness, useMaterial3: true),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );
  }

  testWidgets('LMS Studio Overview & Courses views render cleanly across Desktop, Tablet & Mobile in Light & Dark themes', (tester) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1440, 900), const Size(820, 1080), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          wrap(
            StudioOverviewView(
              dashboard: sampleDashboard,
              filters: sampleFilters,
              courseRoutePrefix: '/admin/lms/courses',
              discoverRoute: '/admin/lms',
              onNavigateToCoursesScope: (_) {},
              onOpenAssignments: () {},
              onOpenEnrolments: () {},
              onRefresh: () {},
            ),
            brightness: b,
            size: sz,
          ),
        );
        await tester.pump();
        expect(find.text('Human Respiratory System'), findsOneWidget);
        expect(find.text('Content Completion Health (1)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Studio Add Module & 7-Type Create Lesson Modal (Video, Text, PDF, Interactive, Quiz/QB) switch dynamically', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;

    late BuildContext hostCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              hostCtx = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    // 1. Open Add Module Modal
    showStudioModuleModal(
      hostCtx,
      courseId: 'c-1',
      filters: sampleFilters,
      existingModules: const [],
    );
    await tester.pumpAndSettle();
    expect(find.text('Add Module'), findsWidgets);
    expect(find.text('Add in Module (Optional)'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // 2. Open Create New Lesson Modal and verify dynamic switching across Text, PDF, Interactive, Quiz
    showStudioLessonModal(
      hostCtx,
      courseId: 'c-1',
      chapterId: 'ch-1',
      chapterTitle: 'Module 1',
      filters: sampleFilters,
      siblingLessons: const [],
    );
    await tester.pumpAndSettle();
    expect(find.text('Create New Lesson'), findsOneWidget);
    expect(find.text('Upload Video'), findsOneWidget);

    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    expect(find.text('Text Content Editor'), findsOneWidget);

    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    expect(find.text('Upload PDF'), findsOneWidget);

    await tester.tap(find.text('Interactive'));
    await tester.pumpAndSettle();
    expect(find.text('Build Interactive (Online)'), findsOneWidget);
    await tester.tap(find.text('Flashcards'));
    await tester.pump();
    expect(find.text('FLASHCARDS'), findsOneWidget);

    await tester.tap(find.text('Quiz'));
    await tester.pump();
    expect(find.text('Open Paper Builder'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Rich Content Renderer & Text Editor Student Preview render tables, code blocks, equations & callouts across themes', (tester) async {
    const sampleRichMarkdown = '''
# Quadratic Fundamentals

> **Key Objective:** Understand roots and discriminant.

| Formula | Condition |
|---|---|
| D > 0 | Two real roots |
| D = 0 | One repeated root |

```python
def discriminant(a, b, c):
    return b * b - 4 * a * c
```

\$\$x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}\$\$
''';

    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1280, 800), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: b, useMaterial3: true),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Builder(
                  builder: (ctx) => LmsRichContentBody(
                    markdown: sampleRichMarkdown,
                    palette: LmsPalette.of(ctx),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('PYTHON'), findsOneWidget);
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Two real roots'), findsOneWidget);
        expect(find.text('fx'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Phase 2 KPI strip, interactive charts, pagination & searchable filters render cleanly on Desktop/Tablet/Mobile in Light/Dark themes', (tester) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1440, 900), const Size(820, 1080), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: b, useMaterial3: true),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    const LmsStudioKpiStrip(
                      items: [
                        LmsKpiItem(icon: Icons.assignment_rounded, value: '286', label: 'Total', color: Colors.indigo),
                        LmsKpiItem(icon: Icons.check_circle_rounded, value: '178', label: 'Completed', color: Colors.green),
                        LmsKpiItem(icon: Icons.warning_rounded, value: '12', label: 'Overdue', color: Colors.red),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const LmsDonutChartCard(
                      title: 'Course Completion Overview',
                      centerPrimary: '76.4%',
                      centerSecondary: 'Completion\nRate',
                      segments: [
                        LmsDonutSegment(key: 'completed', label: 'Completed', value: 34, color: Colors.green),
                        LmsDonutSegment(key: 'in_progress', label: 'In Progress', value: 10, color: Colors.blue),
                        LmsDonutSegment(key: 'not_started', label: 'Not Started', value: 4, color: Colors.amber),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const LmsTrendLineChartCard(
                      title: 'Learning Progress Trend',
                      points: [
                        {'label': 'Jan 1', 'value': 18},
                        {'label': 'Jan 15', 'value': 52},
                        {'label': 'Jan 31', 'value': 76},
                      ],
                    ),
                    const SizedBox(height: 12),
                    const LmsBarChartCard(
                      title: 'Assignment Performance',
                      bars: [
                        {'label': 'A1', 'value': 72},
                        {'label': 'A2', 'value': 85},
                      ],
                    ),
                    const SizedBox(height: 12),
                    LmsSearchableFilterDropdown(
                      label: 'Course',
                      value: null,
                      items: const [('c-1', 'Human Respiratory System')],
                      onChanged: (_) {},
                    ),
                    LmsServerPaginationBar(
                      page: 1,
                      totalPages: 5,
                      totalCount: 52,
                      visibleCount: 12,
                      itemLabel: 'assignments',
                      onPageChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('286'), findsOneWidget);
        expect(find.text('Course Completion Overview'), findsOneWidget);
        expect(find.text('Learning Progress Trend'), findsOneWidget);
        expect(find.text('Assignment Performance'), findsOneWidget);
        expect(find.text('Showing 1–12 of 52 assignments'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Phase 3 Content Hub (Content Library, Question Bank, Paper / Quiz Builder) & Content Health switch cleanly without overflow across viewports', (tester) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1440, 900), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: b, useMaterial3: true),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    StudioContentLibraryQbPaperHub(filters: sampleFilters),
                    const SizedBox(height: 16),
                    StudioContentHealthView(filters: sampleFilters),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Content Library'), findsWidgets);
        expect(find.text('Question Bank'), findsWidgets);
        expect(find.text('Paper / Quiz Builder'), findsWidgets);
        expect(find.text('Overview & Content Health'), findsOneWidget);

        await tester.tap(find.text('Question Bank').first);
        await tester.pump();
        await tester.tap(find.text('Paper / Quiz Builder').first);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Premium Create Lesson Modal renders all 7 single-row content types, Video Settings, Thumbnail & Learning Settings without overflow', (tester) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1366, 850), const Size(900, 800), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;

        late BuildContext hostCtx;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: b, useMaterial3: true),
            home: Scaffold(
              body: Builder(
                builder: (ctx) {
                  hostCtx = ctx;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        showStudioLessonModal(
          hostCtx,
          courseId: 'c-1',
          chapterId: 'ch-1',
          chapterTitle: 'Module 1: Introduction',
          filters: sampleFilters,
          siblingLessons: const [
            {'id': 'l-prev', 'title': '1. Intro Lesson'},
          ],
          existingLesson: {
            'id': 'l-cur',
            'title': 'Respiratory Disorders: Causes and Types',
            'lesson_type': 'video',
            'media_url': '/uploads/video.mp4',
            'duration_minutes': 12,
          },
        );
        await tester.pumpAndSettle();

        for (final label in ['Video', 'Text', 'PDF', 'Audio', 'Presentation', 'Interactive', 'Quiz']) {
          expect(find.text(label), findsWidgets);
        }
        expect(find.text('Video Settings'), findsOneWidget);
        expect(find.text('Thumbnail (Optional)'), findsOneWidget);
        expect(find.text('Uploaded'), findsOneWidget);
        expect(find.text('Learning Settings'), findsOneWidget);
        expect(find.text('Additional Options'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
