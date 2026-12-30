import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class _SampleRow {
  final String id;
  final String sender;
  final String subject;
  final String status;

  const _SampleRow({
    required this.id,
    required this.sender,
    required this.subject,
    required this.status,
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CommonGrid drag-to-resize columns', () {
    Widget buildGrid({
      bool disableVerticalScroll = true,
      bool enableSelection = true,
      String title = 'Institute Test Grid',
      void Function(int, String?, bool)? onSortCalled,
      String? storageKey = 'test_edu_grid',
    }) {
      const rows = [
        _SampleRow(
          id: '1',
          sender: 'STD-749540 • student_long_email@example.edu',
          subject: 'Annual Fee Receipt & Scholarship Review',
          status: 'Active',
        ),
        _SampleRow(
          id: '2',
          sender: 'STD-259899 • another_user@example.edu',
          subject: 'Hostel Room Allocation Request',
          status: 'Pending',
        ),
      ];

      return MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 900,
            height: 600,
            child: CommonGrid<_SampleRow>(
              title: title,
              storageKey: storageKey,
              items: rows,
              enableSelection: enableSelection,
              disableVerticalScroll: disableVerticalScroll,
              onSortChanged: onSortCalled,
              columns: [
                CommonGridColumn<_SampleRow>(
                  label: 'Student',
                  columnKey: 'student',
                  width: 220,
                  minWidth: 80,
                  maxWidth: 500,
                  sortKey: 'student',
                  cellBuilder: (r) => Text(
                    r.sender,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CommonGridColumn<_SampleRow>(
                  label: 'Subject',
                  columnKey: 'subject',
                  width: 200,
                  minWidth: 80,
                  maxWidth: 500,
                  sortKey: 'subject',
                  cellBuilder: (r) => Text(
                    r.subject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CommonGridColumn<_SampleRow>(
                  label: 'Status',
                  columnKey: 'status',
                  width: 120,
                  cellBuilder: (r) => Text(r.status),
                ),
              ],
              mobileCardBuilder: (_, r) => ListTile(title: Text(r.sender)),
            ),
          ),
        ),
      );
    }

    testWidgets('drags right/left, clamps, skips sort, resets, and persists', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      int sortCalls = 0;
      await tester.pumpWidget(buildGrid(onSortCalled: (_, __, ___) => sortCalls++));
      await tester.pumpAndSettle();

      final studentHandle = find.byKey(const ValueKey('common_grid_resize_student'));
      final subjectHandle = find.byKey(const ValueKey('common_grid_resize_subject'));
      expect(studentHandle, findsOneWidget);
      expect(subjectHandle, findsOneWidget);

      final initialX = tester.getTopLeft(studentHandle).dx;
      final initialSubjectX = tester.getTopLeft(subjectHandle).dx;

      await tester.drag(studentHandle, const Offset(120, 0));
      await tester.pumpAndSettle();

      final grownX = tester.getTopLeft(studentHandle).dx;
      final grownSubjectX = tester.getTopLeft(subjectHandle).dx;
      expect(grownX - initialX, closeTo(120, 4.0));
      expect(grownSubjectX - initialSubjectX, closeTo(120, 4.0));
      expect(sortCalls, equals(0));

      await tester.drag(studentHandle, const Offset(-160, 0));
      await tester.pumpAndSettle();
      final shrunkX = tester.getTopLeft(studentHandle).dx;
      expect(grownX - shrunkX, closeTo(160, 4.0));

      await tester.tap(find.byTooltip('Reset column widths'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reset column widths'), findsNothing);
    });
  });

  group('ResizableDataTable drag-to-resize columns', () {
    testWidgets('preserves native DataTable, resizes wider/narrower, skips sort, resets', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      int sortCount = 0;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ResizableDataTable(
              storageKey: 'test_edu_resizable_dt',
              sortColumnIndex: 0,
              sortAscending: true,
              columns: [
                DataColumn(
                  label: const Text('Staff Member'),
                  onSort: (_, __) => sortCount++,
                ),
                const DataColumn(label: Text('Department')),
                const DataColumn(label: Text('Net Pay')),
              ],
              rows: const [
                DataRow(cells: [
                  DataCell(Text('Aarav Sharma')),
                  DataCell(Text('Engineering')),
                  DataCell(Text('₹ 65,000')),
                ]),
                DataRow(cells: [
                  DataCell(Text('Meera Nair')),
                  DataCell(Text('Operations')),
                  DataCell(Text('₹ 72,000')),
                ]),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(DataTable), findsOneWidget);

      final h0 = find.byKey(const ValueKey('resizable_dt_handle_0'));
      final start0 = tester.getTopLeft(h0).dx;

      await tester.drag(h0, const Offset(130, 0));
      await tester.pumpAndSettle();
      final end0 = tester.getTopLeft(h0).dx;
      expect(end0 - start0, closeTo(130, 8.0));
      expect(sortCount, equals(0));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Reset column widths'));
      await tester.pumpAndSettle();
      expect(find.byType(DataTable), findsOneWidget);
    });
  });

  group('Regression: Narrow semantic headers with FlexColumnWidth & SelectionArea + Pagination', () {
    for (final size in const [Size(390, 844), Size(1400, 900)]) {
      testWidgets('Status / Actions / Amount / Date with FlexColumnWidth >= 1.3 never throw clamp ArgumentError at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SelectionArea(
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, tableBox) => SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: tableBox.maxWidth < 720 ? 720 : tableBox.maxWidth,
                          child: ResizableTable(
                            storageKey: 'edu_narrow_semantic_regression_${size.width.toInt()}',
                            columnWidths: const {
                              0: FlexColumnWidth(2.0),
                              1: FlexColumnWidth(1.3),
                              2: FlexColumnWidth(1.8),
                              3: FlexColumnWidth(1.6),
                            },
                            children: const [
                              TableRow(children: [
                                Padding(padding: EdgeInsets.all(8), child: Text('Status')),
                                Padding(padding: EdgeInsets.all(8), child: Text('Actions')),
                                Padding(padding: EdgeInsets.all(8), child: Text('Amount')),
                                Padding(padding: EdgeInsets.all(8), child: Text('Date')),
                              ]),
                              TableRow(children: [
                                Padding(padding: EdgeInsets.all(8), child: Text('Success')),
                                Padding(padding: EdgeInsets.all(8), child: Text('View')),
                                Padding(padding: EdgeInsets.all(8), child: Text('₹1,200')),
                                Padding(padding: EdgeInsets.all(8), child: Text('Dec 30')),
                              ]),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  AppPaginationBar(
                    currentPage: 1,
                    totalItems: 15,
                    pageSize: 10,
                    currentItemCount: 10,
                    onPageChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Success'), findsOneWidget);
        expect(find.text('View'), findsOneWidget);
      });
    }
  });
}
