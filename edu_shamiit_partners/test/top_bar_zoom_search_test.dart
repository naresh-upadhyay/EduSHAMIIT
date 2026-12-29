import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/partner_search_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('UserAppearanceNotifier supports zoom 50%-150% (default 100%) and hideHorizontalScrollbar (default true) with logout reset', () async {
    final notifier = UserAppearanceNotifier();
    await notifier.initialize();
    expect(notifier.state.desktopZoomScale, 1.0);
    expect(notifier.state.hideHorizontalScrollbar, true);

    await notifier.setDesktopZoomScale(0.75);
    expect(notifier.state.desktopZoomScale, 0.75);

    await notifier.setDesktopZoomScale(1.25);
    expect(notifier.state.desktopZoomScale, 1.25);

    await notifier.setHideHorizontalScrollbar(false);
    expect(notifier.state.hideHorizontalScrollbar, false);

    await notifier.syncFromProfile({
      'preferred_theme': 'Dark',
      'preferred_zoom_scale': 0.85,
      'preferred_hide_horizontal_scrollbar': false,
    });
    expect(notifier.state.themeMode, 'Dark');
    expect(notifier.state.desktopZoomScale, 0.85);
    expect(notifier.state.hideHorizontalScrollbar, false);

    await notifier.resetSessionPreferences();
    expect(notifier.state.desktopZoomScale, 1.0);
    expect(notifier.state.hideHorizontalScrollbar, true);
  });

  testWidgets('TopBarDisplayMenuButton opens popover and updates zoom + scrollbar state', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? savedTheme;
    double? savedZoom;
    bool? savedHideHbar;

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: TopBarDisplayMenuButton(
                onSavePreferences: ({themeMode, zoomScale, hideHorizontalScrollbar}) async {
                  savedTheme = themeMode;
                  savedZoom = zoomScale;
                  savedHideHbar = hideHorizontalScrollbar;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.text('100%'));
    await tester.pumpAndSettle();

    expect(find.text('Display & Density Controls'), findsOneWidget);
    await tester.tap(find.text('75%'));
    await tester.pumpAndSettle();
    expect(savedZoom, 0.75);
    expect(container.read(userAppearanceProvider).desktopZoomScale, 0.75);

    final displaySwitch = tester.widget<Switch>(find.byType(Switch));
    expect(displaySwitch.activeThumbColor, Colors.white);
    expect(displaySwitch.activeTrackColor, isNotNull);
    expect(displaySwitch.activeTrackColor, isNot(Colors.white));

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(savedHideHbar, false);
    expect(container.read(userAppearanceProvider).hideHorizontalScrollbar, false);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(savedTheme, 'Dark');
  });

  testWidgets('GlobalSearchPaletteDialog filters partner catalog and executes quick commands', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? navigatedRoute;
    bool cmdTriggered = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog(
                context: ctx,
                builder: (_) => GlobalSearchPaletteDialog(
                  catalog: buildPartnerSearchCatalog(),
                  quickCommands: [
                    GlobalSearchEntry(
                      id: 'cmd_test',
                      title: 'Set Desktop Zoom to 75%',
                      breadcrumb: 'Command • Compact density',
                      route: '',
                      kind: 'Command',
                      category: 'Quick Actions',
                      icon: Icons.zoom_out_map_rounded,
                      onAction: () => cmdTriggered = true,
                    ),
                  ],
                  onNavigate: (r) => navigatedRoute = r,
                ),
              ),
              child: const Text('Open Search'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Search'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Custom Domains');
    await tester.pumpAndSettle();
    expect(find.text('Custom Domains'), findsWidgets);

    await tester.tap(find.text('Custom Domains').last);
    await tester.pumpAndSettle();
    expect(navigatedRoute, '/platform/domains');

    // Re-open and test command execution with >
    await tester.tap(find.text('Open Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '>Zoom');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set Desktop Zoom to 75%'));
    await tester.pumpAndSettle();
    expect(cmdTriggered, true);
  });

  testWidgets('HorizontalScrollbarPreferenceScope preserves scroll and TabBar stability', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final hideState = ValueNotifier<bool>(false);
    addTearDown(hideState.dispose);

    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: hideState,
        builder: (_, hidden, __) => HorizontalScrollbarPreferenceScope(
          hideHorizontalScrollbar: hidden,
          child: MaterialApp(
            scrollBehavior: const EduShamiitScrollBehavior(),
            home: DefaultTabController(
              length: 4,
              child: Scaffold(
                appBar: const TabBar(
                  isScrollable: true,
                  tabs: [
                    Tab(text: 'Overview'),
                    Tab(text: 'Preferences'),
                    Tab(text: 'Security'),
                    Tab(text: 'Logs'),
                  ],
                ),
                body: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: const SizedBox(width: 2400, height: 100, child: Text('Wide Content')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    hideState.value = true;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(EduShamiitScrollBehavior.showHorizontalScrollbar(tester.element(find.text('Wide Content'))), false);
  });

  testWidgets('CommonGrid supports Reset Filters button cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    bool resetCalled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommonGrid<Map<String, String>>(
            title: 'Test Grid',
            items: const [
              {'name': 'Alpha', 'status': 'ACTIVE'},
              {'name': 'Beta', 'status': 'TRIAL'},
            ],
            columns: [
              CommonGridColumn(
                label: 'Name',
                cellBuilder: (r) => Text(r['name']!),
                compare: (a, b) => a['name']!.compareTo(b['name']!),
              ),
            ],
            mobileCardBuilder: (_, r) => Text(r['name']!),
            hasActiveFilters: true,
            onResetFilters: () => resetCalled = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reset Filters'), findsOneWidget);
    await tester.tap(find.text('Reset Filters'));
    await tester.pumpAndSettle();
    expect(resetCalled, true);
  });

  testWidgets('TopHeaderGlobalSearchTrigger adapts smoothly across tight widths without overflow', (tester) async {
    for (final width in [80.0, 100.5, 150.0, 240.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: TopHeaderGlobalSearchTrigger(
                  onTap: () {},
                  placeholder: 'Search screens, institutes, domains, settings...',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Failed at width=$width');
    }
  });
}
