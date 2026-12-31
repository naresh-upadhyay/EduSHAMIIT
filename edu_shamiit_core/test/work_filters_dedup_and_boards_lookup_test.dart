import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/providers/work_management_provider.dart';
import 'package:edu_shamiit_core/screens/work_management/services/work_api_service.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_filter_helper.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/dialogs/create_edit_work_item_dialog.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/work_searchable_dropdown.dart';
import 'package:edu_shamiit_core/screens/work_management/work_management_screen.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';

class _TestHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest();
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  static final List<int> _transparentPng = [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ];
  @override
  int get statusCode => 200;
  @override
  int get contentLength => _transparentPng.length;
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    return Stream<List<int>>.fromIterable([_transparentPng]).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeLookupBoardsWorkApiService extends WorkApiService {
  Map<String, dynamic>? lastCreatedPayload;
  Map<String, dynamic>? lastUpdatedPayload;

  @override
  Future<Map<String, dynamic>> createWorkItem(Map<String, dynamic> payload) async {
    lastCreatedPayload = Map<String, dynamic>.from(payload);
    return {'success': true, 'item_number': 'TK-9999', 'id': 'new-item-9999'};
  }

  @override
  Future<bool> updateItem(String itemId, Map<String, dynamic> payload) async {
    lastUpdatedPayload = Map<String, dynamic>.from(payload);
    return true;
  }

  @override
  Future<List<WorkBoardModel>> getBoards({bool forceRefresh = false}) async {
    return const [
      WorkBoardModel(
        id: '31dacd93-15ee-4eed-8994-56973fd81245',
        lookupValueId: 'lv-iwb',
        name: 'Institute Work Board',
        code: 'IWB',
        sortOrder: 1,
      ),
      WorkBoardModel(
        id: 'a1111111-2222-3333-4444-555555555551',
        lookupValueId: 'lv-acb',
        name: 'Academic Board',
        code: 'ACB',
        sortOrder: 2,
      ),
      WorkBoardModel(
        id: 'a1111111-2222-3333-4444-555555555552',
        lookupValueId: 'lv-itb',
        name: 'IT & Infra Board',
        code: 'ITB',
        sortOrder: 3,
      ),
      WorkBoardModel(
        id: 'b9999999-2222-3333-4444-555555555554',
        lookupValueId: 'lv-spb',
        name: 'Sports & Hostels Board',
        code: 'SHB',
        sortOrder: 4,
      ),
    ];
  }

  @override
  Future<List<WorkAssigneeModel>> getAssignableUsers({
    String? q,
    String? role,
    String? department,
    int limit = 100,
  }) async {
    return const [
      WorkAssigneeModel(id: 'u1', userId: 'u1', fullName: 'Archana Shukla', role: 'teacher', department: 'Academic'),
      WorkAssigneeModel(id: 'u2', userId: 'u2', fullName: 'King Doe', role: 'super_admin', department: 'Administration'),
    ];
  }

  @override
  Future<List<WorkSprintModel>> getSprints({
    String? boardId,
    bool forceRefresh = false,
    bool includeArchived = false,
    String sortBy = 'sprint_number',
    bool sortAsc = true,
  }) async => const [];

  @override
  Future<Map<String, dynamic>> getOverview({String? boardId, String? sprintId, bool forceRefresh = false}) async => {};

  @override
  Future<List<KanbanColumnModel>> getBoardKanban(
    String boardId, {
    String? sprintId,
    String? view = 'All',
    String? groupBy = 'Status',
    String? search,
    bool forceRefresh = false,
  }) async =>
      const [];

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
  }) async =>
      {'total': 0, 'items': <WorkItemModel>[], 'kpis': <String, dynamic>{}};

  @override
  Future<Map<String, dynamic>> getBacklogTree({
    String? boardId,
    String? epicId,
    String? search,
    String type = 'All',
    String? assigneeId,
    int page = 1,
    int pageSize = 10,
    bool forceRefresh = false,
  }) async =>
      {'kpis': <String, dynamic>{}, 'epics': <BacklogEpicModel>[], 'items': <WorkItemModel>[]};

  @override
  Future<List<WorkAcademicClassModel>> getAcademicClasses() async => const [];

  @override
  Future<List<String>> getDepartments({bool forceRefresh = false}) async => const ['Academic', 'IT Services', 'Administration'];

  @override
  Future<Map<String, List<Map<String, String>>>> getLookups() async {
    return {
      'WORK_BOARD': [
        {'code': 'IWB', 'name': 'Institute Work Board'},
        {'code': 'ACB', 'name': 'Academic Board'},
        {'code': 'ITB', 'name': 'IT & Infra Board'},
        {'code': 'SHB', 'name': 'Sports & Hostels Board'},
      ],
      'WORK_ITEM_TYPE': [
        {'code': 'TASK', 'name': 'Task'},
        {'code': 'STORY', 'name': 'Story'},
        {'code': 'BUG', 'name': 'Bug'},
        {'code': 'ISSUE', 'name': 'Issue'},
        {'code': 'EPIC', 'name': 'Epic'},
      ],
      'WORK_ITEM_PRIORITY': [
        {'code': 'CRITICAL', 'name': 'Critical'},
        {'code': 'HIGH', 'name': 'High'},
        {'code': 'MEDIUM', 'name': 'Medium'},
        {'code': 'LOW', 'name': 'Low'},
      ],
      'WORK_ITEM_STATUS': [
        {'code': 'NEW', 'name': 'New'},
        {'code': 'ACTIVE', 'name': 'Active'},
        {'code': 'RESOLVED', 'name': 'Resolved'},
        {'code': 'COMPLETED', 'name': 'Completed'},
      ],
      'WORK_ITEM_CATEGORY': [
        {'code': 'ACADEMIC', 'name': 'Academic'},
        {'code': 'FACILITIES', 'name': 'Facilities'},
      ],
    };
  }
}

void main() {
  setUpAll(() {
    HttpOverrides.global = _TestHttpOverrides();
  });

  setUp(() {
    WorkFilterHelper.clearCache();
  });

  group('WORK_BOARD Lookup Key-Value Serialization & Dynamic Resolution', () {
    test('WorkBoardModel parses /v1/lookups/code/WORK_BOARD payload cleanly', () {
      final board = WorkBoardModel.fromJson({
        'id': 'lv-uuid-123',
        'board_id': 'wb-uuid-999',
        'code': 'SHB',
        'label': 'Sports & Hostels Board',
        'description': 'Dynamic board from lookup key-value table',
        'status': 'ACTIVE',
        'sort_order': 4,
      });

      expect(board.id, equals('wb-uuid-999'));
      expect(board.lookupValueId, equals('lv-uuid-123'));
      expect(board.code, equals('SHB'));
      expect(board.name, equals('Sports & Hostels Board'));
      expect(board.sortOrder, equals(4));
      expect(board.isActive, isTrue);
    });

    test('WorkFilterHelper.fetchBoards dynamically updates boardOptions and resolveBoardId', () async {
      final fakeApi = _FakeLookupBoardsWorkApiService();
      final boards = await WorkFilterHelper.fetchBoards(fakeApi, forceRefresh: true);

      expect(boards.length, equals(4));
      expect(WorkFilterHelper.boardOptions.first, equals('All Boards'));
      expect(WorkFilterHelper.boardOptions, contains('Sports & Hostels Board'));
      expect(
        WorkFilterHelper.resolveBoardId('Sports & Hostels Board'),
        equals('b9999999-2222-3333-4444-555555555554'),
      );
      expect(
        WorkFilterHelper.resolveBoardId('SHB'),
        equals('b9999999-2222-3333-4444-555555555554'),
      );
      expect(
        WorkFilterHelper.resolveBoardId('lv-spb'),
        equals('b9999999-2222-3333-4444-555555555554'),
      );
    });
  });

  group('All 5 Tabs: No View Filter, Unique Filters, Always-Visible Search & More Filters Toggle', () {
    testWidgets('Tab 0 (Board): removes View filter, shows Search Bar upfront, hides extra filters under More Filters', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(_FakeLookupBoardsWorkApiService()),
          ],
          child: const MaterialApp(
            home: WorkManagementScreen(initialTabIndex: 0),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // View filter must be gone
      expect(find.text('View: '), findsNothing);
      expect(find.text('Task & Story'), findsNothing);

      // Search bar must be visible BEFORE clicking More Filters
      expect(find.text('Search work items, #ID, label...'), findsOneWidget);
      expect(find.text('More Filters'), findsOneWidget);
      expect(find.text('Board: '), findsOneWidget);
      expect(find.text('Sprint: '), findsOneWidget);
      expect(find.text('Group by: '), findsOneWidget);

      // Extra filters must be hidden initially
      expect(find.text('Role: '), findsNothing);
      expect(find.text('Department: '), findsNothing);
      expect(find.text('Priority: '), findsNothing);

      // Tap More Filters -> reveals unique extra filters cleanly
      await tester.tap(find.text('More Filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Types: '), findsOneWidget);
      expect(find.text('Assigned to: '), findsOneWidget);
      expect(find.text('Role: '), findsOneWidget);
      expect(find.text('Department: '), findsOneWidget);
      expect(find.text('Team: '), findsOneWidget);
      expect(find.text('Priority: '), findsOneWidget);
      expect(find.text('Area: '), findsOneWidget);
    });

    testWidgets('Tab 1 (List): removes View & duplicate Work Type/Status/Assignee, keeps Search upfront + More Filters', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(_FakeLookupBoardsWorkApiService()),
          ],
          child: const MaterialApp(
            home: WorkManagementScreen(initialTabIndex: 1),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // View and old duplicate dropdown labels must be removed
      expect(find.text('View: '), findsNothing);
      expect(find.text('All Work Items'), findsNothing);
      expect(find.text('Work Type: '), findsNothing);
      expect(find.text('Assignee: '), findsNothing);

      // Search bar always visible + unique primary filters + More Filters button
      expect(find.text('Search work items, #ID, label...'), findsOneWidget);
      expect(find.text('Board: '), findsOneWidget);
      expect(find.text('Types: '), findsOneWidget);
      expect(find.text('Status: '), findsOneWidget);
      expect(find.text('More Filters'), findsOneWidget);

      // Extra filters hidden until More Filters tapped
      expect(find.text('Role: '), findsNothing);
      expect(find.text('Department: '), findsNothing);
      expect(find.text('Sprint: '), findsNothing);

      await tester.tap(find.text('More Filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Verify exactly ONE instance of Types, Status, Assigned to (zero duplicates)
      expect(find.text('Types: '), findsOneWidget);
      expect(find.text('Status: '), findsOneWidget);
      expect(find.text('Assigned to: '), findsOneWidget);
      expect(find.text('Sprint: '), findsOneWidget);
      expect(find.text('Role: '), findsOneWidget);
      expect(find.text('Department: '), findsOneWidget);
      expect(find.text('Team: '), findsOneWidget);
      expect(find.text('Priority: '), findsOneWidget);
      expect(find.text('Area: '), findsOneWidget);
    });

    testWidgets('Tab 2 (Backlog): removes View & duplicates, shows unified Search Bar upfront + More Filters', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(_FakeLookupBoardsWorkApiService()),
          ],
          child: const MaterialApp(
            home: WorkManagementScreen(initialTabIndex: 2),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // View and duplicate Work Type / Assigned To / Search in backlog removed
      expect(find.text('View: '), findsNothing);
      expect(find.text('Product & Work Backlog'), findsNothing);
      expect(find.text('Work Type: '), findsNothing);
      expect(find.text('Assigned To: '), findsNothing);
      expect(find.text('Search in backlog...'), findsNothing);

      // Single search bar upfront + Board + Types + More Filters
      expect(find.text('Search epics, stories, #ID...'), findsOneWidget);
      expect(find.text('Board: '), findsOneWidget);
      expect(find.text('Types: '), findsOneWidget);
      expect(find.text('More Filters'), findsOneWidget);

      // Extra filters hidden initially
      expect(find.text('Role: '), findsNothing);
      expect(find.text('Sprint: '), findsNothing);

      await tester.tap(find.text('More Filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Expanded filters are all unique
      expect(find.text('Types: '), findsOneWidget);
      expect(find.text('Sprint: '), findsOneWidget);
      expect(find.text('Assigned to: '), findsOneWidget);
      expect(find.text('Priority: '), findsOneWidget);
      expect(find.text('Role: '), findsOneWidget);
      expect(find.text('Department: '), findsOneWidget);
      expect(find.text('Team: '), findsOneWidget);
      expect(find.text('Area: '), findsOneWidget);
    });

    testWidgets('Tab 3 (Sprints - All Sprints & Capacity) & Tab 4 (Team): show Search upfront and More Filters toggle', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(_FakeLookupBoardsWorkApiService()),
          ],
          child: const MaterialApp(
            home: WorkManagementScreen(initialTabIndex: 3),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Sprints -> All Sprints (Grid)
      expect(find.text('Search sprints by name, goal, team...'), findsOneWidget);
      expect(find.text('More Filters'), findsOneWidget);
      expect(find.text('Team: '), findsNothing);

      await tester.tap(find.text('More Filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Board: '), findsOneWidget);
      expect(find.text('Team: '), findsOneWidget);

      // Switch to Tab 4 (Team)
      await tester.tap(find.text('Team'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Search teams by name, owner or department...'), findsOneWidget);
      expect(find.text('More Filters'), findsOneWidget);
      expect(find.text('Department: '), findsNothing);

      await tester.tap(find.text('More Filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Department: '), findsOneWidget);
      expect(find.text('Sort By: '), findsOneWidget);
    });

    testWidgets('CreateEditWorkItemDialog loads lookup-backed Work Board dropdown', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(_FakeLookupBoardsWorkApiService()),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: CreateEditWorkItemDialog(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Work Board (Lookup SSOT)'), findsOneWidget);
      expect(find.textContaining('Institute Work Board'), findsWidgets);
    });

    testWidgets('Academic Evaluation Specifications is hidden & excluded for all non-HOMEWORK/ASSIGNMENT types', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final fakeApi = _FakeLookupBoardsWorkApiService();
      const existingTaskWithAcademicCat = WorkItemModel(
        id: 'tk-3028-id',
        itemNumber: 'TK-3028',
        title: 'Task with Academic category',
        workType: 'TASK',
        status: 'NEW',
        priority: 'HIGH',
        category: 'Academic',
        countsTowardResult: true,
        maxMarks: 50.0,
        xpReward: 25,
        subjectName: 'English',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workApiServiceProvider.overrideWithValue(fakeApi),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: CreateEditWorkItemDialog(existingItem: existingTaskWithAcademicCat),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. TASK must NOT show Academic Evaluation Specifications even with category == 'Academic'
      expect(find.text('Academic Evaluation Specifications'), findsNothing);
      expect(find.text('Counts Toward Academic Results & Report Card'), findsNothing);

      // 2. Switch to HOMEWORK -> Academic Evaluation Specifications becomes visible
      await tester.tap(find.text('HOMEWORK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Academic Evaluation Specifications'), findsOneWidget);

      // 3. Switch to ASSIGNMENT -> stays visible
      await tester.tap(find.text('ASSIGNMENT'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Academic Evaluation Specifications'), findsOneWidget);

      // 4. Verify IMPROVEMENT & ISSUE are removed; switch to STORY / BUG / EPIC / TASK -> hidden
      expect(find.text('IMPROVEMENT'), findsNothing);
      expect(find.text('ISSUE'), findsNothing);
      for (final nonEvalType in ['STORY', 'BUG', 'EPIC', 'TASK']) {
        await tester.tap(find.text(nonEvalType));
        await tester.pump();
        expect(find.text('Academic Evaluation Specifications'), findsNothing);
      }

      // 5. Submitting TASK must NOT apply academic evaluation fields
      await tester.tap(find.text('Update Work Item'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fakeApi.lastUpdatedPayload, isNotNull);
      expect(fakeApi.lastUpdatedPayload!['work_type'], equals('TASK'));
      expect(fakeApi.lastUpdatedPayload!['counts_toward_result'], isFalse);
      expect(fakeApi.lastUpdatedPayload!['max_marks'], equals(0.0));
      expect(fakeApi.lastUpdatedPayload!['xp_reward'], equals(25));
      expect(fakeApi.lastUpdatedPayload!['subject_id'], isNull);
    });

    testWidgets('Dropdown "All" and null-value options are visible both closed and inside popup menus (light & dark)', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      for (final brightness in [Brightness.dark, Brightness.light]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Column(
                children: [
                  AppSearchableDropdown<String?>.fromMenuItems(
                    value: null,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem<String?>(value: null, child: Text('All')),
                      DropdownMenuItem<String?>(value: 'Academic Systems Team', child: Text('Academic Systems Team')),
                    ],
                    onChanged: (_) {},
                  ),
                  AppSearchableDropdownFormField<String?>.fromMenuItems(
                    value: null,
                    items: const [
                      DropdownMenuItem<String?>(value: null, child: Text('All')),
                      DropdownMenuItem<String?>(value: 'Team A', child: Text('Team A')),
                    ],
                    onChanged: (_) {},
                  ),
                  WorkSearchableDropdown(
                    label: 'Team',
                    value: 'All',
                    items: const ['All', 'Academic Systems Team'],
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        // All 3 closed dropdowns display 'All'
        expect(find.text('All'), findsNWidgets(3));

        // Open first AppSearchableDropdown<String?> and verify 'All' is visible in popup
        await tester.tap(find.byType(AppSearchableDropdown<String?>));
        await tester.pumpAndSettle();
        expect(find.text('All'), findsNWidgets(4)); // 3 closed + 1 inside opened menu
        expect(find.text('Academic Systems Team'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Open WorkSearchableDropdown and verify 'All' is visible in popup
        await tester.tap(find.byType(WorkSearchableDropdown));
        await tester.pumpAndSettle();
        expect(find.text('All'), findsNWidgets(4));
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }
    });
  });
}
