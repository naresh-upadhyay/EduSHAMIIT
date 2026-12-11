import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/results_assessment/studio/studio_models.dart';
import 'package:edu_shamiit_core/screens/results_assessment/studio/studio_provider.dart';
import 'package:edu_shamiit_core/screens/results_assessment/studio/studio_shell.dart';
import 'package:edu_shamiit_core/screens/results_assessment/studio/widgets/studio_canvas_element.dart';
import 'package:edu_shamiit_core/screens/results_assessment/tabs/settings_tab.dart';
import 'package:edu_shamiit_core/screens/results_assessment/widgets/ra_shared_components.dart';

void main() {
  test('Component catalog instantiation produces valid geometry & bindings', () {
    final tableMeta = kStudioComponentCatalog.firstWhere((c) => c.type == 'subject_table');
    final inst = tableMeta.instantiate(x: 24, y: 280, zIndex: 4);
    expect(inst['type'], 'subject_table');
    expect(inst['props']['show_grace_if_given'], isTrue);
    expect(inst['data_binding']['field'], 'results.subjects');
  });

  test('StudioNotifier undo, redo, duplicate, align and multi-page mutations work cleanly', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(studioProvider.notifier);
    notifier.state = notifier.state.copyWith(
      activeTemplate: {
        'id': 'tpl-1',
        'template_name': 'CBSE Card',
        'lock_version': 1,
      },
      activeSchema: {
        'paper_size': 'A4',
        'orientation': 'Portrait',
        'width_px': 794.0,
        'height_px': 1123.0,
        'pages': [
          {'id': 'page_1', 'name': 'Page 1', 'components': <Map<String, dynamic>>[]},
        ],
      },
    );

    final headingMeta = kStudioComponentCatalog.firstWhere((c) => c.type == 'heading');
    notifier.addComponentFromMeta(headingMeta, x: 40, y: 40);
    expect(container.read(studioProvider).currentPageComponents.length, 1);

    notifier.duplicateSelectedComponents();
    expect(container.read(studioProvider).currentPageComponents.length, 2);

    notifier.undo();
    expect(container.read(studioProvider).currentPageComponents.length, 1);

    notifier.redo();
    expect(container.read(studioProvider).currentPageComponents.length, 2);

    notifier.addPage(duplicateCurrent: true);
    expect(container.read(studioProvider).activePages.length, 2);
  });

  testWidgets('Subject table canvas widget hides Grace column when student grace is 0', (tester) async {
    final tableMeta = kStudioComponentCatalog.firstWhere((c) => c.type == 'subject_table');
    final inst = tableMeta.instantiate();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 740,
            height: 280,
            child: StudioCanvasElementWidget(
              component: inst,
              resolvedFields: const {},
              detail: const {
                'institute': {'name': 'Demo Academy'},
                'result': {'total_max_marks': 100, 'total_obtained_marks': 90, 'grade': 'A2', 'cgpa': 9.0},
                'marksheet_matrix': {
                  'has_grace': false,
                  'rows': [
                    {'subject_name': 'Mathematics', 'raw_max': 100, 'raw_obtained': 90, 'grace_marks': 0, 'grade': 'A2', 'grade_point': 9.0},
                  ],
                },
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('Mathematics'), findsOneWidget);
    expect(find.text('Grace'), findsNothing);
  });

  testWidgets('Reports & Templates moved out of Settings to right side of Settings tab (index 8)', (tester) async {
    expect(kRaTabs.length, 9);
    expect(kRaTabs[7].label, 'Settings');
    expect(kRaTabs[8].label, 'Reports & Templates');

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: RaSettingsTab()))),
      ),
    );
    expect(find.text('Reports & Templates'), findsNothing);

    tester.view.physicalSize = const Size(1360, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ReportsTemplatesStudioShell()))),
      ),
    );
    await tester.pump();
    expect(find.text('Full Screen Studio'), findsOneWidget);
    expect(find.text('Reports & Templates'), findsWidgets);
  });

  testWidgets('StudioBuilderTab renders Wave Pro canvas without overflow or Credits column on K-12 preset', (tester) async {
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(studioProvider.notifier);
    final banner = kStudioComponentCatalog.firstWhere((c) => c.type == 'institution_banner').instantiate(x: 20, y: 16);
    banner['w'] = 754.0;
    banner['h'] = 142.0;
    banner['style'] = {'background_color': '#1D4ED8', 'accent_color': '#F59E0B', 'wave_banner': true, 'wave_style': 'modern_ribbon', 'border_radius': 8};
    final table = kStudioComponentCatalog.firstWhere((c) => c.type == 'subject_table').instantiate(x: 24, y: 300);
    table['w'] = 746.0;
    table['h'] = 306.0;

    notifier.state = notifier.state.copyWith(
      activeStudioTab: 1,
      activeTemplate: {
        'id': 'tpl-wave-1',
        'template_name': 'CBSE Term Report Card — Ocean Wave Pro',
        'document_category': 'ANNUAL_REPORT_CARD',
        'approval_status': 'APPROVED',
        'lock_version': 1,
      },
      activeSchema: {
        'paper_size': 'A4',
        'orientation': 'Portrait',
        'width_px': 794.0,
        'height_px': 1123.0,
        'pages': [
          {'id': 'page_1', 'name': 'Page 1 - Main Report Card', 'components': [banner, table]},
        ],
      },
      themes: [
        {'id': 'th-1', 'theme_name': 'Ocean Blue', 'theme_config': {'primary_color': '#1D4ED8', 'accent_color': '#F59E0B'}},
      ],
      previewSampleDetail: {
        'institute': {'name': 'Greenwood High Institute', 'board': 'CBSE'},
        'result': {'academic_year': '2026-27', 'total_max_marks': 100, 'total_obtained_marks': 92, 'grade': 'A1', 'cgpa': 10.0},
        'marksheet_matrix': {
          'has_grace': false,
          'rows': [{'subject_name': 'Mathematics', 'raw_max': 100, 'raw_obtained': 92, 'grace_marks': 0, 'grade': 'A1', 'grade_point': 10.0}],
        },
      },
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ReportsTemplatesStudioShell()))),
      ),
    );
    await tester.pump();

    expect(find.text('Fit to Width'), findsOneWidget);
    expect(find.text('Fit to Page'), findsOneWidget);
    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('Conditions'), findsOneWidget);
    expect(find.text('Advanced'), findsOneWidget);
    expect(find.text('Credits'), findsNothing);
  });

  testWidgets('StudioBuilderTab provides full component CRUD and dynamic type-specific Right Inspector', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(studioProvider.notifier);

    final heading = kStudioComponentCatalog.firstWhere((c) => c.type == 'heading').instantiate(x: 24, y: 20);
    final table = kStudioComponentCatalog.firstWhere((c) => c.type == 'subject_table').instantiate(x: 24, y: 80);
    final sig = kStudioComponentCatalog.firstWhere((c) => c.type == 'signature_block').instantiate(x: 24, y: 400);

    notifier.state = notifier.state.copyWith(
      activeStudioTab: 1,
      activeTemplate: {'id': 'tpl-dyn-1', 'template_name': 'Dynamic CRUD Test', 'lock_version': 1},
      activeSchema: {
        'paper_size': 'A4',
        'orientation': 'Portrait',
        'width_px': 794.0,
        'height_px': 1123.0,
        'pages': [
          {'id': 'page_1', 'name': 'Page 1', 'components': [heading, table, sig]},
        ],
      },
      previewSampleDetail: {
        'institute': {'name': 'Greenwood High', 'board': 'CBSE'},
        'result': {'academic_year': '2026-27', 'total_max_marks': 100, 'total_obtained_marks': 88, 'grade': 'A2', 'cgpa': 9.0},
        'marksheet_matrix': {
          'columns': [
            {'type_code': 'UNIT_TEST', 'label': 'Unit Test', 'weightage_pct': 20},
            {'type_code': 'ZERO_WT', 'label': 'Mock Practice', 'weightage_pct': 0},
          ],
          'rows': [
            {
              'subject_name': 'Science',
              'raw_max': 100,
              'raw_obtained': 88,
              'grace_marks': 0,
              'percentage': 88.0,
              'grade': 'A2',
              'grade_point': 9.0,
              'cells': {'UNIT_TEST': {'raw_obtained': 22, 'raw_max': 25}},
            },
          ],
        },
      },
    );

    // 1. Dynamic assessment column renders & 0% weightage column stays excluded
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ReportsTemplatesStudioShell()))),
      ),
    );
    await tester.pump();
    expect(find.text('Unit Test'), findsOneWidget);
    expect(find.text('Mock Practice'), findsNothing);

    // 2. Select Heading -> Inspector dynamically shows Heading Text editor & full CRUD toolbar
    notifier.selectComponent('${heading['id']}');
    await tester.pump();
    expect(find.text('Text & Heading Content'), findsOneWidget);
    expect(find.text('Heading Text'), findsWidgets);
    expect(find.text('Delete'), findsOneWidget);

    // 3. Select Subject Table -> Inspector dynamically switches to Dynamic Marks Matrix Config
    notifier.selectComponent('${table['id']}');
    await tester.pump();
    expect(find.text('Dynamic Marks Matrix Config'), findsOneWidget);
    expect(find.text('Include Dynamic Assessments (from Calculate)'), findsOneWidget);

    // 4. Select Signature Block -> Inspector dynamically switches to Authorized Signatures & Seal
    notifier.selectComponent('${sig['id']}');
    await tester.pump();
    expect(find.text('Authorized Signatures & Seal'), findsOneWidget);
    expect(find.text('Show Parent Signature Slot'), findsOneWidget);

    // 5. Full CRUD: Delete Heading cleanly via deleteComponentById (and lock + force delete works)
    notifier.updateComponent('${heading['id']}', (c) => c..['locked'] = true);
    notifier.deleteComponentById('${heading['id']}');
    await tester.pump();
    expect(container.read(studioProvider).currentPageComponents.length, 2);

    // Dispose container & advance clock so debounced autosave timer cleans up cleanly
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Keyboard Backspace/Delete/Arrows work ONLY when canvas has focus and NEVER delete/nudge while typing in Right Inspector', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(studioProvider.notifier);

    final heading = kStudioComponentCatalog.firstWhere((c) => c.type == 'heading').instantiate(x: 40, y: 40);
    final coSchol = kStudioComponentCatalog.firstWhere((c) => c.type == 'co_scholastic_table').instantiate(x: 24, y: 120);
    final decorBanner = kStudioComponentCatalog.firstWhere((c) => c.type == 'decorative_banner').instantiate(x: 20, y: 420);
    // Also verify compact custom height (72) renders without Flutter overflow!
    decorBanner['h'] = 72.0;

    notifier.state = notifier.state.copyWith(
      activeStudioTab: 1,
      activeTemplate: {'id': 'tpl-focus-1', 'template_name': 'Focus Isolation Template', 'lock_version': 1},
      activeSchema: {
        'paper_size': 'A4',
        'orientation': 'Portrait',
        'width_px': 794.0,
        'height_px': 1123.0,
        'pages': [
          {'id': 'page_1', 'name': 'Page 1', 'components': [heading, coSchol, decorBanner]},
        ],
      },
      previewSampleDetail: {
        'institute': {'name': 'Greenwood High Institute', 'board': 'CBSE'},
        'result': {'academic_year': '2026-27'},
        'marksheet_matrix': {'columns': [], 'rows': []},
      },
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ReportsTemplatesStudioShell()))),
      ),
    );
    await tester.pump();

    // 1. Select Heading and focus Right Inspector's "Heading Text" TextField
    notifier.selectComponent('${heading['id']}');
    await tester.pump();

    final headingField = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Heading Text');
    expect(headingField, findsOneWidget);
    await tester.tap(headingField);
    await tester.pump();

    final origX = (container.read(studioProvider).currentPageComponents.first['x'] as num).toDouble();

    // Press Backspace, Delete, Left & Right arrows while typing inside Right Inspector TextField
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    // Component MUST NOT be deleted or nudged!
    expect(container.read(studioProvider).currentPageComponents.length, 3);
    final afterX = (container.read(studioProvider).currentPageComponents.first['x'] as num).toDouble();
    expect(afterX, origX);

    // 2. Edit Co-Scholastic Trait Name directly in Right Inspector without triggering Backspace delete
    notifier.selectComponent('${coSchol['id']}');
    await tester.pump();
    final traitField = find.widgetWithText(TextFormField, 'Work Education');
    expect(traitField, findsOneWidget);
    await tester.enterText(traitField, 'Robotics & AI Lab');
    await tester.pump();
    final updatedTraits = container.read(studioProvider).primarySelectedComponent!['props']['traits'] as List;
    expect(updatedTraits.first['name'], 'Robotics & AI Lab');

    // 3. Now click the Heading component directly ON THE CANVAS so canvas holds focus
    final headingFinder = find.byWidgetPredicate((w) => w is StudioCanvasElementWidget && w.component['id'] == heading['id']);
    await tester.ensureVisible(headingFinder);
    await tester.tap(headingFinder);
    await tester.pump(const Duration(milliseconds: 350));

    // ArrowRight nudges X by +4px when canvas owns focus!
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final nudgedHeading = container.read(studioProvider).currentPageComponents.firstWhere((c) => c['id'] == heading['id']);
    expect((nudgedHeading['x'] as num).toDouble(), origX + 4.0);

    // Backspace deletes ONLY when canvas owns focus!
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(container.read(studioProvider).currentPageComponents.length, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
}
