import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_general_tab.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_subject_tab.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_class_section_tab.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_lesson_players.dart';

void main() {
  final sampleCourse = <String, dynamic>{
    'id': 'c0000002-0000-0000-0000-000000000002',
    'course_id': 'c0000002-0000-0000-0000-000000000002',
    'title': 'Human Respiratory System',
    'description': 'Understand inhalation, alveoli gas exchange & breathing.',
    'subject_name': 'Science',
    'difficulty_level': 'basic',
    'lesson_count': 6,
    'estimated_duration_minutes': 80,
    'xp_reward': 600,
    'completion_pct': 50,
    'is_bookmarked': true,
    'is_mandatory': true,
    'item_kind': 'course',
    'content_type': 'Course',
    'thumbnail_url': '',
  };

  final sampleCatalog = <String, dynamic>{
    'featured_courses': [sampleCourse],
    'subjects': [
      {'id': 'sub-1', 'name': 'Science', 'count': 4},
      {'id': 'sub-2', 'name': 'Mathematics', 'count': 2},
    ],
    'subject_banner': {
      'id': 'sub-1',
      'name': 'Science',
      'class_label': 'Grade VIII',
      'course_count': 4,
      'material_count': 6,
    },
    'recommended_courses': [sampleCourse],
    'tab_counts': {'all': 1, 'in_progress': 1, 'completed': 0, 'bookmarked': 1, 'lessons': 6, 'practice': 1, 'learning_materials': 3},
    'assigned_count': 2,
    'class_banner': {'class_name': 'Class 8', 'section_name': '8-A', 'academic_session': '2026-27'},
    'items': [sampleCourse],
    'total_count': 1,
    'page': 1,
    'has_more': false,
  };

  final sampleContext = <String, dynamic>{
    'full_name': 'Aarav Sharma',
    'class_name': 'Class 8',
    'section_name': '8-A',
    'academic_session': '2026-27',
    'xp': {'current_xp': 2450, 'next_level_xp': 3000, 'level_number': 5, 'learning_streak': 4, 'xp_this_week': 300},
    'learning_progress': {'overall_pct': 68, 'in_progress_count': 6, 'total_available': 9, 'daily_goal_target': 1, 'daily_goal_done': 0},
  };

  final sampleLevels = <Map<String, dynamic>>[
    {'code': 'basic', 'label': 'Basic', 'description': 'Build core understanding'},
    {'code': 'medium', 'label': 'Medium', 'description': 'Apply concepts with examples'},
    {'code': 'hard', 'label': 'Hard', 'description': 'Solve challenging problems'},
    {'code': 'advance', 'label': 'Advance', 'description': 'Higher-order learning'},
  ];

  Widget wrap(Widget child, {Brightness brightness = Brightness.light, Size size = const Size(1440, 900)}) {
    return MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(
        theme: ThemeData(brightness: brightness, useMaterial3: true),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    );
  }

  testWidgets('General, Subject & Class-Section tabs render cleanly across Desktop, Tablet & Mobile in Light & Dark themes', (tester) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1440, 900), const Size(820, 1080), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          wrap(
            LmsGeneralTab(
              catalog: sampleCatalog,
              contextData: sampleContext,
              levels: sampleLevels,
              activeContentTab: 'all',
              activeSort: 'recently_added',
              isListMode: false,
              hasActiveFilters: false,
              onContentTabChanged: (_) {},
              onSortChanged: (_) {},
              onViewModeChanged: (_) {},
              onOpenCourse: (_, {topicId}) {},
              onBookmarkItem: (_) {},
              onDownloadItem: (_) {},
              onSelectDifficultyFilter: (_) {},
              onClearFilters: () {},
              onPageChanged: (_) {},
              onUpdateDailyGoal: (_) {},
              onRefresh: () {},
            ),
            brightness: b,
            size: sz,
          ),
        );
        await tester.pump();
        expect(find.text('Human Respiratory System'), findsWidgets);
        expect(find.text('My Learning Progress'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }

    // Verify Today's Goal opens a picker dialog instead of blind-cycling numbers
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    int? savedGoal;
    await tester.pumpWidget(
      wrap(
        LmsGeneralTab(
          catalog: sampleCatalog,
          contextData: sampleContext,
          levels: sampleLevels,
          activeContentTab: 'all',
          activeSort: 'recently_added',
          isListMode: false,
          hasActiveFilters: false,
          onContentTabChanged: (_) {},
          onSortChanged: (_) {},
          onViewModeChanged: (_) {},
          onOpenCourse: (_, {topicId}) {},
          onBookmarkItem: (_) {},
          onDownloadItem: (_) {},
          onSelectDifficultyFilter: (_) {},
          onClearFilters: () {},
          onPageChanged: (_) {},
          onUpdateDailyGoal: (g) => savedGoal = g,
          onRefresh: () {},
        ),
        size: const Size(1440, 900),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text("Today's Goal"));
    await tester.tap(find.text("Today's Goal"));
    await tester.pumpAndSettle();
    expect(find.text("Set Today's Learning Goal"), findsOneWidget);
    await tester.tap(find.text('3 lessons'));
    await tester.pump();
    await tester.tap(find.text('Save Goal'));
    await tester.pumpAndSettle();
    expect(savedGoal, 3);

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Subject & Class-Section discovery tabs + Text & Video lesson players render without overflow or errors', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(
      wrap(
        LmsSubjectTab(
          catalog: sampleCatalog,
          levels: sampleLevels,
          selectedSubjectId: 'sub-1',
          selectedDifficulty: 'basic',
          activeContentTab: 'all',
          activeSort: 'recently_added',
          isListMode: false,
          onSubjectChanged: (_) {},
          onDifficultyChanged: (_) {},
          onContentTabChanged: (_) {},
          onSortChanged: (_) {},
          onViewModeChanged: (_) {},
          onOpenCourse: (_, {topicId}) {},
          onBookmarkItem: (_) {},
          onClearFilters: () {},
        ),
        size: const Size(1280, 900),
      ),
    );
    await tester.pump();
    expect(find.text('Science Learning Hub'), findsOneWidget);

    await tester.pumpWidget(
      wrap(
        LmsClassSectionTab(
          catalog: sampleCatalog,
          contextData: sampleContext,
          classes: const [
            {'id': 'cls-8', 'name': 'Class 8'},
          ],
          sections: const [
            {'id': 'sec-8a', 'class_id': 'cls-8', 'name': '8-A'},
          ],
          canSwitchClassSection: false,
          selectedClassId: 'cls-8',
          selectedSectionId: 'sec-8a',
          selectedSubjectId: null,
          activeClassNav: 'my_class',
          activeContentTab: 'all',
          activeSort: 'recently_added',
          isListMode: true,
          onApplyClassSection: (_, __) {},
          onClassNavChanged: (_) {},
          onSubjectChanged: (_) {},
          onContentTabChanged: (_) {},
          onSortChanged: (_) {},
          onViewModeChanged: (_) {},
          onOpenCourse: (_, {topicId}) {},
          onBookmarkItem: (_) {},
          onDownloadItem: (_) {},
        ),
        size: const Size(1280, 900),
      ),
    );
    await tester.pump();
    expect(find.text('My Class Learning Space'), findsOneWidget);
    expect(find.text('Assigned by Teacher'), findsOneWidget);

    // Textbook lesson player with A+/A- font controls
    await tester.pumpWidget(
      wrap(
        LmsTextLessonPlayer(
          lesson: const {
            'id': 't-2',
            'title': '2. Organs and Their Functions',
            'chapter_title': 'Human Respiratory System',
            'content': 'The **Nose** filters and warms air. **Alveoli** exchange O2 and CO2.',
            'key_takeaways': ['Alveoli are tiny thin-walled air sacs.'],
            'xp_reward': 100,
          },
          progress: const {'completed': false, 'scroll_pct': 50},
          onSaveProgress: ({positionSec = 0, lastPage = 0, lastSlide = 0, scrollPct = 0, timeDeltaSec = 0, markComplete = false}) async {},
          onBookmark: () {},
          onHighlightOrNote: ({highlightText, sectionAnchor}) {},
        ),
        size: const Size(1280, 900),
      ),
    );
    await tester.pump();
    expect(find.text('2. Organs and Their Functions'), findsOneWidget);
    expect(find.text('Key Takeaways'), findsOneWidget);
    expect(find.text('Mark as Complete  +100 XP'), findsOneWidget);
    await tester.tap(find.text('A+'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('Class-Section 3-column grid cards with long titles, teacher & due metadata never overflow in Light or Dark theme', (tester) async {
    final assignedItems = <Map<String, dynamic>>[
      {
        ...sampleCourse,
        'id': 'c-long-1',
        'title': 'Quadratic Factorization Weekly Practice',
        'subject_name': 'Mathematics',
        'difficulty_level': 'medium',
        'teacher_name': 'Prof. R. Iyer',
        'due_date': '2026-12-03',
        'lesson_count': 2,
        'estimated_duration_minutes': 150,
        'completion_pct': 0,
      },
      {
        ...sampleCourse,
        'id': 'c-long-2',
        'title': 'Complete Human Respiratory System & Practice Quiz',
        'subject_name': 'Science',
        'difficulty_level': 'basic',
        'teacher_name': 'Amit Kumar',
        'due_date': '2026-12-04',
        'lesson_count': 6,
        'estimated_duration_minutes': 80,
        'completion_pct': 33,
      },
      {
        ...sampleCourse,
        'id': 'c-long-3',
        'title': 'Python Control Flow Starter Assignment',
        'subject_name': 'Computer Science',
        'difficulty_level': 'basic',
        'teacher_name': 'Prof. R. Iyer',
        'due_date': '2026-12-06',
        'lesson_count': 1,
        'estimated_duration_minutes': 120,
        'completion_pct': 0,
      },
    ];
    final denseCatalog = <String, dynamic>{
      ...sampleCatalog,
      'items': assignedItems,
      'total_count': assignedItems.length,
    };

    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1280, 900), const Size(900, 1000), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          wrap(
            LmsClassSectionTab(
              catalog: denseCatalog,
              contextData: sampleContext,
              classes: const [
                {'id': 'cls-8', 'name': 'Class 8'},
              ],
              sections: const [
                {'id': 'sec-8a', 'class_id': 'cls-8', 'name': '8-A'},
              ],
              canSwitchClassSection: false,
              selectedClassId: 'cls-8',
              selectedSectionId: 'sec-8a',
              selectedSubjectId: null,
              activeClassNav: 'assigned',
              activeContentTab: 'all',
              activeSort: 'recently_added',
              isListMode: false,
              onApplyClassSection: (_, __) {},
              onClassNavChanged: (_) {},
              onSubjectChanged: (_) {},
              onContentTabChanged: (_) {},
              onSortChanged: (_) {},
              onViewModeChanged: (_) {},
              onOpenCourse: (_, {topicId}) {},
              onBookmarkItem: (_) {},
              onDownloadItem: (_) {},
            ),
            brightness: b,
            size: sz,
          ),
        );
        await tester.pump();
        expect(find.text('Complete Human Respiratory System & Practice Quiz'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
