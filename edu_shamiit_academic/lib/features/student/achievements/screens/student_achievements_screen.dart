import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class StudentAchievements extends ConsumerWidget {
  final int? initialTabIndex;
  final String? initialRecipientType;

  const StudentAchievements({
    super.key,
    this.initialTabIndex,
    this.initialRecipientType,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).userData;
    final tabParam = GoRouterState.of(context).uri.queryParameters['tab'];
    final resolvedTab = initialTabIndex ?? (tabParam != null ? parseXpTabIndex(tabParam) : 0);

    return LeaderboardXpScreen(
      initialTabIndex: resolvedTab,
      initialRecipientType: initialRecipientType ?? (resolvedTab == 0 ? 'ALL' : 'STUDENT'),
      currentUserId: user?['id']?.toString(),
      currentUserRole: user?['role']?.toString() ?? 'student',
      routeBasePath: '/student/achievements',
    );
  }
}
