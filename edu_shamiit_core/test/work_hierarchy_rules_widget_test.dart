import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/providers/work_management_provider.dart';
import 'package:edu_shamiit_core/screens/work_management/services/work_api_service.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_hierarchy_helper.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/backlog/work_backlog_tab_view.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/dialogs/work_assignment_rules_dialog.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/drawers/work_item_detail_drawer.dart';

class _HierarchyFakeApiService extends WorkApiService {
  final List<WorkItemModel> seedItems;
  final List<BacklogEpicModel> seedEpics;

  _HierarchyFakeApiService({
    required this.seedItems,
    required this.seedEpics,
  });

  @override
  Future<List<WorkBoardModel>> getBoards({bool forceRefresh = false}) async {
    return const [
      WorkBoardModel(id: 'b1', name: 'Institute Board', code: 'IB'),
    ];
  }

  @override
  Future<List<WorkSprintModel>> getSprints({
    String? boardId,
    bool forceRefresh = false,
    bool includeArchived = false,
    String sortBy = 'sprint_number',
    bool sortAsc = true,
  }) async {
    return const [];
  }

  @override
  Future<Map<String, dynamic>> getItemsPaged({
    String? boardId,
    String? sprintId,
    String type = 'All',
    String status = 'All',
    String? assigneeId,
    String priority = 'All',
    String? search,
    String sortCol = 'created_at',
    String sortDir = 'DESC',
    int page = 1,
    int pageSize = 100,
    bool forceRefresh = false,
  }) async {
    return {
      'items': seedItems,
      'total': seedItems.length,
    };
  }

  @override
  Future<Map<String, dynamic>> getBacklogTree({
    String? boardId,
    String? epicId,
    String? search,
    String type = 'All',
    String? assigneeId,
    int page = 1,
    int pageSize = 200,
    bool forceRefresh = false,
  }) async {
    return {
      'epics': seedEpics,
      'items': seedItems,
      'stories': seedItems,
      'total': seedItems.length,
      'kpis': {'total_backlog': seedItems.length, 'epics': seedEpics.length},
    };
  }

  @override
  Future<WorkItemModel?> getItemDetail(String itemId,
      {bool forceRefresh = true}) async {
    for (final it in seedItems) {
      if (it.id == itemId) return it;
    }
    return null;
  }

  @override
  Future<List<WorkAssigneeModel>> getAssignableUsers({
    String? q,
    String? role,
    String? department,
    int limit = 100,
  }) async =>
      const [];

  @override
  Future<List<String>> getDepartments({bool forceRefresh = false}) async =>
      const [];
}

void main() {
  group('WorkHierarchyHelper Rules (EduSHAMIIT)', () {
    const epic1 = WorkItemModel(
      id: 'ep-1',
      itemNumber: 'WM-1',
      title: 'Root Epic',
      workType: 'EPIC',
      priority: 'HIGH',
      status: 'NEW',
    );
    const epic2 = WorkItemModel(
      id: 'ep-2',
      itemNumber: 'WM-2',
      title: 'Sub Epic Unassigned',
      workType: 'EPIC',
      priority: 'MEDIUM',
      status: 'NEW',
    );
    const story1 = WorkItemModel(
      id: 'st-1',
      itemNumber: 'WM-10',
      title: 'Assigned Story under Epic 1',
      workType: 'STORY',
      priority: 'MEDIUM',
      status: 'NEW',
      parentId: 'ep-1',
      parentCode: 'WM-1',
    );
    const storyFree = WorkItemModel(
      id: 'st-2',
      itemNumber: 'WM-11',
      title: 'Unassigned Story',
      workType: 'STORY',
      priority: 'MEDIUM',
      status: 'NEW',
    );
    const taskParented = WorkItemModel(
      id: 'tk-1',
      itemNumber: 'WM-20',
      title: 'Task already under Story 1',
      workType: 'TASK',
      priority: 'MEDIUM',
      status: 'NEW',
      parentId: 'st-1',
      parentCode: 'WM-10',
    );
    const taskFree = WorkItemModel(
      id: 'tk-2',
      itemNumber: 'WM-21',
      title: 'Unassigned Task',
      workType: 'TASK',
      priority: 'MEDIUM',
      status: 'NEW',
    );
    const bugFree = WorkItemModel(
      id: 'bg-1',
      itemNumber: 'WM-30',
      title: 'Unassigned Bug',
      workType: 'BUG',
      priority: 'HIGH',
      status: 'NEW',
    );

    final allItems = <WorkItemModel>[
      epic1,
      epic2,
      story1,
      storyFree,
      taskParented,
      taskFree,
      bugFree,
    ];

    test('tier order allows upper/same -> lower/same and blocks lower -> upper', () {
      expect(WorkHierarchyHelper.canBeChildOf('EPIC', 'STORY'), isTrue);
      expect(WorkHierarchyHelper.canBeChildOf('EPIC', 'TASK'), isTrue);
      expect(WorkHierarchyHelper.canBeChildOf('EPIC', 'BUG'), isTrue);
      expect(WorkHierarchyHelper.canBeChildOf('STORY', 'TASK'), isTrue);
      expect(WorkHierarchyHelper.canBeChildOf('TASK', 'BUG'), isTrue);

      expect(WorkHierarchyHelper.canBeChildOf('STORY', 'EPIC'), isFalse);
      expect(WorkHierarchyHelper.canBeChildOf('TASK', 'STORY'), isFalse);
      expect(WorkHierarchyHelper.canBeChildOf('BUG', 'EPIC'), isFalse);
    });

    test('wouldCreateCycle catches closed loops', () {
      const a = WorkItemModel(id: 'a', itemNumber: 'A', title: 'A', workType: 'STORY', priority: 'MEDIUM', status: 'NEW');
      const b = WorkItemModel(id: 'b', itemNumber: 'B', title: 'B', workType: 'STORY', priority: 'MEDIUM', status: 'NEW', parentId: 'a');
      const c = WorkItemModel(id: 'c', itemNumber: 'C', title: 'C', workType: 'STORY', priority: 'MEDIUM', status: 'NEW', parentId: 'b');
      final tree = <WorkItemModel>[a, b, c];

      expect(WorkHierarchyHelper.wouldCreateCycle(childId: 'a', parentId: 'c', allItems: tree), isTrue);
      expect(WorkHierarchyHelper.wouldCreateCycle(childId: 'tk-2', parentId: 'c', allItems: [...tree, taskFree]), isFalse);
    });

    test('eligibleChildCandidates excludes already-parented, ancestors, and higher tiers', () {
      final kidsForStoryFree = WorkHierarchyHelper.eligibleChildCandidates(
        parent: storyFree,
        allItems: allItems,
      ).map((e) => e.id).toSet();

      expect(kidsForStoryFree, isNot(contains('st-1')));
      expect(kidsForStoryFree, isNot(contains('tk-1')));
      expect(kidsForStoryFree, isNot(contains('ep-1')));
      expect(kidsForStoryFree, containsAll(['tk-2', 'bg-1']));
    });

    test('eligibleLinkCandidates allows ANY type for RELATED including parented items', () {
      final relatedForBug = WorkHierarchyHelper.eligibleLinkCandidates(
        source: bugFree,
        linkType: 'RELATED',
        allItems: allItems,
      ).map((e) => e.id).toSet();

      expect(relatedForBug, containsAll(['ep-1', 'ep-2', 'st-1', 'st-2', 'tk-1', 'tk-2']));
    });
  });

  group('WorkAssignmentRulesInfoButton & Backlog UI Tests (EduSHAMIIT)', () {
    testWidgets('Info (i) button opens Work Assignment & Hierarchy Rules dialog', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: WorkAssignmentRulesInfoButton(label: 'Rules'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Rules'));
      await tester.pumpAndSettle();

      expect(find.text('Work Assignment & Hierarchy Rules'), findsOneWidget);
      expect(find.text('3-Tier Work Item Hierarchy'), findsOneWidget);

      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('Work Assignment & Hierarchy Rules'), findsNothing);
    });

    testWidgets('Backlog shows All Backlog Items when no epic is selected, and renders recursive children', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const grandChildBug = WorkItemModel(
        id: 'bg-99',
        itemNumber: 'WM-99',
        title: 'Nested Sub-Bug',
        workType: 'BUG',
        priority: 'HIGH',
        status: 'NEW',
        parentId: 'tk-10',
      );
      const childTask = WorkItemModel(
        id: 'tk-10',
        itemNumber: 'WM-10',
        title: 'Story Child Task',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
        parentId: 'st-10',
        children: [grandChildBug],
      );
      const rootStory = WorkItemModel(
        id: 'st-10',
        itemNumber: 'WM-5',
        title: 'Root Story',
        workType: 'STORY',
        priority: 'MEDIUM',
        status: 'NEW',
        children: [childTask],
      );
      const epicA = BacklogEpicModel(
        id: 'ep-10',
        itemNumber: 'WM-1',
        title: 'First Epic',
        count: 3,
      );

      final fakeApi = _HierarchyFakeApiService(
        seedEpics: const [epicA],
        seedItems: const [rootStory],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(fakeApi),
            workBacklogProvider.overrideWith((ref) {
              final notifier = WorkBacklogNotifier(ref, fakeApi);
              notifier.state = const WorkBacklogState(
                epics: [epicA],
                stories: [rootStory],
                selectedEpic: null,
                currentEpicId: null,
                totalCount: 3,
              );
              return notifier;
            }),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: WorkBacklogTabView(
                onOpenDetail: (_) {},
                onQuickAction: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('All Backlog Items'), findsOneWidget);
      expect(find.text('WM-10'), findsOneWidget);
      expect(find.text('WM-99'), findsOneWidget);
      expect(find.text('Rules'), findsOneWidget);
    });

    testWidgets('Link Related Work Item filters CHILD vs RELATED accurately', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const epicItem = WorkItemModel(
          id: 'ep-1', itemNumber: 'WM-1', title: 'Epic One', workType: 'EPIC', priority: 'HIGH', status: 'NEW');
      const storyTarget = WorkItemModel(
          id: 'st-1', itemNumber: 'WM-2', title: 'Story Subject', workType: 'STORY', priority: 'MEDIUM', status: 'NEW');
      const assignedTask = WorkItemModel(
        id: 'tk-assigned',
        itemNumber: 'WM-3',
        title: 'Already Assigned Task',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
        parentId: 'ep-1',
        parentCode: 'WM-1',
      );
      const unassignedTask = WorkItemModel(
        id: 'tk-free',
        itemNumber: 'WM-4',
        title: 'Unassigned Free Task',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
      );

      final fakeApi = _HierarchyFakeApiService(
        seedEpics: const [BacklogEpicModel(id: 'ep-1', itemNumber: 'WM-1', title: 'Epic One')],
        seedItems: const [epicItem, storyTarget, assignedTask, unassignedTask],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(fakeApi),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: WorkItemDetailDrawer(
                item: storyTarget,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.ensureVisible(find.textContaining('Links ('));
      await tester.tap(find.textContaining('Links ('));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      await tester.ensureVisible(find.text('Add Link'));
      await tester.tap(find.text('Add Link'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Already Assigned Task'), findsOneWidget);
      expect(find.text('Epic One'), findsOneWidget);
      expect(find.text('Unassigned Free Task'), findsOneWidget);

      await tester.tap(find.text('Related (Any Work Type)').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Child (Attach Under This)').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Unassigned Free Task'), findsOneWidget);
      expect(find.text('Already Assigned Task'), findsNothing);
      expect(find.text('Epic One'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    });
  });
}
