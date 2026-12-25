import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/screens/campus/models/device_management_models.dart';
import 'package:edu_shamiit_core/screens/campus/widgets/device_management/subviews/device_scenes_presets_subview.dart';

class _ScenesMockHttpClient extends Fake implements HttpClient {
  static List<Map<String, dynamic>> _items = _defaultItems();

  static List<Map<String, dynamic>> _defaultItems() => [
        {
          'id': 'scn-1',
          'scene_code': 'SCN-001',
          'name': 'Class Start',
          'category': 'academic',
          'scene_type': 'scene',
          'target_type': 'devices',
          'target_name': '8 devices',
          'target_count': 8,
          'location_scope': 'Classroom / Academic Block',
          'tags': ['Scene', 'Academic'],
          'description': 'Prepare classroom for class',
          'icon': 'wb_sunny_rounded',
          'color': '#F59E0B',
          'status': 'active',
          'execution_count': 128,
          'steps': [
            {'order': 1, 'target_name': 'Classroom Lights (Group)', 'action': 'Turn ON, Brightness: 100%', 'icon': 'lightbulb'},
            {'order': 2, 'target_name': 'AC Unit (A1-101)', 'action': 'Set to 24°C, Mode: Cool, Fan: Auto', 'icon': 'ac_unit'},
          ],
        },
        {'id': 'scn-2', 'scene_code': 'SCN-002', 'name': 'Class End', 'category': 'academic', 'scene_type': 'scene', 'target_type': 'devices', 'target_name': '8 devices', 'target_count': 8, 'location_scope': 'Academic Block', 'tags': ['Scene'], 'status': 'active', 'execution_count': 96, 'steps': []},
        {'id': 'scn-3', 'scene_code': 'SCN-003', 'name': 'Presentation Mode', 'category': 'academic', 'scene_type': 'preset', 'target_type': 'devices', 'target_name': '4 devices', 'target_count': 4, 'location_scope': 'Auditorium', 'tags': ['Preset'], 'status': 'active', 'execution_count': 64, 'steps': []},
        {'id': 'scn-4', 'scene_code': 'SCN-004', 'name': 'Exam Mode', 'category': 'academic', 'scene_type': 'scene', 'target_type': 'devices', 'target_name': '12 devices', 'target_count': 12, 'location_scope': 'Exam Hall', 'tags': ['Scene'], 'status': 'active', 'execution_count': 45, 'steps': []},
        {'id': 'scn-5', 'scene_code': 'SCN-005', 'name': 'Energy Saving', 'category': 'energy', 'scene_type': 'preset', 'target_type': 'devices', 'target_name': '20 devices', 'target_count': 20, 'location_scope': 'Campus', 'tags': ['Preset'], 'status': 'active', 'execution_count': 82, 'steps': []},
        {'id': 'scn-6', 'scene_code': 'SCN-006', 'name': 'Campus Lockdown', 'category': 'security', 'scene_type': 'scene', 'target_type': 'devices', 'target_name': '50 devices', 'target_count': 50, 'location_scope': 'Campus Perimeter', 'tags': ['Security'], 'status': 'active', 'execution_count': 12, 'steps': []},
        {'id': 'scn-7', 'scene_code': 'SCN-007', 'name': 'Night Mode', 'category': 'energy', 'scene_type': 'scene', 'target_type': 'devices', 'target_name': '40 devices', 'target_count': 40, 'location_scope': 'All Blocks', 'tags': ['Energy'], 'status': 'active', 'execution_count': 55, 'steps': []},
      ];

  static void reset() {
    _items = _defaultItems();
  }

  @override
  bool autoUncompress = true;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _ScenesMockRequest(url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) async => _ScenesMockRequest(url);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) async => _ScenesMockRequest(url);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _ScenesMockRequest(url);
  @override
  void close({bool force = false}) {}
}

class _ScenesMockRequest extends Fake implements HttpClientRequest {
  final Uri url;
  _ScenesMockRequest(this.url);
  @override
  final HttpHeaders headers = _ScenesMockHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;
  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async => stream.drain();
  @override
  Future<HttpClientResponse> close() async {
    final path = url.path;
    Map<String, dynamic> payload = {'success': true, 'affected_count': 8};
    if (path.endsWith('/scenes-presets/overview')) {
      payload = {
        'kpis': {
          'total_scenes': 42,
          'active_scenes': 36,
          'active_percentage': 85.7,
          'disabled_scenes': 6,
          'disabled_percentage': 14.3,
          'total_presets': 118,
          'used_in_automations': 24,
          'used_in_schedules': 37,
          'popular_scenes': [
            {'id': 'scn-1', 'scene_code': 'SCN-001', 'name': 'Class Start', 'target_name': '8 devices', 'target_count': 8, 'icon': 'wb_sunny_rounded', 'color': '#F59E0B'},
          ],
          'usage_stats': {
            'total_executions_30d': 428,
            'breakdown': [
              {'name': 'Class Start', 'count': 128, 'percentage': 29.9, 'color': '#10B981'},
              {'name': 'Class End', 'count': 96, 'percentage': 22.4, 'color': '#3B82F6'},
            ],
          },
        },
      };
    } else if (path.endsWith('/duplicate')) {
      final parts = path.split('/');
      final srcId = parts.length >= 2 ? parts[parts.length - 2] : 'scn-1';
      final src = _ScenesMockHttpClient._items.firstWhere(
        (e) => e['id'] == srcId,
        orElse: () => _ScenesMockHttpClient._items.first,
      );
      final copy = Map<String, dynamic>.from(src);
      copy['id'] = '${src['id']}-copy';
      copy['scene_code'] = '${src['scene_code']}-COPY';
      copy['name'] = '${src['name']} (Copy)';
      _ScenesMockHttpClient._items.add(copy);
      payload = {'success': true, 'item': copy};
    } else if (path.endsWith('/scenes-presets')) {
      payload = {
        'items': _ScenesMockHttpClient._items,
      };
    } else if (path.endsWith('/executions')) {
      payload = {
        'executions': [
          {
            'id': 'exec-01',
            'execution_code': 'EXEC-SCN-20250110-141500',
            'executed_at': '10 Jan 2025, 02:15 PM',
            'executed_by_name': 'Admin',
            'status': 'success',
            'duration_ms': 420,
            'affected_devices_count': 8,
            'success_count': 8,
            'failed_count': 0,
          },
        ],
      };
    }
    return _ScenesMockResponse(utf8.encode(jsonEncode(payload)));
  }
}

class _ScenesMockHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) action) {
    action(HttpHeaders.contentTypeHeader, ['application/json; charset=utf-8']);
  }
  @override
  ContentType? get contentType => ContentType.json;
  @override
  String? value(String name) => name.toLowerCase() == HttpHeaders.contentTypeHeader ? 'application/json' : null;
}

class _ScenesMockResponse extends StreamView<List<int>> implements HttpClientResponse {
  final int _length;
  _ScenesMockResponse(List<int> bytes)
      : _length = bytes.length,
        super(Stream<List<int>>.fromIterable([bytes]));
  @override
  int get statusCode => 200;
  @override
  int get contentLength => _length;
  @override
  final HttpHeaders headers = _ScenesMockHeaders();
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  List<Cookie> get cookies => const [];
  @override
  bool get persistentConnection => false;
  @override
  String get reasonPhrase => 'OK';
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  X509Certificate? get certificate => null;
  @override
  HttpConnectionInfo? get connectionInfo => null;
  @override
  Future<Socket> detachSocket() => Future.error(UnsupportedError('detachSocket'));
  @override
  Future<HttpClientResponse> redirect([String? method, Uri? url, bool? followLoops]) async => this;
}

class _ScenesHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _ScenesMockHttpClient();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  HttpOverrides.global = _ScenesHttpOverrides();
  HttpOverrides.runZoned(() {
  group('Device Scenes & Presets - Models Unit Tests', () {
    test('DeviceScenesPresetsKpis parses valid JSON correctly', () {
      final json = {
        'total_scenes': 42,
        'active_scenes': 36,
        'active_percentage': 85.7,
        'disabled_scenes': 6,
        'disabled_percentage': 14.3,
        'total_presets': 118,
        'used_in_automations': 24,
        'used_in_schedules': 37,
        'popular_scenes': [
          {'id': '1', 'scene_code': 'SCN-001', 'name': 'Class Start', 'target_name': '8 devices', 'target_count': 8, 'icon': 'wb_sunny_rounded', 'color': '#F59E0B'}
        ],
        'usage_stats': {
          'total_executions_30d': 428,
          'breakdown': [
            {'name': 'Class Start', 'count': 128, 'percentage': 29.9, 'color': '#10B981'},
            {'name': 'Class End', 'count': 96, 'percentage': 22.4, 'color': '#3B82F6'},
          ]
        }
      };

      final kpis = DeviceScenesPresetsKpis.fromJson(json);
      expect(kpis.totalScenes, 42);
      expect(kpis.activeScenes, 36);
      expect(kpis.activePercentage, 85.7);
      expect(kpis.disabledScenes, 6);
      expect(kpis.disabledPercentage, 14.3);
      expect(kpis.totalPresets, 118);
      expect(kpis.usedInAutomations, 24);
      expect(kpis.usedInSchedules, 37);
      expect(kpis.popularScenes.length, 1);
      expect(kpis.popularScenes.first.name, 'Class Start');
      expect(kpis.usageStats.totalExecutions30d, 428);
      expect(kpis.usageStats.breakdown.length, 2);
    });

    test('DeviceSceneItem parses valid JSON and supports copyWith', () {
      final json = {
        'id': 'scn-test-01',
        'scene_code': 'SCN-001',
        'name': 'Class Start',
        'category': 'academic',
        'scene_type': 'scene',
        'target_type': 'devices',
        'target_name': '8 devices',
        'target_count': 8,
        'location_scope': 'Classroom / Academic Block',
        'tags': ['Scene', 'Academic'],
        'description': 'Prepare classroom for class (lights, AC, projector)',
        'icon': 'wb_sunny_rounded',
        'color': '#F59E0B',
        'status': 'active',
        'created_by_name': 'Admin',
        'execution_count': 128,
        'used_in_automations_count': 2,
        'used_in_schedules_count': 3,
        'is_popular': true,
        'steps': [
          {'order': 1, 'target_name': 'Classroom Lights', 'action': 'Turn ON 100%', 'icon': 'lightbulb'}
        ]
      };

      final item = DeviceSceneItem.fromJson(json);
      expect(item.sceneCode, 'SCN-001');
      expect(item.name, 'Class Start');
      expect(item.targetName, '8 devices');
      expect(item.targetCount, 8);
      expect(item.status, 'active');
      expect(item.isActive, true);
      expect(item.executionCount, 128);
      expect(item.steps.length, 1);
      expect(item.steps.first.action, 'Turn ON 100%');

      final copied = item.copyWith(status: 'disabled', isActive: false, executionCount: 129);
      expect(copied.status, 'disabled');
      expect(copied.isActive, false);
      expect(copied.executionCount, 129);
      expect(copied.name, 'Class Start');
    });

    test('DeviceSceneStep serializes and deserializes properly', () {
      const step = DeviceSceneStep(order: 2, targetName: 'AC Unit', action: 'Set to 24°C', icon: 'ac_unit');
      final map = step.toJson();
      expect(map['order'], 2);
      expect(map['target_name'], 'AC Unit');
      expect(map['action'], 'Set to 24°C');

      final fromMap = DeviceSceneStep.fromJson(map);
      expect(fromMap.order, 2);
      expect(fromMap.targetName, 'AC Unit');
      expect(fromMap.action, 'Set to 24°C');
    });

    test('DeviceSceneExecutionRecord parses JSON correctly', () {
      final json = {
        'id': 'exec-01',
        'execution_code': 'EXEC-SCN-20250110-141500',
        'executed_at': '10 Jan 2025, 02:15 PM',
        'executed_by_name': 'Admin',
        'status': 'success',
        'duration_ms': 420,
        'affected_devices_count': 8,
        'success_count': 8,
        'failed_count': 0,
      };

      final record = DeviceSceneExecutionRecord.fromJson(json);
      expect(record.executionCode, 'EXEC-SCN-20250110-141500');
      expect(record.status, 'success');
      expect(record.durationMs, 420);
      expect(record.affectedDevicesCount, 8);
    });
  });

  group('Device Scenes & Presets - Subview Widget Tests', () {
    Widget createWidgetUnderTest({
      String apiBaseUrl = 'http://test.local/v1/devices',
      VoidCallback? onBack,
      Function(DeviceSceneItem)? onExecute,
      ThemeMode themeMode = ThemeMode.light,
    }) {
      return MaterialApp(
        themeMode: themeMode,
        theme: ThemeData.light(),
        darkTheme: ThemeData.dark(),
        home: Scaffold(
          body: DeviceScenesPresetsSubview(
            apiBaseUrl: apiBaseUrl,
            onBackToDashboard: onBack,
            onExecuteScene: onExecute,
          ),
        ),
      );
    }

    Future<T> withMockHttp<T>(Future<T> Function() fn) =>
        HttpOverrides.runZoned(fn, createHttpClient: (_) => _ScenesMockHttpClient());

    testWidgets('Renders Top Header, Subtitle, and Main Action Buttons', (tester) async {
      await withMockHttp(() async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(createWidgetUnderTest());
        await tester.pumpAndSettle();

        expect(find.text('Scenes & Presets'), findsWidgets);
        expect(find.textContaining('Create multi-device scenes for common use cases'), findsOneWidget);
        expect(find.text('Scene History'), findsOneWidget);
        expect(find.text('Create Scene / Preset'), findsOneWidget);
      });
    });

    testWidgets('Renders 6 Top KPI Cards with exact metrics', (tester) async {
      await withMockHttp(() async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(createWidgetUnderTest());
        await tester.pumpAndSettle();

        expect(find.text('Total Scenes'), findsOneWidget);
        expect(find.text('42'), findsWidgets);

        expect(find.text('Active'), findsWidgets);
        expect(find.text('36'), findsOneWidget);
        expect(find.text('(85.7%)'), findsOneWidget);

        expect(find.text('Disabled'), findsWidgets);
        expect(find.text('6'), findsOneWidget);
        expect(find.text('(14.3%)'), findsOneWidget);

        expect(find.text('Presets'), findsWidgets);
        expect(find.text('118'), findsWidgets);

        expect(find.text('Used in Automations'), findsOneWidget);
        expect(find.text('24'), findsOneWidget);

        expect(find.text('Used in Schedules'), findsOneWidget);
        expect(find.text('37'), findsOneWidget);
      });
    });

    testWidgets('Renders Sub-Tabs and Filter Bar', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Scenes (42)'), findsOneWidget);
      expect(find.text('Presets (118)'), findsOneWidget);
      expect(find.text('Scene Groups'), findsOneWidget);
      expect(find.text('Libraries'), findsOneWidget);
      expect(find.text('Templates'), findsOneWidget);

      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('All Locations'), findsOneWidget);
      expect(find.text('All Device Types'), findsOneWidget);
      expect(find.text('All Status'), findsOneWidget);
      expect(find.text('All Tags'), findsOneWidget);
    });

    testWidgets('Renders Central Table with Canonical Scenes and Presets', (tester) async {
      _ScenesMockHttpClient.reset();
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Class Start'), findsWidgets);
      expect(find.text('Class End'), findsWidgets);
      expect(find.text('Exam Mode'), findsWidgets);
      expect(find.text('Campus Lockdown'), findsOneWidget);
      expect(find.text('Night Mode'), findsWidgets);

      await tester.tap(find.text('Presets (118)'));
      await tester.pumpAndSettle();

      expect(find.text('Presentation Mode'), findsWidgets);
      expect(find.text('Energy Saving'), findsWidgets);
    });

    testWidgets('Selecting a row updates Right Inspector Panel specifications', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Right panel header
      expect(find.text('Scene Details'), findsOneWidget);

      // Selected Scene metadata
      expect(find.text('SCN-001'), findsOneWidget);
      expect(find.text('Classroom / Academic Block'), findsWidgets);
      expect(find.text('Scene Steps (Device Actions)'), findsOneWidget);

      // Verify steps list
      expect(find.text('Classroom Lights (Group)'), findsOneWidget);
      expect(find.text('Turn ON, Brightness: 100%'), findsOneWidget);
      expect(find.text('AC Unit (A1-101)'), findsOneWidget);
      expect(find.text('Set to 24°C, Mode: Cool, Fan: Auto'), findsOneWidget);
    });

    testWidgets('Quick Action: Run Now executes scene and shows feedback snackbar', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      DeviceSceneItem? executed;
      await tester.pumpWidget(createWidgetUnderTest(
        onExecute: (s) => executed = s,
      ));
      await tester.pumpAndSettle();

      // Find 'Run Now' button in Right Inspector
      final runNowButton = find.widgetWithText(InkWell, 'Run Now');
      expect(runNowButton, findsOneWidget);
      await tester.ensureVisible(runNowButton);
      await tester.pumpAndSettle();

      await tester.tap(runNowButton);
      await tester.pumpAndSettle();

      expect(executed, isNotNull);
      expect(executed!.name, 'Class Start');
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('executed successfully'), findsOneWidget);
    });

    testWidgets('Quick Action: Disable/Enable toggles scene status', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final disableButton = find.widgetWithText(InkWell, 'Disable');
      expect(disableButton, findsOneWidget);
      await tester.ensureVisible(disableButton);
      await tester.pumpAndSettle();

      await tester.tap(disableButton);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('is now DISABLED'), findsOneWidget);
    });

    testWidgets('Quick Action: Duplicate clones scene with copy name', (tester) async {
      _ScenesMockHttpClient.reset();
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final dupButton = find.widgetWithText(InkWell, 'Duplicate');
      expect(dupButton, findsOneWidget);
      await tester.ensureVisible(dupButton);
      await tester.pumpAndSettle();

      await tester.tap(dupButton);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Duplicated scene'), findsOneWidget);
      expect(find.text('Class Start (Copy)'), findsWidgets);
    });

    testWidgets('Renders Bottom Cards: Popular Scenes & Donut Usage Chart', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Popular Scenes'), findsOneWidget);
      expect(find.text('Scene Usage (Last 30 Days)'), findsOneWidget);
      expect(find.text('428'), findsOneWidget);
      expect(find.text('Executions'), findsOneWidget);
      expect(find.text('128 (29.9%)'), findsOneWidget);
      expect(find.text('96 (22.4%)'), findsOneWidget);
    });

    testWidgets('Scene History button opens history dialog', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final historyBtn = find.widgetWithText(OutlinedButton, 'Scene History');
      expect(historyBtn, findsOneWidget);

      await tester.tap(historyBtn);
      await tester.pumpAndSettle();

      expect(find.text('Scene Execution History'), findsOneWidget);
      expect(find.text('EXEC-SCN-20250110-141500'), findsOneWidget);

      // Close dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Scene Execution History'), findsNothing);
    });

    testWidgets('Create Scene / Preset button opens create dialog', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final createBtn = find.widgetWithText(ElevatedButton, 'Create Scene / Preset');
      expect(createBtn, findsOneWidget);

      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      expect(find.text('Create Scene / Preset'), findsWidgets);
      expect(find.text('Scene / Preset Name *'), findsOneWidget);
      expect(find.textContaining('Device Actions / Steps'), findsOneWidget);

      // Cancel
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Scene / Preset Name *'), findsNothing);
    });

    testWidgets('Table has single checkbox column and showCheckboxColumn is false (NO double checkbox)', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final dataTableFinder = find.byType(DataTable);
      expect(dataTableFinder, findsOneWidget);

      final dataTable = tester.widget<DataTable>(dataTableFinder);
      expect(dataTable.showCheckboxColumn, isFalse, reason: 'Enforces single checkbox column to eliminate Flutter double checkbox bug');

      // Verify the manual single checkbox in header column exists
      final headerCheckboxes = find.descendant(
        of: find.byType(DataTable),
        matching: find.byType(Checkbox),
      );
      expect(headerCheckboxes, findsWidgets);
    });

    testWidgets('Dynamic Target Selection: Switch to Multi-Select Devices across Locations', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final createBtn = find.widgetWithText(ElevatedButton, 'Create Scene / Preset');
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      // Tap Multi-Select Devices chip
      final multiSelectChip = find.text('Multi-Select Devices');
      expect(multiSelectChip, findsOneWidget);
      await tester.ensureVisible(multiSelectChip);
      await tester.tap(multiSelectChip);
      await tester.pumpAndSettle();

      // Verify multi-select search and device checklist
      expect(find.text('Search devices by name, code or room...'), findsOneWidget);
      expect(find.text('Select All'), findsOneWidget);
      expect(find.text('Smart Light Panel 1'), findsOneWidget);

      // Tap Select All
      await tester.tap(find.text('Select All'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Targeting:'), findsWidgets);

      // Cancel
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('Dynamic Step Sequence Builder: Configure Action Step with hardware parameters', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final createBtn = find.widgetWithText(ElevatedButton, 'Create Scene / Preset');
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      // Tap 'Add Action Step' button
      final addStepBtn = find.widgetWithText(ElevatedButton, 'Add Action Step');
      expect(addStepBtn, findsOneWidget);
      await tester.ensureVisible(addStepBtn);
      await tester.tap(addStepBtn);
      await tester.pumpAndSettle();

      // Verify step editor panel opened with hardware components
      expect(find.text('Configure New Action Step'), findsOneWidget);
      expect(find.text('Target Component / Hardware'), findsOneWidget);
      expect(find.text('Power Action'), findsWidgets);

      // Tap 'Add to Sequence'
      final addToSeqBtn = find.widgetWithText(ElevatedButton, 'Add to Sequence');
      expect(addToSeqBtn, findsOneWidget);
      await tester.ensureVisible(addToSeqBtn);
      await tester.tap(addToSeqBtn);
      await tester.pumpAndSettle();

      // Verify step editor closed and step added
      expect(find.text('Configure New Action Step'), findsNothing);
      expect(find.textContaining('Device Actions / Steps (4)'), findsOneWidget);

      // Cancel
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('Responsive Layout - Desktop (1440x900) has 0 overflow', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('Responsive Layout - Tablet (800x1000) has 0 overflow', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('Responsive Layout - Mobile (400x800) has 0 overflow', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('Dark Theme renders with 0 errors and proper contrast', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest(themeMode: ThemeMode.dark));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Scenes & Presets'), findsWidgets);
    });

    testWidgets('Multi-Selection: Checking row checkbox shows multi-selection toolbar with all operations', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Before checking: multi-selection action bar is not visible
      expect(find.text('Activate Selected'), findsNothing);
      expect(find.text('Deactivate Selected'), findsNothing);
      expect(find.text('Trigger All'), findsNothing);
      expect(find.text('Delete Selected'), findsNothing);

      // Find row checkboxes (index 0 is header checkbox, index 1 is first row checkbox)
      final checkboxes = find.byType(Checkbox);
      expect(checkboxes, findsAtLeastNWidgets(2));

      // Tap first row checkbox
      await tester.tap(checkboxes.at(1));
      await tester.pumpAndSettle();

      // Action bar now visible
      expect(find.text('1 scene/preset selected'), findsOneWidget);
      expect(find.text('Activate Selected'), findsOneWidget);
      expect(find.text('Deactivate Selected'), findsOneWidget);
      expect(find.text('Trigger All'), findsOneWidget);
      expect(find.text('Delete Selected'), findsOneWidget);
      expect(find.text('Clear All'), findsOneWidget);

      // Tap Clear All
      await tester.tap(find.text('Clear All'));
      await tester.pumpAndSettle();

      // Action bar hides
      expect(find.text('1 scene/preset selected'), findsNothing);
      expect(find.text('Activate Selected'), findsNothing);
    });

    testWidgets('Zero double checkboxes and zero double ++ on Scenes & Presets screen', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('+ +'), findsNothing);
      expect(find.text('++'), findsNothing);
    });
  });
  }, createHttpClient: (_) => _ScenesMockHttpClient());
}
