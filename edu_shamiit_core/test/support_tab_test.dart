import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    ApiService.isPlatformMode = true;
    ApiService.platformUser = {
      'id': '00000000-0000-0000-0000-000000000001',
      'full_name': 'Platform Owner',
      'email': 'owner@shamiit.test',
    };
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  Widget buildSubject({double width = 1440, double height = 900}) {
    return ProviderScope(
      child: MaterialApp(
        home: SizedBox(
          width: width,
          height: height,
          child: const SupportTab(),
        ),
      ),
    );
  }

  testWidgets('SupportTab renders top-aligned without permanent side panel',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildSubject());
    await tester.pump(const Duration(milliseconds: 50));

    // Permanent empty right-hand pane copy must NOT be rendered
    expect(find.text('Select a ticket to view details'), findsNothing);

    // Header must be anchored near the top (NOT vertically centered)
    final titleRect = tester.getRect(find.text('IT Support Tickets'));
    expect(titleRect.top, lessThan(120),
        reason: 'Header should start near the top of the viewport');

    // All 7 KPI cards must be present
    for (final key in [
      'support_kpi_total',
      'support_kpi_open',
      'support_kpi_in_progress',
      'support_kpi_pending',
      'support_kpi_escalated',
      'support_kpi_resolved',
      'support_kpi_closed',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }

    // Drawer must start closed (off-screen to the right)
    final drawerRect =
        tester.getRect(find.byKey(const Key('support_slide_over_drawer')));
    expect(drawerRect.left, greaterThanOrEqualTo(1440),
        reason: 'Right-side drawer should be hidden until triggered');
  });

  testWidgets(
      'New Ticket opens slide-over drawer, validates blank subject, and closes cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildSubject());
    await tester.pump(const Duration(milliseconds: 50));

    // Open Create drawer
    await tester.tap(find.byKey(const Key('support_new_ticket_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final openDrawerRect =
        tester.getRect(find.byKey(const Key('support_slide_over_drawer')));
    expect(openDrawerRect.right, closeTo(1440, 2));
    expect(find.text('Create New Support Ticket'), findsOneWidget);

    // Submitting blank subject shows inline validation error
    await tester.tap(find.byKey(const Key('support_create_submit_btn')));
    await tester.pump();
    expect(find.text('Subject is required.'), findsOneWidget);

    // Close drawer via close button
    await tester.tap(find.byKey(const Key('support_drawer_close_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final closedDrawerRect =
        tester.getRect(find.byKey(const Key('support_slide_over_drawer')));
    expect(closedDrawerRect.left, greaterThanOrEqualTo(1440));
  });

  testWidgets('SupportTab fits cleanly on mobile viewport without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildSubject(width: 390, height: 844));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('IT Support Tickets'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
