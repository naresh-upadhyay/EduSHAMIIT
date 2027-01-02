import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/institute_website/institute_section_renderer.dart';
import 'package:edu_shamiit_core/institute_website/institute_website_models.dart';
import 'package:edu_shamiit_core/models/document_model.dart';
import 'package:edu_shamiit_core/providers/documents_provider.dart';
import 'package:edu_shamiit_core/providers/system_config_provider.dart';
import 'package:edu_shamiit_core/providers/user_appearance_provider.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/dialogs/add_calendar_dialog.dart';
import 'package:edu_shamiit_core/screens/documents/widgets/folder_tree_panel.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/providers/work_management_provider.dart';
import 'package:edu_shamiit_core/screens/work_management/services/work_api_service.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';

class _RecordingDocumentsNotifier extends DocumentsNotifier {
  final List<Map<String, dynamic>> loadCalls = [];

  _RecordingDocumentsNotifier() : super(ApiService());

  @override
  Future<void> init() async {}

  @override
  Future<void> loadDocuments({
    int? page,
    int? pageSize,
    DocumentCategory? category,
    String? sortBy,
    String? sortOrder,
  }) async {
    loadCalls.add({
      'owner': state.selectedOwnerId,
      'type': state.selectedFileType,
      'dept': state.selectedDepartment,
      'search': state.searchQuery,
      'page': page ?? state.currentPage,
    });
    state = state.copyWith(
      isLoading: false,
      documents: const [],
      totalRecords: 0,
      totalPages: 1,
    );
  }
}

class _FakeBatchWorkApi extends WorkApiService {
  List<Map<String, dynamic>>? lastBatch;

  @override
  Future<bool> reorderBacklogBatch(List<Map<String, dynamic>> entries) async {
    lastBatch = entries;
    return true;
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
  }) async =>
      const {'epics': <BacklogEpicModel>[], 'items': <WorkItemModel>[]};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DateFormatter.configure(
      timezone: '(GMT +05:30) Asia/Kolkata',
      clearUserOverride: true,
    );
  });

  test('Bug 6: DocumentsNotifier.setOwnerFilter(null) resets All Authors and clearAllFilters resets all filters', () async {
    final notifier = _RecordingDocumentsNotifier();
    await notifier.setOwnerFilter('user-123');
    expect(notifier.state.selectedOwnerId, 'user-123');

    await notifier.setOwnerFilter(null);
    expect(notifier.state.selectedOwnerId, 'All');
    expect(notifier.loadCalls.last['owner'], 'All');

    await notifier.setFileTypeFilter('JPG');
    await notifier.setDepartmentFilter('Academics');
    await notifier.setOwnerFilter('user-999');
    await notifier.clearAllFilters();

    expect(notifier.state.selectedFileType, 'All');
    expect(notifier.state.selectedDepartment, 'All');
    expect(notifier.state.selectedOwnerId, 'All');
    expect(notifier.state.searchQuery, '');
  });

  test('Bug 2 & 4: WorkBacklogNotifier reorderItemsBatch sends ordered batch without clearing parent_id', () async {
    final fakeApi = _FakeBatchWorkApi();
    final testBacklogProvider =
        StateNotifierProvider<WorkBacklogNotifier, WorkBacklogState>(
      (ref) => WorkBacklogNotifier(ref, fakeApi),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(testBacklogProvider.notifier);
    final items = <WorkItemModel>[
      const WorkItemModel(id: 'id-b', itemNumber: 'EDU-2', title: 'Second First', workType: 'TASK', priority: 'MEDIUM', status: 'NEW'),
      const WorkItemModel(id: 'id-a', itemNumber: 'EDU-1', title: 'First Second', workType: 'TASK', priority: 'MEDIUM', status: 'NEW'),
    ];
    final ok = await notifier.reorderItemsBatch(items);
    expect(ok, isTrue);
    expect(fakeApi.lastBatch, isNotNull);
    expect(fakeApi.lastBatch![0]['item_id'], 'id-b');
    expect(fakeApi.lastBatch![1]['item_id'], 'id-a');
    expect(fakeApi.lastBatch![0].containsKey('new_parent_id'), isFalse);
  });

  testWidgets('Bug 7: Academics curriculum_framework preview renders programme names and boards instead of blank boxes', (tester) async {
    final bundle = InstituteWebsiteBundle.fromJson({
      'institute_name': 'Greenwood Public School',
      'theme': {'primary_color': '#1D63DC'},
      'feeds': {
        'programmes': [
          {
            'name': 'Pre-Primary Wing',
            'board': 'NEP 2020 Playway',
            'description': 'Joyful foundational discovery',
          },
          {
            'name': 'Senior Secondary Wing',
            'board': 'CBSE • Science & Commerce',
            'description': 'Board and competitive preparation',
          },
        ],
      },
    });
    const section = WebsitePageSection(
      id: 'sec-acad',
      sectionKey: 'acad-1',
      sectionType: 'curriculum_framework',
      title: 'Curriculum & Stages Overview',
      config: {
        'intro_title': 'Four progressive wings engineered for holistic growth',
        'intro_body': 'Aligned with NEP 2020 and CBSE mastery outcomes.',
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: InstituteSectionRenderer(
              bundle: bundle,
              sections: const [section],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Curriculum & Stages Overview'), findsOneWidget);
    expect(find.text('Pre-Primary Wing'), findsOneWidget);
    expect(find.text('Senior Secondary Wing'), findsOneWidget);
    expect(find.text('NEP 2020 Playway'), findsOneWidget);
  });

  testWidgets('Bug 9: AddCalendarDialog rejects duplicate calendar name inline', (tester) async {
    var savedCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AddCalendarDialog(
            existingNames: const ['Partner Operations Calendar'],
            onSave: (_, __, ___) {
              savedCount++;
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.enterText(find.byType(TextField).first, 'partner operations calendar');
    await tester.tap(find.text('Create Calendar'));
    await tester.pump();

    expect(savedCount, 0);
    expect(find.textContaining('already exists'), findsOneWidget);
  });

  test('Bug 10: DateFormatter parses GMT offsets and UserAppearanceNotifier.setTimezone locks override', () async {
    expect(
      DateFormatter.parseTimezoneOffset('(GMT +05:30) Asia/Kolkata'),
      const Duration(hours: 5, minutes: 30),
    );
    expect(
      DateFormatter.parseTimezoneOffset('(GMT +04:00) Asia/Dubai'),
      const Duration(hours: 4),
    );

    final appearance = UserAppearanceNotifier();
    await appearance.syncFromProfile({'id': 'u-tz-edu', 'timezone': '(GMT +05:30) Asia/Kolkata'});
    await appearance.setTimezone('(GMT +04:00) Asia/Dubai');
    expect(DateFormatter.hasUserTimezoneOverride, isTrue);
    expect(DateFormatter.timezoneOffset, const Duration(hours: 4));

    SystemConfig.fromJson({'default_timezone': '(GMT +05:30) Asia/Kolkata'});
    expect(DateFormatter.timezoneOffset, const Duration(hours: 4));

    // 10:00 UTC == 02:00 PM in Asia/Dubai (GMT +04:00)
    expect(
      DateFormatter.formatTime('2027-01-01T10:00:00Z'),
      '02:00 PM',
    );
  });

  testWidgets('FolderTreePanel displays direct documentCount instead of rolled-up totalTreeCount and protects non-empty parent folders', (tester) async {
    final folders = [
      const FolderModel(
        id: 'saksham',
        name: 'Saksham',
        documentCount: 3,
        totalTreeCount: 7,
        children: [
          FolderModel(
            id: '2.0',
            name: '2.0',
            documentCount: 1,
            totalTreeCount: 4,
            children: [
              FolderModel(
                id: '5.0',
                name: '5.0',
                documentCount: 0,
                totalTreeCount: 1,
                children: [
                  FolderModel(id: '6.0', name: '6.0', documentCount: 1, totalTreeCount: 1),
                ],
              ),
              FolderModel(id: '4.0', name: '4.0', documentCount: 2, totalTreeCount: 2),
            ],
          ),
        ],
      ),
      const FolderModel(id: 'empty-leaf', name: 'Truly Empty', documentCount: 0, totalTreeCount: 0),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            height: 700,
            child: FolderTreePanel(
              folders: folders,
              activeFolderId: 'saksham',
              totalDocuments: 19,
              stats: const DocumentStatsModel(totalDocuments: 19),
              onFolderSelected: (_) {},
              onNewFolder: () {},
              onDeleteFolder: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('3'), findsOneWidget);
    expect(find.text('7'), findsNothing);
    expect(find.text('4'), findsNothing);
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
  });
}
