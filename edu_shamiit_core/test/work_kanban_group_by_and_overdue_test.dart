import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/services/work_api_service.dart';
import 'package:edu_shamiit_core/screens/work_management/providers/work_management_provider.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_filter_helper.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/board/work_board_tab_view.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';

class _GroupByFakeApiService extends WorkApiService {
  final List<String> requestedGroupBys = [];

  static const _items = [
    WorkItemModel(
      id: 'i-new-ovd',
      itemNumber: 'PLAT-01561',
      title: 'Naresh Testing',
      workType: 'TASK',
      priority: 'MEDIUM',
      status: 'NEW',
      dueDate: '2024-01-01T00:00:00+05:30',
      isOverdue: true,
    ),
    WorkItemModel(
      id: 'i-res-past',
      itemNumber: 'PLAT-72324',
      title: 'Maths T2',
      workType: 'STORY',
      priority: 'URGENT',
      status: 'RESOLVED',
      dueDate: '2024-01-01T00:00:00+05:30',
      isOverdue: false,
    ),
    WorkItemModel(
      id: 'i-done-past',
      itemNumber: 'PLAT-44014',
      title: 'New Software Project',
      workType: 'BUG',
      priority: 'HIGH',
      status: 'COMPLETED',
      dueDate: '2024-01-01T00:00:00+05:30',
      isOverdue: false,
    ),
  ];

  @override
  Future<List<WorkBoardModel>> getBoards({bool forceRefresh = false}) async {
    return const [
      WorkBoardModel(id: 'b1', name: 'Institute Work Board', code: 'IWB'),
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
  Future<List<WorkAssigneeModel>> getAssignableUsers({
    String? q,
    String? role,
    String? department,
    int limit = 100,
  }) async {
    return const [];
  }

  @override
  Future<Map<String, dynamic>> getOverview({
    String? boardId,
    String? sprintId,
    bool forceRefresh = false,
  }) async {
    return {
      'kpis': {'total': 3, 'new': 1, 'active': 0, 'resolved': 1, 'completed': 1, 'overdue': 1},
      'my_work_summary': {
        'assigned_to_me': 3,
        'created_by_me': 3,
        'overdue': 1,
        'due_this_week': 0,
      },
    };
  }

  @override
  Future<List<KanbanColumnModel>> getBoardKanban(
    String boardId, {
    String? sprintId,
    String? view = 'All',
    String? groupBy = 'Status',
    String? search,
    bool forceRefresh = false,
  }) async {
    requestedGroupBys.add(groupBy ?? 'Status');
    final g = (groupBy ?? 'Status').toLowerCase();
    if (g.contains('type')) {
      return [
        KanbanColumnModel(statusKey: 'STORY', name: 'Story', color: '#8B5CF6', count: 1, items: [_items[1]]),
        KanbanColumnModel(statusKey: 'TASK', name: 'Task', color: '#3B82F6', count: 1, items: [_items[0]]),
        KanbanColumnModel(statusKey: 'BUG', name: 'Bug', color: '#EF4444', count: 1, items: [_items[2]]),
        const KanbanColumnModel(statusKey: 'EPIC', name: 'Epic', color: '#EC4899', count: 0, items: []),
      ];
    }
    if (g.contains('priority')) {
      return [
        KanbanColumnModel(statusKey: 'CRITICAL', name: 'Critical / Urgent', color: '#EF4444', count: 1, items: [_items[1]]),
        KanbanColumnModel(statusKey: 'HIGH', name: 'High', color: '#F59E0B', count: 1, items: [_items[2]]),
        KanbanColumnModel(statusKey: 'MEDIUM', name: 'Medium', color: '#3B82F6', count: 1, items: [_items[0]]),
        const KanbanColumnModel(statusKey: 'LOW', name: 'Low', color: '#10B981', count: 0, items: []),
      ];
    }
    return [
      KanbanColumnModel(statusKey: 'NEW', name: 'New', color: '#64748B', count: 1, items: [_items[0]]),
      const KanbanColumnModel(statusKey: 'ACTIVE', name: 'Active', color: '#3B82F6', count: 0, items: []),
      KanbanColumnModel(statusKey: 'RESOLVED', name: 'Resolved', color: '#10B981', count: 1, items: [_items[1]]),
      KanbanColumnModel(statusKey: 'COMPLETED', name: 'Completed', color: '#8B5CF6', count: 1, items: [_items[2]]),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduSHAMIIT WorkFilterHelper overdue & due-this-week rules', () {
    test('excludes Resolved, In Review, Review, Completed, Done, Closed, Cancelled from overdue', () {
      const closedStatuses = [
        'RESOLVED',
        'IN_REVIEW',
        'REVIEW',
        'COMPLETED',
        'DONE',
        'CLOSED',
        'CANCELLED',
      ];
      for (final st in closedStatuses) {
        final item = WorkItemModel(
          id: 'id-$st',
          itemNumber: 'PLAT-1',
          title: 'Closed task',
          workType: 'TASK',
          priority: 'MEDIUM',
          status: st,
          dueDate: '2024-01-01T00:00:00+05:30',
          isOverdue: true,
        );
        expect(
          WorkFilterHelper.isItemOverdue(item),
          isFalse,
          reason: '$st should never be considered overdue',
        );
        expect(
          WorkFilterHelper.isItemDueThisWeek(item),
          isFalse,
          reason: '$st should never be counted as due this week',
        );
      }

      const openPastItem = WorkItemModel(
        id: 'id-open',
        itemNumber: 'PLAT-01561',
        title: 'Naresh Testing',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
        dueDate: '2024-01-01T00:00:00+05:30',
        isOverdue: true,
      );
      expect(WorkFilterHelper.isItemOverdue(openPastItem), isTrue);

      final nowWall = DateFormatter.wallNowInConfig();
      final todayStr =
          '${nowWall.year.toString().padLeft(4, '0')}-${nowWall.month.toString().padLeft(2, '0')}-${nowWall.day.toString().padLeft(2, '0')}';
      final dueTodayOpen = WorkItemModel(
        id: 'id-today',
        itemNumber: 'PLAT-2',
        title: 'Due Today',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'ACTIVE',
        dueDate: todayStr,
      );
      expect(WorkFilterHelper.isItemOverdue(dueTodayOpen), isFalse);
      expect(WorkFilterHelper.isItemDueThisWeek(dueTodayOpen), isTrue);
    });
  });

  testWidgets('Changing Group by updates board columns to Work Type and Priority', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final fakeApi = _GroupByFakeApiService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workApiServiceProvider.overrideWithValue(fakeApi),
          workBoardProvider.overrideWith((ref) => WorkBoardNotifier(ref, fakeApi)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: WorkBoardTabView(
              onOpenDetail: (_) {},
              onQuickAction: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('New'), findsWidgets);
    expect(find.text('Resolved'), findsWidgets);

    await tester.tap(find.text('Status').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work Type').last);
    await tester.pumpAndSettle();

    expect(fakeApi.requestedGroupBys, contains('Work Type'));
    expect(find.text('Story'), findsWidgets);
    expect(find.text('Bug'), findsWidgets);
    expect(find.text('Epic'), findsWidgets);

    await tester.tap(find.text('Work Type').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Priority').last);
    await tester.pumpAndSettle();

    expect(fakeApi.requestedGroupBys, contains('Priority'));
    expect(find.text('Critical / Urgent'), findsWidgets);
    expect(find.text('High'), findsWidgets);
    expect(find.text('Medium'), findsWidgets);
    expect(find.text('Low'), findsWidgets);
  });
}
