import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  group('EduSHAMIIT Horizontal Scrollbar & ScrollBehavior Tests', () {
    Widget buildTableHarness({bool wrapManualDesktopScrollbar = false}) {
      final horizCtrl = ScrollController();
      final tableChild = SingleChildScrollView(
        controller: horizCtrl,
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 1400),
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Staff Member')),
              DataColumn(label: Text('Department')),
              DataColumn(label: Text('Gross Salary')),
              DataColumn(label: Text('Deductions')),
              DataColumn(label: Text('Net Pay')),
              DataColumn(label: Text('Status')),
              DataColumn(label: Text('Actions')),
            ],
            rows: List.generate(
              5,
              (i) => DataRow(cells: [
                DataCell(Text('Staff Row $i')),
                const DataCell(Text('Engineering')),
                const DataCell(Text('₹ 75,000')),
                const DataCell(Text('- ₹ 10,000')),
                const DataCell(Text('₹ 65,000')),
                const DataCell(Text('Paid')),
                const DataCell(Text('Action')),
              ]),
            ),
          ),
        ),
      );

      return MaterialApp(
        scrollBehavior: const EduShamiitScrollBehavior(),
        theme: getStudentTheme(brightness: Brightness.dark),
        home: Scaffold(
          body: wrapManualDesktopScrollbar
              ? DesktopHorizontalScrollbar(
                  controller: horizCtrl,
                  trackVisibility: true,
                  child: tableChild,
                )
              : tableChild,
        ),
      );
    }

    testWidgets('EduShamiitScrollBehavior supports mouse and touch dragging', (tester) async {
      const behavior = EduShamiitScrollBehavior();
      expect(behavior.dragDevices.contains(PointerDeviceKind.mouse), isTrue);
      expect(behavior.dragDevices.contains(PointerDeviceKind.touch), isTrue);
      expect(behavior.dragDevices.contains(PointerDeviceKind.trackpad), isTrue);
    });

    testWidgets('Theme does not force global scrollbar visibility on touch devices', (tester) async {
      final lightTheme = getStudentTheme(brightness: Brightness.light);
      final darkTheme = getStudentTheme(brightness: Brightness.dark);
      final teacherLight = getTeacherTheme(brightness: Brightness.light);
      final teacherDark = getTeacherTheme(brightness: Brightness.dark);

      expect(lightTheme.scrollbarTheme.thumbVisibility?.resolve({}), isNull);
      expect(lightTheme.scrollbarTheme.trackVisibility?.resolve({}), isNull);
      expect(lightTheme.scrollbarTheme.interactive, isTrue);

      expect(darkTheme.scrollbarTheme.thumbVisibility?.resolve({}), isNull);
      expect(darkTheme.scrollbarTheme.trackVisibility?.resolve({}), isNull);
      expect(darkTheme.scrollbarTheme.interactive, isTrue);

      expect(teacherLight.scrollbarTheme.thumbVisibility?.resolve({}), isNull);
      expect(teacherDark.scrollbarTheme.thumbVisibility?.resolve({}), isNull);
    });

    testWidgets(
      'Desktop screen (>= 900px, Windows) builds visible horizontal scrollbar and supports mouse drag',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(buildTableHarness(wrapManualDesktopScrollbar: true));
        await tester.pumpAndSettle();

        final scrollbarFinder = find.byType(Scrollbar);
        expect(scrollbarFinder, findsWidgets);
        final scrollbar = tester.widget<Scrollbar>(scrollbarFinder.first);
        expect(scrollbar.thumbVisibility, isTrue);

        final initialOffset = tester.getTopLeft(find.text('Staff Row 0'));
        final gesture = await tester.startGesture(const Offset(400, 200), kind: PointerDeviceKind.mouse);
        await gesture.moveBy(const Offset(-200, 0));
        await tester.pumpAndSettle();
        await gesture.up();

        final scrolledOffset = tester.getTopLeft(find.text('Staff Row 0'));
        expect(scrolledOffset.dx, lessThan(initialOffset.dx));
      },
    );

    testWidgets(
      'Phone screen (Android 390x844) does NOT render horizontal scrollbar',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(buildTableHarness(wrapManualDesktopScrollbar: true));
        await tester.pumpAndSettle();

        expect(find.byType(Scrollbar), findsNothing);
      },
    );

    testWidgets(
      'Tablet screen (Android 1200x800) does NOT render horizontal scrollbar',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(buildTableHarness(wrapManualDesktopScrollbar: true));
        await tester.pumpAndSettle();

        expect(find.byType(Scrollbar), findsNothing);
      },
    );
  });
}
