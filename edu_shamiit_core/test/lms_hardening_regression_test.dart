import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_content_health_view.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_studio_assignments_view.dart';
import 'package:edu_shamiit_core/screens/lms/studio/lms_studio_courses_view.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_general_tab.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_lesson_players.dart';
import 'package:edu_shamiit_core/screens/lms/widgets/lms_palette.dart';
import 'package:edu_shamiit_core/utils/math_formatter.dart';

void main() {
  final sampleFilters = <String, dynamic>{
    'categories': [
      {'code': 'SCIENCE', 'label': 'Science'},
    ],
    'levels': [
      {'code': 'basic', 'label': 'Basic'},
      {'code': 'medium', 'label': 'Medium'},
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

  test('MathFormatter preserves escaped currency and formats LaTeX symbols accurately', () {
    final formatted = MathFormatter.cleanMathExpressions(r'Price is \$100 and \$200; impulse $J = \tau \leftarrow x$');
    expect(formatted, contains(r'$100'));
    expect(formatted, contains(r'$200'));
    expect(formatted, contains('τ'));
    expect(formatted, contains('←'));
    expect(formatted.contains(r'\lefttarrow'), isFalse);
  });

  test('LmsPalette.resolveUrl attaches auth token and institute_id on /api/lms/media/ paths only', () {
    LmsPalette.cachedAuthToken = 'tok123';
    LmsPalette.cachedInstituteId = 'sch456';

    final mediaResolved = LmsPalette.resolveUrl('/api/lms/media/doc-abc');
    expect(mediaResolved, contains('/api/lms/media/doc-abc'));
    expect(mediaResolved, contains('token=tok123'));
    expect(mediaResolved, contains('institute_id=sch456'));

    final extResolved = LmsPalette.resolveUrl('https://cdn.example.com/video.mp4');
    expect(extResolved, equals('https://cdn.example.com/video.mp4'));

    LmsPalette.cachedAuthToken = null;
    LmsPalette.cachedInstituteId = null;
  });

  testWidgets('LmsGeneralTab handles empty difficulty_level safely without RangeError', (tester) async {
    final emptyDiffCourse = <String, dynamic>{
      'id': 'c-empty-diff',
      'course_id': 'c-empty-diff',
      'title': 'General Orientation',
      'description': 'Course without difficulty tag.',
      'subject_name': 'General',
      'difficulty_level': '',
      'lesson_count': 2,
      'estimated_duration_minutes': 30,
      'xp_reward': 50,
      'completion_pct': 0,
      'is_bookmarked': false,
      'item_kind': 'course',
      'content_type': 'Course',
      'thumbnail_url': '',
    };

    final catalog = <String, dynamic>{
      'featured_courses': [emptyDiffCourse],
      'subjects': [],
      'recommended_courses': [emptyDiffCourse],
      'tab_counts': {'all': 1, 'in_progress': 0, 'completed': 0, 'bookmarked': 0},
      'items': [emptyDiffCourse],
      'total_count': 1,
      'page': 1,
      'has_more': false,
    };

    await tester.pumpWidget(
      wrap(
        LmsGeneralTab(
          catalog: catalog,
          contextData: const {'full_name': 'Student', 'xp': {}, 'learning_progress': {}},
          levels: const [],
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
      ),
    );
    await tester.pump();
    expect(find.text('General Orientation'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('LmsVideoLessonPlayer responds to seekTrigger and respects policy flags', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    final seekNotifier = ValueNotifier<int?>(null);
    int? lastSavedPos;
    bool? lastComplete;

    await tester.pumpWidget(
      wrap(
        LmsVideoLessonPlayer(
          lesson: const {
            'id': 'v-1',
            'title': 'Cellular Respiration',
            'media_duration_seconds': 300,
            'xp_reward': 100,
            'allow_bookmarks': false,
            'allow_notes': true,
          },
          progress: const {'last_position_seconds': 10, 'completed': false},
          seekTrigger: seekNotifier,
          onSaveProgress: ({int positionSec = 0, int lastPage = 0, int lastSlide = 0, double scrollPct = 0, int timeDeltaSec = 0, bool markComplete = false}) async {
            lastSavedPos = positionSec;
            lastComplete = markComplete;
          },
          onBookmark: () {},
          onAddTimestampNote: (_) {},
          onReportIssue: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Bookmark'), findsNothing);
    expect(find.textContaining('00:10 / 05:00'), findsOneWidget);

    seekNotifier.value = 125;
    await tester.pump();
    expect(lastSavedPos, equals(125));
    expect(find.textContaining('02:05 / 05:00'), findsOneWidget);

    final btn = find.text('Mark Complete (+100 XP)');
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pump();
    expect(lastComplete, isTrue);
    expect(tester.takeException(), isNull);
    seekNotifier.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('LmsPdfOrSlideOrAudioPlayer renders rich interactive flashcards & matching pairs and honors allow_downloads', (tester) async {
    bool completed = false;
    await tester.pumpWidget(
      wrap(
        LmsPdfOrSlideOrAudioPlayer(
          lesson: const {
            'id': 'int-1',
            'title': 'Gas Exchange Simulator',
            'lesson_type': 'interactive',
            'xp_reward': 80,
            'interactive_config': {
              'prompt': 'Match gases with their role',
              'front': 'Alveoli',
              'back': 'Tiny air sacs where O2/CO2 exchange occurs',
              'pairs': [
                {'left': 'O2', 'right': 'Inhaled for cellular respiration'},
                {'left': 'CO2', 'right': 'Exhaled waste gas'},
              ],
            },
          },
          progress: const {'completed': false},
          onSaveProgress: ({int positionSec = 0, int lastPage = 0, int lastSlide = 0, double scrollPct = 0, int timeDeltaSec = 0, bool markComplete = false}) async {
            if (markComplete) completed = true;
          },
          onDownload: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Interactive Learning Activity'), findsOneWidget);
    expect(find.text('Alveoli'), findsOneWidget);
    await tester.tap(find.text('Alveoli'));
    await tester.pump();
    expect(find.text('Tiny air sacs where O2/CO2 exchange occurs'), findsOneWidget);

    // Also test PDF download button hidden when allow_downloads == false
    await tester.pumpWidget(
      wrap(
        LmsPdfOrSlideOrAudioPlayer(
          lesson: const {
            'id': 'pdf-1',
            'title': 'Protected PDF Notes',
            'lesson_type': 'pdf',
            'allow_downloads': false,
            'xp_reward': 50,
          },
          progress: const {'completed': false},
          onSaveProgress: ({int positionSec = 0, int lastPage = 0, int lastSlide = 0, double scrollPct = 0, int timeDeltaSec = 0, bool markComplete = false}) async {},
          onDownload: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Download PDF'), findsNothing);
    expect(find.text('Mark PDF Read (+50 XP)'), findsOneWidget);
    expect(completed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Studio Courses, Assignments & Content Health render cleanly across Desktop, Tablet & Mobile in Light & Dark themes', (tester) async {
    for (final b in [Brightness.light, Brightness.dark]) {
      for (final sz in [const Size(1440, 900), const Size(820, 1080), const Size(390, 844)]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          wrap(
            Column(
              children: [
                StudioCoursesCatalogView(
                  filters: sampleFilters,
                  courseRoutePrefix: '/teacher/lms/course',
                  onDataChanged: () {},
                  onOpenAnalyticsForCourse: (_) {},
                ),
                const SizedBox(height: 16),
                StudioAssignmentsView(filters: sampleFilters),
                const SizedBox(height: 16),
                StudioContentHealthView(filters: sampleFilters),
              ],
            ),
            brightness: b,
            size: sz,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
