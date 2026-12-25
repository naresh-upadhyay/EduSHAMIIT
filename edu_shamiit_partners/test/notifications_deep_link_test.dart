import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Partner TopBarNotificationPopoverButton resolves /platform deep links', (tester) async {
    String? targetRoute;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TopBarNotificationPopoverButton(
              unreadCount: 1,
              portalPrefix: '/platform',
              alerts: const [
                TopBarAlertItem(
                  id: 'p1',
                  title: 'Ticket Escalated',
                  subtitle: 'Support ticket requires partner review',
                  severity: 'high',
                  isRead: false,
                  referenceType: 'it_support_ticket',
                  referenceId: 'tk-101',
                ),
              ],
              onAlertTap: (alert) {
                targetRoute = alert.resolvedRoute('/platform');
              },
              onOpenAll: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.notifications_active_rounded));
    await tester.pumpAndSettle();
    expect(find.text('/platform/tickets?ticket_id=tk-101'), findsOneWidget);
    await tester.tap(find.text('Ticket Escalated'));
    await tester.pumpAndSettle();
    expect(targetRoute, '/platform/tickets?ticket_id=tk-101');
  });

  test('Platform leave deep link targets HR attendance tab=2', () {
    expect(
      NotificationDeepLinkResolver.resolve(
        referenceType: 'leave_application',
        referenceId: 'lv-99',
        portalPrefix: '/platform',
      ),
      '/platform/hr/attendance?tab=2&leave_id=lv-99',
    );
  });
}
