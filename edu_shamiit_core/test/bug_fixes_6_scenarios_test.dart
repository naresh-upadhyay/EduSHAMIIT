import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/providers/messaging_provider.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import 'package:edu_shamiit_core/screens/live_classes/whiteboard/models/whiteboard_models.dart';
import 'package:edu_shamiit_core/screens/live_classes/whiteboard/providers/whiteboard_provider.dart';
import 'package:edu_shamiit_core/screens/live_classes/whiteboard/widgets/whiteboard_dialogs.dart';
import 'package:edu_shamiit_core/screens/live_classes/whiteboard/widgets/whiteboard_workspace.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_filter_helper.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/board/work_item_card.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/dialogs/create_edit_work_item_dialog.dart';
import 'package:edu_shamiit_core/services/api_service.dart';

class _FakeWbNotifier extends WhiteboardNotifier {
  _FakeWbNotifier(WhiteboardState initial) : super() {
    state = initial;
  }

  @override
  Future<void> initializeForSession(
    String? sessionId, {
    String? defaultTitle,
    String? defaultTemplate,
  }) async {}

  @override
  Future<void> initializeStandalone({
    String? defaultTitle,
    String? defaultTemplate = 'blank',
  }) async {}

  @override
  Future<List<Map<String, dynamic>>> fetchShareDirectoryClasses() async => [];

  @override
  Future<Map<String, dynamic>> fetchShareOrgMembers({
    String query = '',
    String? department,
    String? role,
    int limit = 150,
  }) async =>
      {'roles': [], 'departments': [], 'members': []};

  @override
  Future<List<Map<String, dynamic>>> searchShareUsers({
    String query = '',
    String roleFilter = 'all',
    int limit = 60,
  }) async =>
      [];

  @override
  Future<List<WhiteboardShareItem>> listBoardShares([String? whiteboardId]) async => [];
}

class _FakePermNotifier extends PermissionNotifier {
  _FakePermNotifier(PermissionState s) {
    state = s;
  }
  @override
  Future<void> loadMyPermissions({bool forceRefresh = false}) async {}
}

void main() {
  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  group('EduSHAMIIT Admin & Partner Apps 6-Bug Fixes Tests', () {
    testWidgets('WorkItemCard renders "No due date" instead of Dec 28 fallback', (tester) async {
      final noDateItem = WorkItemModel(
        id: '1',
        itemNumber: 'EDU-001',
        title: 'Task without date',
        description: '',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
        category: 'General',
        dueDate: null,
        dueDateFmt: null,
        isOverdue: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkItemCard(item: noDateItem, onTap: () {}),
          ),
        ),
      );
      expect(find.text('No due date'), findsOneWidget);
      expect(find.textContaining('Dec 28'), findsNothing);
    });

    test('WorkFilterHelper collects tags and matches filters accurately', () {
      const item = WorkItemModel(
        id: '1',
        itemNumber: 'EDU-1',
        title: 'Tagged',
        description: '',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
        category: 'General',
        labels: ['Exams', 'Physics'],
      );
      expect(WorkFilterHelper.collectTagOptions([item]), ['All', 'Exams', 'Physics']);
      expect(WorkFilterHelper.matchesTagFilter(item, 'physics'), isTrue);
    });

    testWidgets('CreateEditWorkItemDialog locks XP on Edit and lets user add Checklists', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const existing = WorkItemModel(
        id: 'item-1',
        itemNumber: 'EDU-10',
        title: 'Existing Task',
        description: 'Desc',
        workType: 'TASK',
        priority: 'MEDIUM',
        status: 'NEW',
        category: 'General',
        xpReward: 50,
      );

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: CreateEditWorkItemDialog(existingItem: existing),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Leaderboard XP Reward (Locked after creation)'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Add a checklist step...'), 'Review PR');
      await tester.ensureVisible(find.text('Add'));
      await tester.tap(find.text('Add'));
      await tester.pump();
      expect(find.text('Checklist Items (1)'), findsOneWidget);
    });

    testWidgets('Admin mode retains Class & Sections while Partner mode uses Role & Department', (tester) async {
      // Admin mode
      ApiService.isPlatformMode = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [whiteboardProvider.overrideWith((ref) => _FakeWbNotifier(const WhiteboardState()))],
          child: const MaterialApp(
            home: Scaffold(body: WhiteboardShareDialog(whiteboardId: 'wb-admin', boardTitle: 'Admin Board')),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Class & Sections'), findsOneWidget);

      // Partner mode
      ApiService.isPlatformMode = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [whiteboardProvider.overrideWith((ref) => _FakeWbNotifier(const WhiteboardState()))],
          child: const MaterialApp(
            home: Scaffold(body: WhiteboardShareDialog(whiteboardId: 'wb-partner', boardTitle: 'Partner Board')),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Role & Department'), findsOneWidget);
      expect(find.text('Class & Sections'), findsNothing);
    });

    testWidgets('WhiteboardWorkspace shows All Boards & respects RBAC share permission', (tester) async {
      ApiService.isPlatformMode = false;
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final wbState = WhiteboardState(
        isLoading: false,
        document: WhiteboardDocument(
          id: 'wb-1',
          title: 'Admin Shared Board',
          pages: const [
            WhiteboardPage(
              id: 'p-1',
              whiteboardId: 'wb-1',
              title: 'Page 1',
              pageOrder: 1,
            ),
          ],
          myPermission: const WhiteboardPermissionInfo(
            allowed: true,
            permission: 'OWNER',
            canManagePermissions: true,
            canShare: true,
          ),
        ),
        sessionBoards: const [
          {
            'id': 'wb-1',
            'title': 'Admin Shared Board',
            'visibility': 'shared',
            'is_owner': true,
            'is_shared': true,
            'can_share': true,
          },
        ],
      );

      // With live_classes.feature.whiteboard_share -> Share visible
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('with-share-perm'),
          overrides: [
            whiteboardProvider.overrideWith((ref) => _FakeWbNotifier(wbState)),
            permissionProvider.overrideWith((ref) => _FakePermNotifier(
                  const PermissionState(
                    isLoaded: true,
                    allowedKeys: {'live_classes.feature.whiteboard_share'},
                  ),
                )),
          ],
          child: const MaterialApp(
            home: Scaffold(body: WhiteboardWorkspace(isOfflineTab: true, isTabActive: true)),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('All Boards (1)'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);

      // Without permission -> Share hidden completely
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('without-share-perm'),
          overrides: [
            whiteboardProvider.overrideWith((ref) => _FakeWbNotifier(wbState)),
            permissionProvider.overrideWith((ref) => _FakePermNotifier(
                  const PermissionState(isLoaded: true, allowedKeys: {}),
                )),
          ],
          child: const MaterialApp(
            home: Scaffold(body: WhiteboardWorkspace(isOfflineTab: true, isTabActive: true)),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Share'), findsNothing);
    });

    test('Messaging replyToId field is intact for scroll target resolution', () {
      final reply = MessageItem.fromJson({
        'id': 'r1',
        'sender_id': 'u2',
        'content': 'Reply body',
        'reply_to_id': 'm1',
        'created_at': '2026-12-30T10:01:00Z',
      });
      expect(reply.replyToId, 'm1');
    });
  });
}
