import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/screens/results_assessment/widgets/ra_shared_components.dart';

class _FakeRaNotifier extends ResultsAssessmentNotifier {
  _FakeRaNotifier(ResultsAssessmentState initial) : super() {
    state = initial;
  }

  @override
  Future<void> initialize({
    int initialTab = 0,
    int initialSettingsTab = 0,
    String? initialExamId,
    String? initialAcademicYear,
    String? initialTermCode,
    String? initialClassName,
    String? initialSectionName,
    String? initialSubjectName,
    String? initialAssessmentTypeCode,
    String? initialSearchQuery,
  }) async {
    state = state.copyWith(activeTab: initialTab, activeSettingsSubTab: initialSettingsTab);
  }

  @override
  Future<void> loadCurrentTab() async {}

  @override
  Future<void> loadSettingsSubTab(int subTab) async {}
}

ResultsAssessmentState _buildSeededState({int tab = 0, int subTab = 0}) {
  return ResultsAssessmentState(
    activeTab: tab,
    activeSettingsSubTab: subTab,
    academicYear: '2026-27',
    termCode: 'TERM_1',
    filterOptions: const RaFilterOptions(
      financialYears: [RaLookupOption(code: '2026-27', label: '2026-27')],
      terms: [RaLookupOption(code: 'TERM_1', label: 'Term I')],
      classes: [RaLookupOption(code: 'c1', label: 'Class 10'), RaLookupOption(code: 'c2', label: 'Class 11')],
      sections: [
        RaLookupOption(code: 'A', label: 'A', extra: 'Class 10'),
        RaLookupOption(code: '11-A', label: '11-A', extra: 'Class 11'),
        RaLookupOption(code: '11-B', label: '11-B', extra: 'Class 11'),
      ],
      subjects: [
        RaLookupOption(code: 's1', label: 'Mathematics'),
        RaLookupOption(code: 's2', label: 'Computer Science'),
        RaLookupOption(code: 's3', label: 'Biology'),
      ],
      subjectOfferings: [
        RaSubjectOffering(subjectId: 's1', subjectName: 'Mathematics', subjectCode: 'MATH', className: 'Class 10', sectionName: 'ALL_SECTIONS', academicYear: '2026-27'),
        RaSubjectOffering(subjectId: 's2', subjectName: 'Computer Science', subjectCode: 'CS', className: 'Class 11', sectionName: '11-A', academicYear: '2026-27'),
        RaSubjectOffering(subjectId: 's3', subjectName: 'Biology', subjectCode: 'BIO', className: 'Class 11', sectionName: '11-B', academicYear: '2026-27'),
      ],
      assessmentTypes: [
        {'id': 'at1', 'code': 'UNIT_TEST', 'label': 'Unit Test', 'category': 'Summative', 'default_weightage': 10, 'status': 'Active'},
        {'id': 'at2', 'code': 'TERM_EXAM', 'label': 'Term Exam', 'category': 'Summative', 'default_weightage': 60, 'status': 'Active'},
      ],
      evaluators: [RaLookupOption(code: 'e1', label: 'Mr. R. Kumar')],
      gradingSchemes: [
        {'id': 'gs1', 'name': 'Standard (A+ to F)', 'is_default': true, 'grade_type': 'Letter Grade', 'default_pass_percentage': 40, 'status': 'Active', 'details': [{'grade': 'A+', 'min_percentage': 90, 'max_percentage': 100, 'grade_point': 10, 'remarks': 'Outstanding', 'is_passing': true}]},
      ],
      settings: {
        'general': {'module_enabled': true, 'min_pass_percentage': 40},
        'result_publication': {'allow_scheduled_publication': true},
        'moderation': {'prevent_self_approval': true},
        'revaluation': {'enable_revaluation': true, 'revaluation_fee': 500},
        'remedial': {'at_risk_threshold_pct': 40},
      },
    ),
    assessments: const [
      RaAssessment(
        id: 'ass-1',
        assessmentSource: 'EXAM',
        assessmentCode: 'EX-001',
        title: 'Mathematics Term I',
        assessmentTypeCode: 'TERM_EXAM',
        academicYear: '2026-27',
        termCode: 'TERM_1',
        className: 'Class 10',
        sectionName: 'A',
        subjectName: 'Mathematics',
        maxMarks: 100,
        passingMarks: 40,
        weightagePct: 60,
        assessmentDate: '2026-10-15',
        instructions: '',
        evaluationMethod: 'NUMERICAL',
        assignedEvaluatorName: 'Mr. R. Kumar',
        evaluationStatus: 'IN_PROGRESS',
        moderationStatus: 'PENDING',
        isLocked: false,
        totalStudents: 36,
        evaluatedStudents: 28,
        avgPercentage: 78.4,
      ),
    ],
    assessmentsTotal: 1,
    selectedAssessmentId: 'ass-1',
    evaluationKpis: const {'total_assessments': 1, 'pending_evaluation': 1, 'completed_evaluations': 0, 'pending_verification': 0, 'pending_mark_entries': 8, 'overdue_evaluations': 0},
    studentMarks: const [
      RaStudentMark(
        studentId: 'stu-1',
        studentName: 'Aarav Sharma',
        admissionNumber: 'GW10023',
        rollNumber: '1',
        avatarUrl: '',
        className: 'Class 10',
        sectionName: 'A',
        attendanceStatus: 'PRESENT',
        obtainedMarks: 98,
        graceMarks: 0,
        finalMarks: 98,
        maxMarks: 100,
        percentage: 98.0,
        grade: 'A+',
        gradePoint: 10,
        evaluationStatus: 'EVALUATED',
        remarks: 'Excellent',
        evidenceUrl: '',
        isLocked: false,
      ),
    ],
    marksTotal: 1,
    marksPayload: const {'summary': {'total_students': 36, 'evaluated': 28, 'pending': 8, 'avg_marks': 78.4, 'avg_percentage': 78.4, 'pass_rate': 94.4, 'highest': 98, 'lowest': 42}},
    results: const [
      RaResultRecord(
        id: 'res-1',
        studentId: 'stu-1',
        studentName: 'Aarav Sharma',
        admissionNumber: 'GW10023',
        avatarUrl: '',
        academicYear: '2026-27',
        termCode: 'TERM_1',
        className: 'Class 10',
        sectionName: 'A',
        totalMaxMarks: 100,
        totalObtainedMarks: 98,
        percentage: 98.0,
        grade: 'A+',
        gradePoint: 10,
        cgpa: 10,
        resultStatus: 'DISTINCTION',
        promotionStatus: 'PROMOTED / ELIGIBLE',
        classRank: 1,
        sectionRank: 1,
        approvalStatus: 'PUBLISHED',
        isPublished: true,
        isLocked: true,
        currentVersionNo: 1,
        teacherRemarks: '',
        subjectBreakdown: [{'subject_name': 'Mathematics', 'obtained_marks': 98, 'max_marks': 100, 'percentage': 98, 'grade': 'A+', 'is_pass': true}],
      ),
    ],
    resultsTotal: 1,
    resultsKpis: const {'total_students': 36, 'results_published': 36, 'pass_rate': 94.4, 'avg_percentage': 78.4, 'distinction_count': 12, 'revaluation_requests': 2},
    revaluationRequests: const [
      RaRevaluationRequest(
        id: 'rv-1',
        requestNo: 'RV-2026-001',
        studentId: 'stu-1',
        studentName: 'Aarav Sharma',
        admissionNumber: 'GW10023',
        className: 'Class 10',
        sectionName: 'A',
        subjectName: 'Mathematics',
        examLabel: 'Term I',
        requestType: 'REVALUATION',
        originalMarks: 34,
        revisedMarks: 38,
        maxMarks: 40,
        reason: 'Step marking review',
        feeAmount: 500,
        paymentStatus: 'PENDING',
        assignedReviewerName: 'Mr. R. Kumar',
        reviewerRemarks: '4 marks added',
        status: 'APPROVED',
        submittedAt: '2026-10-20',
      ),
    ],
    revalTotal: 1,
  );
}

Widget _wrap(Widget child, {ThemeMode mode = ThemeMode.light, Size size = const Size(1440, 900), required ResultsAssessmentState state}) {
  return ProviderScope(
    overrides: [
      resultsAssessmentProvider.overrideWith((_) => _FakeRaNotifier(state)),
    ],
    child: MaterialApp(
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),
      themeMode: mode,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  testWidgets('Evaluation tab renders in light desktop without overflow', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 0), state: _buildSeededState(tab: 0)));
    await tester.pump();

    expect(find.text('Results & Assessment'), findsWidgets);
    expect(find.text('Aarav Sharma'), findsOneWidget);
    expect(find.text('Submit for Moderation'), findsOneWidget);
  });

  testWidgets('All 8 primary tabs navigate smoothly in dark mobile layout', (tester) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 0), mode: ThemeMode.dark, size: const Size(412, 892), state: _buildSeededState(tab: 0)));
    await tester.pump();

    for (final tabName in ['Results & Reports', 'Analysis & Insights', 'Gradebook', 'Moderation & Approval', 'Publish Results', 'Revaluation / Appeal', 'Settings']) {
      await tester.ensureVisible(find.text(tabName).first);
      await tester.tap(find.text(tabName).first);
      await tester.pump();
    }
    expect(find.text('General Settings'), findsOneWidget);
    expect(find.text('Audit & Logs'), findsOneWidget);
  });

  testWidgets('Settings exposes all 12 sub-tabs in tablet viewport', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 7, initialSettingsSubTab: 0), size: const Size(1024, 768), state: _buildSeededState(tab: 7, subTab: 0)));
    await tester.pump();

    for (final s in ['Assessment Types', 'Marking & Weightage', 'Grading & Grade Rules', 'Result & Publication', 'Moderation & Approval', 'Revaluation & Appeal', 'Remedial & Improvement', 'Reports & Templates', 'Notifications', 'Access & Permissions', 'Audit & Logs']) {
      expect(find.text(s), findsWidgets);
    }
  });

  testWidgets('Results tab omits duplicate charts, Moderation avoids double checkboxes, and Subjects cascade by section', (tester) async {
    final opts = _buildSeededState().filterOptions;
    expect(opts.subjectsFor('Class 11', '11-A'), containsAll(['All Subjects', 'Computer Science']));
    expect(opts.subjectsFor('Class 11', '11-A'), isNot(contains('Biology')));
    expect(opts.subjectsFor('Class 11', '11-B'), containsAll(['All Subjects', 'Biology']));
    expect(opts.subjectsFor('Class 11', '11-B'), isNot(contains('Computer Science')));

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // Tab 1: Results & Reports should NOT show duplicate Grade Distribution or Performance Trend charts
    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 1), state: _buildSeededState(tab: 1)));
    await tester.pump();
    expect(find.text('Grade Distribution'), findsNothing);
    expect(find.text('Performance Trend (Avg %)'), findsNothing);
    expect(find.text('Subject-wise Result Summary'), findsOneWidget);

    // Tab 4: Moderation should NOT have a redundant Select column or '+ +' buttons
    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 4), state: _buildSeededState(tab: 4)));
    await tester.pump();
    expect(find.text('Select'), findsNothing);
    expect(find.text('+ Create Assessment'), findsNothing);
  });

  testWidgets('RaPaginationBar renders compact fixed-width page pills instead of stretched bars', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    int tappedPage = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1200,
            child: RaPaginationBar(
              page: 1,
              pageSize: 10,
              totalCount: 90,
              onPageChanged: (p) => tappedPage = p,
              onPageSizeChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    for (final lbl in ['1', '2', '3', '4', '5']) {
      final f = find.text(lbl);
      expect(f, findsOneWidget);
      final sz = tester.getSize(f);
      expect(sz.width, lessThan(60), reason: 'Page pill $lbl must remain compact horizontally, never stretched full width');
    }
    await tester.tap(find.text('3'));
    expect(tappedPage, 3);
  });

  testWidgets('Moderation, Evaluation & Revaluation reveal contextual RaBulkActionBar strictly at TOP when checkboxes are checked', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final seeded = _buildSeededState(tab: 4).copyWith(
      moderationQueue: [
        {
          'id': 'ass-1',
          'title': 'Mathematics Term I',
          'class_name': 'Class 10',
          'subject_name': 'Mathematics',
          'evaluated_count': 28,
          'total_students': 36,
          'class_avg': 78,
          'max_marks': 100,
          'evaluator_name': 'Mr. R. Kumar',
          'moderation_status': 'PENDING',
        },
      ],
      moderationTotal: 1,
      moderationKpis: {'total_assessments': 1, 'pending_moderation': 1},
    );

    // Moderation Tab: bulk actions hidden initially and old bottom card removed
    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 4), state: seeded));
    await tester.pump();
    expect(find.text('Moderation & Approval Actions'), findsNothing);
    expect(find.text('Finalize & Approve'), findsNothing);

    // Check first row checkbox -> top RaBulkActionBar appears above table
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(find.text('1 Selected'), findsOneWidget);
    expect(find.text('Finalize & Approve'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(RaBulkActionBar)).dy, lessThan(tester.getTopLeft(find.byType(DataTable)).dy));

    // Evaluation Tab: check row -> top RaBulkActionBar appears above table
    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 0), state: seeded.copyWith(activeTab: 0)));
    await tester.pump();
    expect(find.text('Submit Selected for Moderation'), findsNothing);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(find.text('Submit Selected for Moderation'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(RaBulkActionBar)).dy, lessThan(tester.getTopLeft(find.byType(DataTable).first).dy));

    // Revaluation Tab: check row -> Bulk Approve bar appears above table
    await tester.pumpWidget(_wrap(const ResultsAssessmentScreen(initialTabIndex: 6), state: seeded.copyWith(activeTab: 6)));
    await tester.pump();
    expect(find.text('Bulk Approve'), findsNothing);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(find.text('Bulk Approve'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(RaBulkActionBar)).dy, lessThan(tester.getTopLeft(find.byType(DataTable)).dy));
  });

  testWidgets('All 12 rich Settings panels render cleanly without overflow across desktop and tablet', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final richState = _buildSeededState(tab: 7, subTab: 0).copyWith(
      gradingSchemes: const [
        {'id': 'gs1', 'name': 'Standard (A+ to F)', 'is_default': true, 'grade_type': 'Letter Grade', 'default_pass_percentage': 40, 'status': 'Active', 'details': [{'grade': 'A+', 'min_percentage': 90, 'max_percentage': 100, 'grade_point': 10, 'remarks': 'Outstanding', 'is_passing': true}]},
      ],
      weightageRules: [
        {'id': 'w1', 'assessment_label': 'Unit Test', 'class_name': 'All Classes', 'subject_name': 'All Subjects', 'weightage_pct': 20, 'max_marks': 100, 'min_passing_pct': 40, 'grace_marks_cap': 5, 'missing_policy': 'EXCLUDE_EXEMPTED', 'is_included': true},
      ],
      totalWeightage: 20,
      remedialData: {
        'programs': [{'id': 'rp1', 'title': 'Math Remedial', 'program_type': 'REMEDIAL', 'duration_weeks': 4, 'sessions_per_week': 2, 'purpose': 'Support', 'status': 'Active'}],
        'assignments': [{'id': 'ra1', 'student_name': 'Aarav Sharma', 'subject_name': 'Mathematics', 'sessions_attended': 2, 'sessions_total': 8, 'original_marks': 32, 'improved_marks': 45, 'status': 'IN_PROGRESS'}],
      },
      reportTemplates: [{'id': 'rt1', 'template_name': 'Standard Card', 'report_type': 'Report Card', 'format': 'PDF', 'paper_size': 'A4', 'version_label': 'v1.0', 'status': 'Active'}],
      notificationRules: [{'id': 'nr1', 'event_trigger': 'RESULT_PUBLISHED', 'category': 'Publication', 'template_name': 'Published Alert', 'status': 'Active'}],
      roleScopes: [
        {'id': 'rs1', 'display_name': 'System Admin', 'role_scope': 'INSTITUTION', 'user_count': 2, 'status': 'Active', 'permissions_matrix': {'results': {'view': true, 'approve': true, 'publish': true}}},
      ],
      auditLogsData: {'total_count': 1, 'kpis': {'total_logs': 1, 'success_actions': 1}, 'items': [{'occurred_at': '2026-11-27T10:00:00', 'actor_name': 'King Doe', 'action': 'CONFIG', 'event_category': 'Settings', 'target_name': 'General', 'details': 'Saved', 'result': 'Success'}]},
    );

    final expectedKeywords = {
      0: 'General Rules, Calculation Defaults & Policy Governance',
      1: 'Rules & Applicability Options',
      2: 'Cumulative Included Weightage',
      3: 'Live Score-to-Grade Simulator',
      4: 'Role Portal Result Visibility Matrix',
      5: 'Moderation Variance Thresholds & SLA Rules',
      6: 'Fees & Fee Management Integration',
      7: 'Remedial & Improvement Intervention Loop',
      8: 'Layout Configurator',
      9: 'Live Message Template Studio',
      10: 'Multi-Module Permission Matrix',
      11: 'Audit Capture Policies',
    };

    for (final entry in expectedKeywords.entries) {
      await tester.pumpWidget(_wrap(ResultsAssessmentScreen(initialTabIndex: 7, initialSettingsSubTab: entry.key), state: richState.copyWith(activeSettingsSubTab: entry.key)));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining(entry.value), findsWidgets, reason: 'Settings sub-tab ${entry.key} missing expected rich UI section ${entry.value}');
    }
  });
}
