import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/screens/leaderboard_xp/widgets/xp_goal_reward_dialogs.dart';
import 'package:edu_shamiit_core/screens/leaderboard_xp/widgets/xp_theme_and_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestXpNotifier extends LeaderboardXpNotifier {
  _TestXpNotifier(LeaderboardXpState initial) : super() {
    state = initial;
  }

  @override
  Future<void> initialize({int initialTab = 0, String? initialRecipient, String? userId}) async {
    state = state.copyWith(activeTab: initialTab, isLoadingOptions: false, isLoadingTab: false);
  }

  @override
  Future<void> loadCurrentTab({String? userId}) async {
    state = state.copyWith(isLoadingTab: false);
  }
}

XpFilterOptions _sampleOptions() {
  return XpFilterOptions.fromJson({
    'lookups': {
      'FINANCIAL_YEAR': [
        {'id': 'fy1', 'code': 'FY_2026_27', 'label': '2026-27'},
        {'id': 'fy2', 'code': 'FY_2025_26', 'label': '2025-26'},
      ],
      'XP_ACTIVITY_CATEGORY': [
        {'id': 'c1', 'code': 'ACADEMIC', 'label': 'Academic Excellence'},
      ],
      'GOAL_STATUS': [
        {'id': 'gs1', 'code': 'ON_TRACK', 'label': 'On Track'},
      ],
      'GOAL_CATEGORY': [
        {'id': 'gc1', 'code': 'ACADEMIC_EXCELLENCE', 'label': 'Academic Excellence'},
      ],
      'COMPETITION_CATEGORY': [
        {'id': 'cc1', 'code': 'STEM_TECH', 'label': 'STEM & Tech'},
      ],
      'COMPETITION_STATUS': [
        {'id': 'cs1', 'code': 'ACTIVE', 'label': 'Active'},
      ],
      'ACHIEVEMENT_CATEGORY': [
        {'id': 'ac1', 'code': 'ACADEMIC_HONORS', 'label': 'Academic Honors'},
      ],
      'REWARD_CATEGORY': [
        {'id': 'rc1', 'code': 'CERTIFICATES', 'label': 'Certificates'},
      ],
      'RECIPIENT_TYPE': [
        {'id': 'r1', 'code': 'STUDENT', 'label': 'Students'},
        {'id': 'r2', 'code': 'TEACHER', 'label': 'Teachers'},
      ],
      'RANKING_PERIOD': [
        {'id': 'p1', 'code': 'CURRENT_TERM', 'label': 'Current Term'},
      ],
    },
    'institutions': [
      {'id': 'inst-1', 'name': 'EduSHAMIIT Main Campus'},
    ],
    'classes': [
      {'id': 'cls-1', 'name': 'Grade 10'},
    ],
    'levels': [
      {'id': 'lvl-1', 'level_name': 'Silver', 'min_xp': 500},
    ],
    'roles': [
      'admin',
      {'name': 'teacher', 'display_name': 'Teacher'},
    ],
  });
}

LeaderboardXpState _seededState() {
  return LeaderboardXpState(
    activeTab: 0,
    recipientSubTab: 'ALL',
    options: _sampleOptions(),
    overviewData: {
      'kpis': {
        'total_xp_issued': 24500,
        'active_participants': 42,
        'total_participants': 50,
        'total_competitions': 5,
        'active_competitions': 3,
        'active_goals': 8,
        'achieved_goals': 2,
        'at_risk_goals': 1,
        'avg_goal_progress': 68,
        'achievements_unlocked': 19,
        'rewards_issued': 12,
        'xp_redeemed': 6400,
        'participation_rate': 84.0,
        'avg_engagement_score': 84.0,
      },
      'recipient_overview': {
        'students': {'total_count': 30, 'total_xp': 16000, 'avg_xp': 533},
        'teachers': {'total_count': 12, 'total_xp': 6500, 'avg_xp': 541},
        'non_teaching_staff': {'total_count': 8, 'total_xp': 2000, 'avg_xp': 250},
        'institutions': {'total_count': 2, 'total_xp': 24500, 'avg_xp': 12250},
      },
      'distributions': {
        'by_category': [{'category': 'ACADEMIC', 'total_xp': 12000}],
        'monthly_growth': [{'month_label': 'Nov', 'total_xp': 24500}],
        'by_department': [{'department': 'Science', 'total_xp': 9000}],
        'by_class': [{'class_name': 'Grade 10', 'total_xp': 11000}],
      },
      'top_performers': {
        'students': [{'id': 'u1', 'full_name': 'Aarav Sharma', 'class': 'Grade 10', 'total_xp': 1850}],
        'teachers': [],
        'staff': [],
        'institutions': [],
      },
      'active_competitions': [],
      'recent_goals': [{'id': 'g1', 'title': 'STEM Goal', 'progress_pct': 75}],
      'recent_activity': [],
    },
    leaderboardData: {
      'recipient_type': 'STUDENT',
      'total_records': 1,
      'items': [
        {
          'id': 'u1',
          'rank': 1,
          'full_name': 'Aarav Sharma',
          'role': 'student',
          'class': 'Grade 10',
          'level_name': 'Silver',
          'total_xp': 1850,
          'xp_7d': 320,
          'cat1_xp': 1200,
          'cat2_xp': 450,
          'cat3_xp': 200,
          'achievements_count': 4,
          'competitions_count': 2,
          'learning_streak': 7,
        },
      ],
    },
    competitionsData: {
      'stats': {'active_count': 1, 'total_participants': 20, 'total_xp_pool': 1000, 'completed_count': 0},
      'items': [
        {'id': 'c1', 'title': 'Math Bowl', 'description': 'Annual competition', 'status': 'ACTIVE', 'max_xp': 500, 'participants_count': 20, 'avg_progress': 60, 'is_joined': false},
      ],
    },
    goalsData: {
      'stats': {'total_goals': 1, 'active_okrs': 1, 'achieved_goals': 0, 'at_risk_goals': 0, 'avg_progress': 75, 'total_xp_pool': 300},
      'items': [
        {'id': 'g1', 'title': 'Term Goal', 'status_code': 'ON_TRACK', 'progress_pct': 75, 'xp_reward': 300, 'key_results': []},
      ],
    },
    achievementsData: {
      'stats': {'total_unlocked': 3, 'student_unlocked': 2, 'staff_unlocked': 1, 'active_types': 1, 'xp_from_achievements': 600},
      'catalog': [
        {'id': 'a1', 'name': 'Honor Star', 'criteria': '95% score', 'xp_reward': 200, 'rarity': 'rare', 'recipient_type': 'STUDENT', 'recipients_count': 3},
      ],
      'recent_unlocks': [],
      'categories': [{'category_code': 'ACADEMIC_HONORS', 'unlocked_count': 3}],
    },
    rewardsData: {
      'stats': {'total_issued': 2, 'student_rewards': 2, 'xp_converted': 1000, 'active_rewards': 1, 'pending_approvals': 0},
      'catalogue': [
        {'id': 'rw1', 'title': 'Book Voucher', 'description': 'Library voucher', 'xp_cost': 500, 'recipient_type_code': 'STUDENT', 'redeemed_count': 2},
      ],
      'recent_redemptions': [],
    },
    walletData: {'wallet': {'available_xp': 1850, 'lifetime_xp': 2350}},
    settingsData: {
      'settings': {'xp_enabled': true, 'leaderboard_enabled': true, 'tie_handling': 'COMPETITION_RANK'},
      'rules': [{'id': 'ru1', 'rule_code': 'ATT', 'activity_name': 'Daily Login', 'xp_amount': 10, 'is_active': true}],
      'levels': [
        {'id': 'l1', 'recipient_type_code': 'STUDENT', 'level_number': 1, 'level_name': 'Bronze', 'min_xp': 0, 'badge_icon': '🥉', 'badge_color': '#D97706'},
        {'id': 'l2', 'recipient_type_code': 'NON_TEACHING_STAFF', 'level_number': 4, 'level_name': 'Platinum', 'min_xp': 4500, 'badge_icon': '👑', 'badge_color': '#8B5CF6'},
      ],
    },
  );
}

void main() {
  test('parseXpTabIndex resolves slugs and indices safely', () {
    expect(parseXpTabIndex('overview'), 0);
    expect(parseXpTabIndex('leaderboard'), 1);
    expect(parseXpTabIndex('competitions'), 2);
    expect(parseXpTabIndex('goals'), 3);
    expect(parseXpTabIndex('achievements'), 4);
    expect(parseXpTabIndex('rewards'), 5);
    expect(parseXpTabIndex('analytics'), 6);
    expect(parseXpTabIndex('settings'), 7);
    expect(parseXpTabIndex('3'), 3);
    expect(parseXpTabIndex('99'), 7);
    expect(parseXpTabIndex(null), 0);
  });

  test('xpSafeEmoji repairs or falls back safely on mojibake strings', () {
    expect(xpSafeEmoji('🏆', '⭐'), '🏆');
    expect(xpSafeEmoji('ðŸ\u008F†', '🏆'), '🏆');
    expect(xpSafeEmoji('â­\u0090', '⭐'), '⭐');
    expect(xpSafeEmoji('', '🎯'), '🎯');
  });

  testWidgets('Premium modals and evidence uploader render cleanly in Dark theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton(
                      onPressed: () => showDialog(
                        context: ctx,
                        builder: (_) => XpPremiumDialog(
                          icon: Icons.upload_file_rounded,
                          title: 'Submit Competition Evidence',
                          subtitle: 'Test Competition',
                          body: XpEvidenceUploadField(onChanged: (_) {}),
                          actions: const [SizedBox(width: 80, height: 36)],
                        ),
                      ),
                      child: const Text('Open Evidence Modal'),
                    ),
                    ElevatedButton(
                      onPressed: () => showDialog(
                        context: ctx,
                        builder: (_) => CreateGoalDialog(
                          options: _sampleOptions(),
                          initialRecipientType: 'STUDENT',
                          onCreated: () {},
                        ),
                      ),
                      child: const Text('Open Goal Modal'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Evidence Modal'));
    await tester.pumpAndSettle();
    expect(find.text('Submit Competition Evidence'), findsOneWidget);
    expect(find.text('Upload Photo / Image'), findsOneWidget);
    expect(find.text('Upload Document / PDF'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Goal Modal'));
    await tester.pumpAndSettle();
    expect(find.text('Create Performance Goal / OKR'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
  });

  test('XpFilterOptions parses string and map roles safely', () {
    final opts = _sampleOptions();
    expect(opts.roles.length, 2);
    expect(opts.roles.first['name'], 'admin');
    expect(opts.roles.first['display_name'], 'Admin');
    expect(opts.lookup('RECIPIENT_TYPE').length, 2);
  });

  testWidgets('SettingsTab shows distinct level icons and allows selecting Recipient Group in Update XP Level', (tester) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final seeded = LeaderboardXpState(
      activeTab: 7,
      recipientSubTab: 'ALL',
      options: _sampleOptions(),
      settingsData: _seededState().settingsData,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [leaderboardXpProvider.overrideWith((_) => _TestXpNotifier(seeded))],
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: const LeaderboardXpScreen(
            initialTabIndex: 7,
            currentUserId: 'admin-1',
            currentUserRole: 'admin',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Tie Handling Rule:'), findsOneWidget);
    expect(find.text('🥉'), findsWidgets);
    expect(find.text('👑'), findsWidgets);

    await tester.ensureVisible(find.text('Add / Edit Level'));
    await tester.tap(find.text('Add / Edit Level'));
    await tester.pumpAndSettle();
    expect(find.text('Add XP Level'), findsOneWidget);
    expect(find.text('Students'), findsOneWidget);

    // Open Recipient Group dropdown and pick Teachers
    await tester.tap(find.text('Students').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Teachers').last);
    await tester.pumpAndSettle();
    expect(find.text('Teachers'), findsWidgets);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('Icon Library Picker, Clear Filters, and Grid Page Size controls work smoothly', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    String pickedIcon = '🏅';
    int currentPageSize = 10;
    int currentPage = 1;
    bool cleared = false;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setS) => Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 96,
                          child: XpIconPickerField(
                            value: pickedIcon,
                            onChanged: (v) => setS(() => pickedIcon = v),
                          ),
                        ),
                        const SizedBox(width: 12),
                        XpClearFiltersButton(
                          hasActiveFilters: !cleared,
                          onPressed: () => setS(() => cleared = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    XpGridPaginationBar(
                      page: currentPage,
                      pageSize: currentPageSize,
                      currentItemCount: 10,
                      totalRecords: 120,
                      onPageChanged: (p) => setS(() => currentPage = p),
                      onPageSizeChanged: (sz) => setS(() => currentPageSize = sz),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Showing 1 to 10 of 120 records'), findsOneWidget);
    expect(find.text('Records per page:'), findsOneWidget);
    expect(find.text('Clear Filters'), findsOneWidget);

    await tester.tap(find.byType(XpIconPickerField));
    await tester.pumpAndSettle();
    expect(find.textContaining('Choose Icon Library'), findsOneWidget);
    expect(find.text('🚀'), findsWidgets);
    await tester.tap(find.text('🚀').first);
    await tester.pumpAndSettle();
    expect(pickedIcon, '🚀');

    await tester.tap(find.text('Clear Filters'));
    await tester.pumpAndSettle();
    expect(cleared, isTrue);
  });

  final viewports = <String, Size>{
    'desktop': const Size(1440, 960),
    'tablet': const Size(768, 1024),
    'mobile': const Size(390, 844),
  };

  for (final brightness in [Brightness.light, Brightness.dark]) {
    for (final vp in viewports.entries) {
      testWidgets('LeaderboardXpScreen renders all 8 tabs cleanly in ${brightness.name} (${vp.key})', (tester) async {
        tester.view.physicalSize = vp.value;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [leaderboardXpProvider.overrideWith((_) => _TestXpNotifier(_seededState()))],
            child: MaterialApp(
              theme: ThemeData(brightness: brightness, useMaterial3: true),
              home: const LeaderboardXpScreen(
                initialTabIndex: 0,
                currentUserId: 'admin-1',
                currentUserRole: 'admin',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Performance & XP System'), findsOneWidget);
        expect(find.textContaining('2026-27'), findsWidgets);
        expect(find.textContaining('Academic Term'), findsNothing);
        for (final tab in ['Overview', 'Leaderboard', 'Competitions', 'Goals & OKRs', 'Achievements', 'Rewards', 'Analytics', 'Settings']) {
          expect(find.text(tab), findsOneWidget);
        }

        await tester.ensureVisible(find.text('Leaderboard'));
        await tester.tap(find.text('Leaderboard'));
        await tester.pumpAndSettle();
        expect(find.text('🥈 Silver'), findsOneWidget);

        await tester.ensureVisible(find.text('Competitions'));
        await tester.tap(find.text('Competitions'));
        await tester.pumpAndSettle();
        expect(find.text('Math Bowl'), findsWidgets);

        await tester.ensureVisible(find.text('Goals & OKRs'));
        await tester.tap(find.text('Goals & OKRs'));
        await tester.pumpAndSettle();
        expect(find.text('Term Goal'), findsWidgets);

        await tester.ensureVisible(find.text('Achievements'));
        await tester.tap(find.text('Achievements'));
        await tester.pumpAndSettle();
        expect(find.text('Honor Star'), findsWidgets);

        await tester.ensureVisible(find.text('Rewards'));
        await tester.tap(find.text('Rewards'));
        await tester.pumpAndSettle();
        expect(find.text('Book Voucher'), findsWidgets);

        await tester.ensureVisible(find.text('Analytics'));
        await tester.tap(find.text('Analytics'));
        await tester.pumpAndSettle();
        expect(find.text('Export PDF Report'), findsOneWidget);

        await tester.ensureVisible(find.text('Settings'));
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(find.text('Daily Login (ATT)'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}
