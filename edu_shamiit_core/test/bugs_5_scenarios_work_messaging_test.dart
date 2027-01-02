import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/providers/messaging_provider.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import 'package:edu_shamiit_core/screens/messaging/messaging_screen.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/providers/work_management_provider.dart';
import 'package:edu_shamiit_core/screens/work_management/services/work_api_service.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_filter_helper.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/backlog/work_backlog_tab_view.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/board/board_right_sidebar.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/board/work_board_tab_view.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/dialogs/create_edit_work_item_dialog.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback = (cert, host, port) => true;
  }
}

class _FakeWorkApiService extends WorkApiService {
  @override
  Future<List<WorkAssigneeModel>> getAssignableUsers({
    String? q,
    String? role,
    String? department,
    int limit = 100,
  }) async =>
      const [];

  @override
  Future<List<WorkBoardModel>> getBoards({bool forceRefresh = false}) async =>
      const [
        WorkBoardModel(id: 'b-1', name: 'EduSHAMIIT Platform', code: 'EDU'),
      ];

  @override
  Future<List<WorkSprintModel>> getSprints({
    String? boardId,
    bool forceRefresh = false,
    bool includeArchived = false,
    String sortBy = 'created_at',
    bool sortAsc = false,
  }) async =>
      const [];

  @override
  Future<Map<String, dynamic>> getOverview({
    String? boardId,
    String? sprintId,
    bool forceRefresh = false,
  }) async =>
      {};

  @override
  Future<Map<String, dynamic>> getAcademicOptions({String? classId}) async => {};

  @override
  Future<List<String>> getDepartments({bool forceRefresh = false}) async =>
      const ['Engineering', 'Operations'];

  @override
  Future<Map<String, int>> getWorkXpDefaults() async =>
      WorkApiService.fallbackWorkTypeXpDefaults;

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
  }) async =>
      const {'epics': <BacklogEpicModel>[], 'items': <WorkItemModel>[]};
}

class _MockWorkBacklogNotifier extends WorkBacklogNotifier {
  WorkBacklogState _customState;
  _MockWorkBacklogNotifier(this._customState);

  @override
  WorkBacklogState get state => _customState;

  @override
  void selectEpic(BacklogEpicModel epic) {
    _customState = _customState.copyWith(
      selectedEpic: epic,
      currentEpicId: epic.id.isNotEmpty ? epic.id : epic.itemNumber,
    );
  }

  @override
  Future<void> loadBacklog({
    String? boardId,
    String? epicId,
    String? search,
    bool forceRefresh = false,
    bool clearEpic = false,
  }) async {}
}

class _MockWorkBoardNotifier extends WorkBoardNotifier {
  _MockWorkBoardNotifier(List<KanbanColumnModel> cols)
      : super(null, _FakeWorkApiService()) {
    state = WorkBoardState(isLoading: false, columns: cols, boardId: 'all');
  }

  @override
  Future<void> loadBoard({
    String? boardId,
    String? sprintId,
    String? view,
    String? groupBy,
    String? search,
    bool forceRefresh = false,
  }) async {}
}

class _MockWorkOverviewNotifier extends WorkOverviewNotifier {
  _MockWorkOverviewNotifier(Map<String, dynamic> data) : super() {
    state = data;
  }

  @override
  Future<void> loadOverview({
    String? boardId,
    String? sprintId,
    bool forceRefresh = true,
  }) async {}
}

class _MockWorkListNotifier extends WorkListNotifier {
  _MockWorkListNotifier() : super(null, _FakeWorkApiService()) {
    state = const WorkListState(isLoading: false, items: []);
  }

  @override
  Future<void> loadPagedItems({
    String? boardId,
    String? sprintId,
    bool forceRefresh = false,
  }) async {}
}

class _MockPermNotifier extends PermissionNotifier {
  _MockPermNotifier(PermissionState s) {
    state = s;
  }

  Future<void> loadMyPermissions({bool forceRefresh = false}) async {}
}

class _FakeReplyScrollMessagingNotifier extends MessagingNotifier {
  final List<MessageItem> _seedHistory;
  _FakeReplyScrollMessagingNotifier(super.api, this._seedHistory);

  @override
  Future<void> fetchMessages({bool useCache = true}) async {
    state = state.copyWith(
      isLoading: false,
      conversations: [
        ChatConversation(
          id: 'conv-1',
          name: 'Academic Coordinator',
          role: 'Team Chat',
          phone: '',
          email: 'acad@shamiit.com',
          type: 'direct',
          lastMessage: _seedHistory.last.content,
          lastMessageTime: DateTime.now(),
          unreadCount: 0,
        ),
      ],
    );
  }

  @override
  Future<void> fetchChatHistory(
    String chatId, {
    bool refreshConversations = true,
    int limit = 50,
  }) async {
    state = state.copyWith(isLoading: false, chatHistory: _seedHistory);
  }

  @override
  Future<Map<String, dynamic>?> fetchContactDetails(String contactId) async =>
      null;

  @override
  Future<List<Map<String, dynamic>>> searchUsers(String query) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _TestHttpOverrides();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.isPlatformMode = true;
    ApiService.platformUser = {
      'id': 'u-me',
      'full_name': 'Naresh Upadhyay',
      'role': 'platform_owner',
      'email': 'owner@shamiit.com',
    };
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  group('Bugs (2).docx End-to-End Scenarios (EduSHAMIIT Core)', () {
    testWidgets(
      'Bug 1: MessagingScreen reply click iteratively scrolls off-screen top message into viewport',
      (tester) async {
        final now = DateTime.now();
        final history = List<MessageItem>.generate(45, (i) {
          final isFirst = i == 0;
          final isLast = i == 44;
          return MessageItem(
            id: 'msg-${i + 1}',
            senderId: isFirst ? 'conv-1' : 'u-me',
            senderName: isFirst ? 'Raghav' : 'Naresh',
            content: isFirst
                ? 'ORIGIN_MESSAGE_01_TARGET\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6'
                : 'Discussion entry #${i + 1} with variable height content\nMore detail on line 2 of entry ${i + 1}',
            replyToId: isLast ? 'msg-1' : null,
            createdAt: now.subtract(Duration(minutes: 60 - i)),
            isRead: true,
          );
        });

        await tester.binding.setSurfaceSize(const Size(1440, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              messagingProvider.overrideWith(
                (ref) => _FakeReplyScrollMessagingNotifier(ApiService(), history),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: MessagingScreen(
                  role: 'platform_owner',
                  initialChatId: 'conv-1',
                ),
              ),
            ),
          ),
        );
        for (int p = 0; p < 5; p++) {
          await tester.pump(const Duration(milliseconds: 120));
        }

        final chatListFinder = find.byWidgetPredicate(
          (w) => w is ListView && w.controller != null,
        );
        expect(chatListFinder, findsOneWidget);
        final listWidget = tester.widget<ListView>(chatListFinder);
        final scrollCtrl = listWidget.controller!;
        scrollCtrl.jumpTo(scrollCtrl.position.maxScrollExtent);
        await tester.pump(const Duration(milliseconds: 150));

        final replyQuote = find.textContaining('ORIGIN_MESSAGE_01_TARGET').last;
        expect(replyQuote, findsOneWidget);
        await tester.ensureVisible(replyQuote);
        await tester.tap(replyQuote);

        for (int p = 0; p < 25; p++) {
          await tester.pump(const Duration(milliseconds: 80));
        }

        final targetText = find.textContaining('Line 6');
        expect(targetText, findsOneWidget);
        final topLeft = tester.getTopLeft(targetText);
        expect(topLeft.dy >= 0 && topLeft.dy <= 800, isTrue);
      },
    );

    testWidgets(
      'Bug 2 & 3: Backlog Epics filter shows only Epics, Tasks filter shows TASK badges & count, sidebar count never mutates',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        const epic1 = BacklogEpicModel(
          id: 'ep-1',
          itemNumber: 'EDU-001',
          title: 'Admissions Suite',
          count: 3,
        );
        const epic2 = BacklogEpicModel(
          id: 'ep-2',
          itemNumber: 'EDU-002',
          title: 'Fee Ledger',
          count: 5,
        );
        const story1 = WorkItemModel(
          id: 'st-1',
          itemNumber: 'EDU-010',
          title: 'Online Enquiry Flow',
          workType: 'STORY',
          status: 'ACTIVE',
          priority: 'HIGH',
          parentId: 'ep-1',
          children: [
            WorkItemModel(
              id: 'tk-1',
              itemNumber: 'EDU-101',
              title: 'Validate OTP Form',
              workType: 'TASK',
              status: 'ACTIVE',
              priority: 'MEDIUM',
              parentId: 'st-1',
            ),
            WorkItemModel(
              id: 'tk-2',
              itemNumber: 'EDU-102',
              title: 'Persist Applicant Docs',
              workType: 'TASK',
              status: 'NEW',
              priority: 'LOW',
              parentId: 'st-1',
            ),
          ],
        );
        const standaloneTask = WorkItemModel(
          id: 'tk-3',
          itemNumber: 'EDU-103',
          title: 'Direct Edu Task',
          workType: 'TASK',
          status: 'ACTIVE',
          priority: 'MEDIUM',
          parentId: 'ep-1',
        );
        const standaloneBug = WorkItemModel(
          id: 'bg-1',
          itemNumber: 'EDU-201',
          title: 'Fix Timetable Sort',
          workType: 'BUG',
          status: 'NEW',
          priority: 'HIGH',
          parentId: 'ep-1',
        );

        const state = WorkBacklogState(
          stories: [story1, standaloneTask, standaloneBug],
          selectedEpic: epic1,
          epics: [epic1, epic2],
          totalCount: 6,
          kpis: {
            'total_backlog': 6,
            'epics': 2,
            'stories': 1,
            'tasks': 3,
            'bugs': 1,
          },
          isLoading: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              workApiServiceProvider.overrideWithValue(_FakeWorkApiService()),
              workBacklogProvider.overrideWith((ref) => _MockWorkBacklogNotifier(state)),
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
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Issues'), findsNothing);
        expect(find.text('Campus Digitalization'), findsNothing);
        expect(find.text('Tasks'), findsWidgets);
        expect(find.text('3'), findsWidgets);

        await tester.tap(find.text('Epics').first);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('All Matching Epics'), findsOneWidget);
        expect(find.text('Online Enquiry Flow'), findsNothing);
        expect(find.text('Admissions Suite'), findsWidgets);
        expect(find.text('Fee Ledger'), findsWidgets);

        await tester.tap(find.text('Tasks').first);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Validate OTP Form'), findsWidgets);
        expect(find.text('Persist Applicant Docs'), findsWidgets);
        expect(find.text('Direct Edu Task'), findsWidgets);
        expect(find.text('Online Enquiry Flow'), findsNothing);
        expect(find.text('TASK'), findsNWidgets(5));
        expect(find.text('STORY'), findsNothing);
        expect(find.textContaining('Add Task to'), findsNothing);

        await tester.tap(find.textContaining('Fee Ledger', findRichText: true).last);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('7'), findsNothing);

        await tester.pump(const Duration(seconds: 35));
      },
    );

    test('Bug 4: WorkFilterHelper excludes IMPROVEMENT and ISSUE', () {
      final opts = WorkFilterHelper.workTypeOptions;
      expect(opts.contains('IMPROVEMENT'), isFalse);
      expect(opts.contains('ISSUE'), isFalse);
      expect(opts, containsAll(['All', 'STORY', 'TASK', 'BUG', 'EPIC']));
    });

    testWidgets(
      'Bug 4: CreateEditWorkItemDialog excludes IMPROVEMENT and ISSUE',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              workApiServiceProvider.overrideWithValue(_FakeWorkApiService()),
              workBoardProvider.overrideWith((ref) => _MockWorkBoardNotifier(const [])),
              workListProvider.overrideWith((ref) => _MockWorkListNotifier()),
              workBacklogProvider.overrideWith(
                (ref) => _MockWorkBacklogNotifier(const WorkBacklogState(isLoading: false)),
              ),
              workOverviewProvider.overrideWith((ref) => _MockWorkOverviewNotifier(const {})),
              allSprintsProvider.overrideWith(
                (ref) => WorkAllSprintsNotifier(
                  ref,
                  _FakeWorkApiService(),
                  const WorkAllSprintsState(isLoading: false, sprints: []),
                ),
              ),
              permissionProvider.overrideWith(
                (ref) => _MockPermNotifier(const PermissionState(isLoaded: true)),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: CreateEditWorkItemDialog(initialWorkType: 'TASK'),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Improvement'), findsNothing);
        expect(find.text('Issue'), findsNothing);
        expect(find.text('IMPROVEMENT'), findsNothing);
        expect(find.text('ISSUE'), findsNothing);

        await tester.pump(const Duration(seconds: 35));
      },
    );

    testWidgets(
      'Bug 5: Board My Work Summary applies real scope filters (never Priority HIGH or System) and card tap opens detail',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final yesterday =
            DateTime.now().subtract(const Duration(days: 1)).toUtc().toIso8601String();
        final inTwoDays =
            DateTime.now().add(const Duration(days: 2)).toUtc().toIso8601String();

        final overdueLow = WorkItemModel(
          id: 'item-overdue',
          itemNumber: 'PLAT-010',
          title: 'Overdue Low Priority Task',
          workType: 'TASK',
          priority: 'LOW',
          status: 'ACTIVE',
          dueDate: yesterday,
          isOverdue: true,
          reporterId: 'u-other',
          assignees: const [
            WorkAssigneeModel(id: 'u-me', userId: 'u-me', fullName: 'King'),
          ],
        );
        final overdueOther = WorkItemModel(
          id: 'item-overdue-other',
          itemNumber: 'PLAT-011',
          title: 'Other User Overdue Task',
          workType: 'TASK',
          priority: 'LOW',
          status: 'ACTIVE',
          dueDate: yesterday,
          isOverdue: true,
          reporterId: 'u-other',
          assignees: const [
            WorkAssigneeModel(id: 'u-other', userId: 'u-other', fullName: 'Other Member'),
          ],
        );
        final completedHigh = WorkItemModel(
          id: 'item-done',
          itemNumber: 'PLAT-04014',
          title: 'Completed Legacy Check',
          workType: 'BUG',
          priority: 'HIGH',
          status: 'COMPLETED',
          reporterId: 'u-other',
        );
        final createdByMeDueSoon = WorkItemModel(
          id: 'item-mine',
          itemNumber: 'PLAT-020',
          title: 'Sprint Deployment Readiness',
          workType: 'STORY',
          priority: 'MEDIUM',
          status: 'NEW',
          dueDate: inTwoDays,
          reporterId: 'u-me',
        );

        final cols = [
          KanbanColumnModel(
            statusKey: 'NEW',
            name: 'New',
            color: '#64748B',
            count: 1,
            items: [createdByMeDueSoon],
          ),
          KanbanColumnModel(
            statusKey: 'ACTIVE',
            name: 'Active',
            color: '#3B82F6',
            count: 2,
            items: [overdueLow, overdueOther],
          ),
          KanbanColumnModel(
            statusKey: 'COMPLETED',
            name: 'Completed',
            color: '#10B981',
            count: 1,
            items: [completedHigh],
          ),
        ];

        WorkItemModel? openedItem;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              workApiServiceProvider.overrideWithValue(_FakeWorkApiService()),
              workBoardProvider.overrideWith((ref) => _MockWorkBoardNotifier(cols)),
              workOverviewProvider.overrideWith(
                (ref) => _MockWorkOverviewNotifier({
                  'overdue_count': 1,
                  'assigned_to_me': 0,
                  'created_by_me': 1,
                  'due_this_week': 1,
                }),
              ),
              allSprintsProvider.overrideWith(
                (ref) => WorkAllSprintsNotifier(
                  ref,
                  _FakeWorkApiService(),
                  const WorkAllSprintsState(isLoading: false, sprints: []),
                ),
              ),
              permissionProvider.overrideWith(
                (ref) => _MockPermNotifier(const PermissionState(isLoaded: true)),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: WorkBoardTabView(
                  onOpenDetail: (item) => openedItem = item,
                  onQuickAction: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        final overdueSidebarItem = find.descendant(
          of: find.byType(BoardRightSidebar),
          matching: find.text('Overdue'),
        );
        await tester.ensureVisible(overdueSidebarItem.first);
        await tester.tap(overdueSidebarItem.first);
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.textContaining('Priority: HIGH'), findsNothing);
        expect(find.text('Clear all'), findsOneWidget);
        expect(find.text('Overdue Low Priority Task'), findsOneWidget);
        expect(find.text('Other User Overdue Task'), findsNothing);
        expect(find.text('Completed Legacy Check'), findsNothing);

        final createdByMeItem = find.descendant(
          of: find.byType(BoardRightSidebar),
          matching: find.text('Created by Me'),
        );
        await tester.ensureVisible(createdByMeItem.first);
        await tester.tap(createdByMeItem.first);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('System'), findsNothing);
        expect(find.text('Clear all'), findsOneWidget);
        expect(find.text('Sprint Deployment Readiness'), findsOneWidget);
        expect(find.text('Overdue Low Priority Task'), findsNothing);

        await tester.ensureVisible(find.text('Clear all'));
        await tester.tap(find.text('Clear all'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.ensureVisible(find.text('Completed Legacy Check'));
        await tester.tap(find.text('Completed Legacy Check'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(openedItem?.itemNumber, 'PLAT-04014');
      },
    );
  });
}
