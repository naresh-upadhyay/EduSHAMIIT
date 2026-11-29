import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/results_assessment/models/ra_models.dart';
import 'package:edu_shamiit_core/screens/results_assessment/providers/ra_provider.dart';
import 'package:edu_shamiit_core/screens/results_assessment/results_assessment_screen.dart';
import 'package:edu_shamiit_core/screens/results_assessment/widgets/ra_shared_components.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';

void main() {
  group('Exam <-> Results & Assessment Deep Integration', () {
    test('RaFilterOptions filters examCategoryTypes vs workAssignmentTypes cleanly and cascades subjects', () {
      final opts = RaFilterOptions.fromJson({
        'assessment_types': [
          {'type_code': 'PRACTICAL', 'type_name': 'Practical', 'applies_to': 'EXAM', 'status': 'Active'},
          {'type_code': 'TERM_EXAM', 'type_name': 'Term Exam', 'applies_to': 'EXAM', 'status': 'Active'},
          {'type_code': 'ASSIGNMENT', 'type_name': 'Assignment', 'applies_to': 'WORK_ASSIGNMENT', 'status': 'Active'},
          {'type_code': 'CLASSWORK', 'type_name': 'Classwork', 'applies_to': 'WORK_ASSIGNMENT', 'status': 'Active'},
          {'type_code': 'PROJECT', 'type_name': 'Project', 'applies_to': 'BOTH', 'status': 'Active'},
        ],
        'subjects': [
          {'code': 'Mathematics', 'name': 'Mathematics'},
          {'code': 'Science', 'name': 'Science'},
          {'code': 'Hindi', 'name': 'Hindi'},
        ],
        'subject_offerings': [
          {'subject_id': 's1', 'subject_name': 'Physics', 'class_name': 'Class 12', 'section_name': 'A', 'academic_year': '2026-27'},
          {'subject_id': 's2', 'subject_name': 'Commerce', 'class_name': 'Class 12', 'section_name': 'B', 'academic_year': '2026-27'},
        ],
      });

      final examCodes = opts.examCategoryTypes.map((e) => e['type_code']).toSet();
      expect(examCodes, containsAll(['PRACTICAL', 'TERM_EXAM', 'PROJECT']));
      expect(examCodes, isNot(contains('ASSIGNMENT')));
      expect(examCodes, isNot(contains('CLASSWORK')));

      final workCodes = opts.workAssignmentTypes.map((e) => e['type_code']).toSet();
      expect(workCodes, containsAll(['ASSIGNMENT', 'CLASSWORK', 'PROJECT']));
      expect(workCodes, isNot(contains('PRACTICAL')));

      final secASubs = opts.subjectsFor('Class 12', 'A', includeAllOption: false);
      expect(secASubs, ['Physics']);
      final secBSubs = opts.subjectsFor('Class 12', 'B', includeAllOption: false);
      expect(secBSubs, ['Commerce']);
    });

    test('ResultsAssessmentState preserves and clears deep-link examId focus', () {
      const initial = ResultsAssessmentState(
        activeTab: 3,
        examId: 'exam-uuid-123',
        academicYear: '2025-26',
        termCode: 'ALL',
        className: 'Class 10',
        sectionName: 'A',
        subjectName: 'Science',
        assessmentTypeCode: 'PRACTICAL',
      );
      expect(initial.examId, 'exam-uuid-123');
      final cleared = initial.copyWith(clearExamId: true);
      expect(cleared.examId, isNull);
    });

    test('kRaTabs follows logical academic workflow order', () {
      expect(
        kRaTabs.map((t) => t.label).toList(),
        [
          'Evaluation',
          'Gradebook',
          'Moderation & Approval',
          'Results & Reports',
          'Publish Results',
          'Revaluation / Appeal',
          'Analysis & Insights',
          'Settings',
          'Reports & Templates',
        ],
      );
    });

    testWidgets('ResultsAssessmentScreen renders Exam Focus banner when initialExamId is passed', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ResultsAssessmentScreen(
                initialTabIndex: 3,
                initialExamId: '5f2e8e03-2fa5-43e0-b0b5-f83df367a3a3',
                initialAcademicYear: '2025-26',
                initialTermCode: 'ALL',
                initialClassName: 'Class 10',
                initialSubjectName: 'Science',
                initialAssessmentTypeCode: 'PRACTICAL',
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('Focused on Selected Exam'), findsOneWidget);
      expect(find.text('Show All Assessments'), findsOneWidget);
    });

    testWidgets('RaHeaderAndTabs fills desktop width, RaFilterBar hides Term & Subject on Results, and RaStyledTable has zero overflow', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1360, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final searchCtrl = TextEditingController();
      addTearDown(searchCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  RaHeaderAndTabs(
                    activeTab: 3,
                    onTabSelect: (_) {},
                    assessmentSource: 'ALL',
                    onSourceToggle: (_) {},
                  ),
                  const SizedBox(height: 12),
                  RaFilterBar(
                    options: const RaFilterOptions(
                      financialYears: [RaLookupOption(code: '2026-27', label: '2026-27')],
                    ),
                    academicYear: '2026-27',
                    termCode: 'ALL',
                    className: 'All Classes',
                    sectionName: 'All',
                    subjectName: 'All Subjects',
                    assessmentTypeCode: 'ALL',
                    showSubjectFilter: false,
                    searchController: searchCtrl,
                    onSearchChanged: (_) {},
                    onApply: () {},
                    onReset: () {},
                    onFilterChange: ({academicYear, termCode, className, sectionName, subjectName, assessmentTypeCode}) {},
                  ),
                  const SizedBox(height: 12),
                  RaStyledTable(
                    child: DataTable(
                      columns: const [
                        DataColumn(label: Text('Code')),
                        DataColumn(label: Text('Title')),
                        DataColumn(label: Text('Class / Subject')),
                        DataColumn(label: Text('Actions')),
                      ],
                      rows: const [
                        DataRow(cells: [
                          DataCell(Text('RA-001')),
                          DataCell(Text('Mid Term Physics Practical')),
                          DataCell(Text('Class 10 • Science')),
                          DataCell(Text('View')),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final headerBox = tester.renderObject<RenderBox>(find.byType(RaHeaderAndTabs));
      expect(headerBox.size.width, greaterThanOrEqualTo(1300));
      expect(find.textContaining('Subject:'), findsNothing);
      expect(find.textContaining('Term:'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('WorkItemModel parses academicSession, termCode, countsTowardResult, and xpReward cleanly', () {
      final item = WorkItemModel.fromJson({
        'id': 'w1',
        'item_number': 'TK-9001',
        'title': 'Physics Lab Sheet',
        'work_type': 'HOMEWORK',
        'priority': 'MEDIUM',
        'status': 'NEW',
        'subject_id': 'sub-1',
        'subject_name': 'Physics',
        'max_marks': 30,
        'academic_session': '2026-27',
        'term_code': 'TERM_2',
        'counts_toward_result': false,
        'xp_reward': 75,
      });

      expect(item.subjectId, 'sub-1');
      expect(item.subjectName, 'Physics');
      expect(item.maxMarks, 30.0);
      expect(item.academicSession, '2026-27');
      expect(item.termCode, 'TERM_2');
      expect(item.countsTowardResult, isFalse);
      expect(item.xpReward, 75);
    });

    testWidgets('RaHeaderAndTabs places short description box on the LEFT side across all tabs', (tester) async {
      tester.view.physicalSize = const Size(1360, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Tab 3 (Results & Reports) -> Comprehensive Reports badge sits on the LEFT half, no floating middle box
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(14),
              child: RaHeaderAndTabs(
                activeTab: 3,
                onTabSelect: (_) {},
                assessmentSource: 'ALL',
                onSourceToggle: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final compBadge = find.text('Comprehensive Reports');
      expect(compBadge, findsOneWidget);
      final badgeRect = tester.getRect(compBadge);
      expect(badgeRect.left, lessThan(680.0), reason: 'Short description box must stay on the left half of header');

      // Tab 0 (Evaluation) -> Evaluate • Analyze • Improve badge on LEFT half, All Sources pill on RIGHT half
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(14),
              child: RaHeaderAndTabs(
                activeTab: 0,
                onTabSelect: (_) {},
                assessmentSource: 'ALL',
                onSourceToggle: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final evalBadgeRect = tester.getRect(find.text('Evaluate • Analyze • Improve'));
      final allSourcesRect = tester.getRect(find.text('All Sources'));
      expect(evalBadgeRect.left, lessThan(680.0));
      expect(allSourcesRect.left, greaterThan(evalBadgeRect.right));
    });

    test('raSortColumnIndex and raSortedItems handle numeric and text column sorting across pages cleanly', () {
      expect(raSortColumnIndex(const [null, 'assessment_code', 'title'], 'title'), 2);
      expect(raSortColumnIndex(const [null, 'assessment_code', 'title'], 'unknown'), isNull);

      final rows = [
        {'name': 'Zara', 'pct': '12.5'},
        {'name': 'Aarav', 'pct': '100'},
        {'name': 'Maya', 'pct': '9.4'},
      ];
      final byNumAsc = raSortedItems(rows, (r) => r['pct'], true);
      expect(byNumAsc.map((e) => e['name']).toList(), ['Maya', 'Zara', 'Aarav']);

      final byNameDesc = raSortedItems(rows, (r) => r['name'], false);
      expect(byNameDesc.map((e) => e['name']).toList(), ['Zara', 'Maya', 'Aarav']);
    });
  });
}
