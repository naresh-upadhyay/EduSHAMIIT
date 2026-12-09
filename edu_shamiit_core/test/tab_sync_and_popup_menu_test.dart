import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/utils/tab_url_sync.dart';

void main() {
  group('Bi-directional Tab & Sidebar Sync Utility', () {
    test('normalizeTabRoutePath maps canonical and alias routes uniformly', () {
      expect(normalizeTabRoutePath('/classes?tab=2'), '/admin/classes');
      expect(normalizeTabRoutePath('/admin/classes/'), '/admin/classes');
      expect(normalizeTabRoutePath('/attendance?tab=6'), '/admin/attendance');
      expect(normalizeTabRoutePath('/notices?tab=1'), '/admin/announcements');
      expect(normalizeTabRoutePath('/admin/notices'), '/admin/announcements');
      expect(normalizeTabRoutePath('/admin/modules?tab=3'), '/platform/modules');
      expect(normalizeTabRoutePath('/platform/roles?tab=2'), '/platform/roles');
    });

    test('sidebar updateTabUrl <-> screen listenTabSyncForPath syncs both ways', () async {
      final receivedScreen = <int>[];
      final receivedSidebar = <TabSyncEvent>[];

      final subScreen = listenTabSyncForPath('/admin/classes', receivedScreen.add);
      final subSidebar = tabSyncStream.listen(receivedSidebar.add);

      // 1. Sidebar clicks Subjects (tab=2)
      updateTabUrl('/admin/classes', 2);
      // 2. Screen clicks Classes (tab=0) -> emits back to sidebar even if GoRouter stays stale
      updateTabUrl('/classes', 0);
      // 3. Sidebar clicks Classes again (tab=0) or Sections (tab=1)
      updateTabUrl('/admin/classes', 1);

      await Future<void>.delayed(Duration.zero);

      expect(receivedScreen, [2, 0, 1]);
      expect(getLastSyncedTab('/admin/classes'), 1);
      expect(receivedSidebar.map((e) => '${e.path}:${e.tabIndex}').toList(), [
        '/admin/classes:2',
        '/admin/classes:0',
        '/admin/classes:1',
      ]);

      // 4. Navigating to another route clears stale tab for previous module
      clearSyncedTabsExcept('/admin/dashboard');
      expect(getLastSyncedTab('/admin/classes'), isNull);

      await subScreen.cancel();
      await subSidebar.cancel();
    });

    test('listenTabSyncForPaths matches multi-portal routes cleanly', () async {
      final workTabs = <int>[];
      final sub = listenTabSyncForPaths(
        const ['/admin/work', '/platform/work', '/student/homework'],
        workTabs.add,
      );

      updateTabUrl('/work', 3);
      updateTabUrl('/platform/work', 2);
      updateTabUrl('/student/homework', 1);
      updateTabUrl('/admin/library', 1); // ignored

      await Future<void>.delayed(Duration.zero);

      expect(workTabs, [3, 2, 1]);
      await sub.cancel();
    });
  });

  group('3-Dots PopupMenuButton Width & Non-Distortion Tests', () {
    testWidgets('compact 28x28 PopupMenuButton trigger renders >=168px menu without single-line wrapping', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, size: 16),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(28, 28),
                      fixedSize: const Size(28, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    itemBuilder: (ctx) => const [
                      PopupMenuItem(value: 'VIEW', child: Text('View Full Details')),
                      PopupMenuItem(value: 'APPROVE', child: Text('Approve Leave')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      final menuItemBox = tester.renderObject<RenderBox>(find.text('View Full Details'));
      // Menu item must be wide enough for horizontal text (not 28px single-char column)
      expect(menuItemBox.size.width, greaterThanOrEqualTo(100.0));
      expect(menuItemBox.size.height, lessThan(40.0));
    });
  });
}
