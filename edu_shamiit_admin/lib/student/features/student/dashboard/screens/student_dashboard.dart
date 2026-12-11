import 'package:cached_network_image/cached_network_image.dart';
import 'package:edu_shamiit_admin/student/core/providers/student_providers.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StudentDashboard extends ConsumerStatefulWidget {
  const StudentDashboard({super.key});

  @override
  ConsumerState<StudentDashboard> createState() => _StudentDashboardState();
}

class _StudentDashboardState extends ConsumerState<StudentDashboard> {
  Map<String, dynamic>? _dashboardData;
  bool _isLoading = true;
  String? _error;
  RealtimeChannel? _notifChannel;

  // Verified routes existing in app_router.dart
  static const List<Map<String, dynamic>> _verifiedQuickAccess = [
    {'title': 'LMS', 'icon': Icons.school_rounded, 'route': '/student/lms', 'color': 0xFF10B981},
    {'title': 'Calendar', 'icon': Icons.calendar_month_rounded, 'route': '/student/calendar', 'color': 0xFF4F46E5},
    {'title': 'Results', 'icon': Icons.analytics_rounded, 'route': '/student/results', 'color': 0xFF8B5CF6},
    {'title': 'Work', 'icon': Icons.assignment_turned_in_rounded, 'route': '/student/work', 'color': 0xFFEC4899},
    {'title': 'Attendance', 'icon': Icons.fact_check_rounded, 'route': '/student/attendance', 'color': 0xFF2563EB},
    {'title': 'Exams', 'icon': Icons.edit_note_rounded, 'route': '/student/exams', 'color': 0xFF6366F1},
    {'title': 'Fees', 'icon': Icons.account_balance_wallet_rounded, 'route': '/student/fees', 'color': 0xFF059669},
    {'title': 'Notices', 'icon': Icons.campaign_rounded, 'route': '/student/notices', 'color': 0xFFF59E0B},
    {'title': 'Library', 'icon': Icons.local_library_rounded, 'route': '/student/library', 'color': 0xFF7C3AED},
    {'title': 'Transport', 'icon': Icons.directions_bus_rounded, 'route': '/student/transport', 'color': 0xFF0EA5E9},
    {'title': 'Leaderboard', 'icon': Icons.emoji_events_rounded, 'route': '/student/leaderboard', 'color': 0xFFF97316},
    {'title': 'Live Class', 'icon': Icons.videocam_rounded, 'route': '/student/live-classes', 'color': 0xFFEF4444},
    {'title': 'Leave', 'icon': Icons.beach_access_rounded, 'route': '/student/leave-application', 'color': 0xFF14B8A6},
    {'title': 'Messages', 'icon': Icons.chat_bubble_rounded, 'route': '/student/messaging', 'color': 0xFF3B82F6},
    {'title': 'AI Chat', 'icon': Icons.auto_awesome_rounded, 'route': '/student/ai-chat', 'color': 0xFF10B981},
    {'title': 'Documents', 'icon': Icons.folder_rounded, 'route': '/student/documents', 'color': 0xFF64748B},
    {'title': 'Profile', 'icon': Icons.person_rounded, 'route': '/student/profile', 'color': 0xFF6366F1},
  ];

  static const Set<String> _allowedRoutes = {
    '/student/lms',
    '/student/calendar',
    '/student/timetable',
    '/student/results',
    '/student/work',
    '/student/homework',
    '/student/attendance',
    '/student/exams',
    '/student/fees',
    '/student/notices',
    '/student/library',
    '/student/transport',
    '/student/leaderboard',
    '/student/achievements',
    '/student/live-classes',
    '/student/leave-application',
    '/student/messaging',
    '/student/ai-chat',
    '/student/documents',
    '/student/profile',
    '/student/notifications',
    '/student/alerts-notifications',
  };

  @override
  void initState() {
    super.initState();
    _loadDashboard();
    Future.microtask(() async {
      await ref.read(notificationsProvider.notifier).fetchNotifications();
      _setupRealtimeNotifications();
    });
  }

  void _setupRealtimeNotifications() {
    final currentUserId = ref.read(authProvider).userData?['id'] as String?;
    if (currentUserId == null) return;

    try {
      _notifChannel = Supabase.instance.client
          .channel('student_dash_notif_$currentUserId')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: currentUserId,
            ),
            callback: (payload) {
              if (!mounted) return;
              ref.read(notificationsProvider.notifier).forceRefresh();
            },
          )
          .subscribe();
    } catch (_) {
      // Supabase may be uninitialized in isolated widget tests.
    }
  }

  @override
  void dispose() {
    if (_notifChannel != null) {
      try {
        Supabase.instance.client.removeChannel(_notifChannel!);
      } catch (_) {}
    }
    super.dispose();
  }

  Future<void> _loadDashboard() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final response = await ApiService().get('/student/dashboard');
      final rawData = response.containsKey('data') ? response['data'] : response;
      if (!mounted) return;

      if (rawData is Map) {
        final data = Map<String, dynamic>.from(rawData);
        if (data['quick_access'] is List) {
          final filtered = (data['quick_access'] as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .where((m) => _allowedRoutes.contains(m['route']?.toString()))
              .toList();
          data['quick_access'] = filtered;
        }
        setState(() {
          _dashboardData = data;
          _isLoading = false;
        });
      } else {
        setState(() {
          _dashboardData = const {};
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  Color _cardBg(bool isDark) => isDark ? const Color(0xFF111827) : Colors.white;
  Color _canvasBg(bool isDark) =>
      isDark ? const Color(0xFF090D16) : const Color(0xFFF8FAFC);
  Color _borderCol(bool isDark) =>
      isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0);
  Color _txtPrimary(bool isDark) =>
      isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color _txtSecondary(bool isDark) =>
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  String _ordinalSuffix(int val) {
    if (val >= 11 && val <= 13) return 'th';
    switch (val % 10) {
      case 1:
        return 'st';
      case 2:
        return 'nd';
      case 3:
        return 'rd';
      default:
        return 'th';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 1080;
    final isCompact = width < 720;

    if (_isLoading && _dashboardData == null) {
      return Scaffold(
        backgroundColor: _canvasBg(isDark),
        body: const Center(
          child: CircularProgressIndicator(color: Color(0xFF4F46E5)),
        ),
      );
    }

    if (_error != null && _dashboardData == null) {
      return _buildErrorState(isDark);
    }

    final data = _dashboardData ?? const {};

    return Scaffold(
      backgroundColor: _canvasBg(isDark),
      body: RefreshIndicator(
        onRefresh: _loadDashboard,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(
            horizontal: isCompact ? 14 : 24,
            vertical: 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeroBanner(data, isDark, isDesktop, isCompact),
              const SizedBox(height: 18),
              _buildLiveInsightsBanner(data, isDark),
              const SizedBox(height: 18),
              _buildQuickAccessSection(data, isDark, isCompact),
              const SizedBox(height: 20),
              _buildMainWorkspaceGrid(data, isDark, isDesktop),
              const SizedBox(height: 36),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState(bool isDark) {
    return Scaffold(
      backgroundColor: _canvasBg(isDark),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardBg(isDark),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderCol(isDark)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  size: 40, color: Color(0xFFEF4444)),
              const SizedBox(height: 12),
              Text(
                'Unable to Load Dashboard',
                style: TextStyle(
                    fontFamily: AppFonts.heading,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _txtPrimary(isDark)),
              ),
              const SizedBox(height: 8),
              Text(_error ?? '',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: _txtSecondary(isDark))),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _loadDashboard,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 1. REAL HERO BANNER + 4 VERIFIED METRIC CARDS (NO FAKE 100% / RANK 1st)
  // ===========================================================================
  Widget _buildHeroBanner(Map<String, dynamic> data, bool isDark,
      bool isDesktop, bool isCompact) {
    final user = (data['user'] is Map)
        ? Map<String, dynamic>.from(data['user'])
        : const <String, dynamic>{};
    final stats = (data['stats'] is Map)
        ? Map<String, dynamic>.from(data['stats'])
        : const <String, dynamic>{};
    final notificationsState = ref.watch(notificationsProvider);
    final unread = notificationsState.unreadCount > 0
        ? notificationsState.unreadCount
        : (data['unread_notifications_count'] as num? ?? 0).toInt();

    final profileState = ref.watch(profileProvider);
    final fullName = profileState.profile?.name ??
        user['full_name']?.toString() ??
        'Student';
    final avatarUrl =
        profileState.profile?.avatarUrl ?? user['avatar_url']?.toString();
    final className = user['class']?.toString() ?? '';
    final sectionName = user['section']?.toString() ?? '';
    final rollNo = user['roll_no']?.toString() ?? '';
    final session = user['session']?.toString() ?? '';
    final streak = (user['learning_streak'] as num? ?? 0).toInt();

    final hasAtt = stats['has_attendance'] == true;
    final attPct = (stats['attendance_pct'] as num?)?.toDouble();
    final hasResults = stats['has_results'] == true;
    final avgScore = (stats['avg_score'] as num?)?.toDouble();
    final grade = stats['overall_grade']?.toString();
    final classRank = (stats['class_rank'] as num?)?.toInt();
    final xpPoints = (stats['xp_points'] as num? ?? 0).toInt();

    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good Morning'
        : (hour < 17 ? 'Good Afternoon' : 'Good Evening');

    final infoChips = [
      if (className.isNotEmpty) className,
      if (sectionName.isNotEmpty) 'Sec $sectionName',
      if (rollNo.isNotEmpty) 'Roll #$rollNo',
      if (session.isNotEmpty) 'AY $session',
    ];

    final metricCards = [
      _DashMetric(
        label: 'Attendance',
        value: hasAtt && attPct != null ? '${attPct.toStringAsFixed(1)}%' : '--',
        sub: hasAtt ? 'Live attendance ratio' : 'Not marked yet',
        icon: Icons.fact_check_rounded,
        color: const Color(0xFF10B981),
        route: '/student/attendance',
      ),
      _DashMetric(
        label: 'Academic Avg',
        value: hasResults && avgScore != null
            ? '${avgScore.toStringAsFixed(1)}%'
            : '--',
        sub: hasResults && grade != null
            ? 'Overall Grade $grade'
            : 'No graded scores yet',
        icon: Icons.analytics_rounded,
        color: const Color(0xFF60A5FA),
        route: '/student/results',
      ),
      _DashMetric(
        label: 'Class Standing',
        value: classRank != null ? '$classRank${_ordinalSuffix(classRank)}' : '--',
        sub: classRank != null ? 'Among classmates' : 'Unranked yet',
        icon: Icons.leaderboard_rounded,
        color: const Color(0xFFFBBF24),
        route: '/student/leaderboard',
      ),
      _DashMetric(
        label: 'XP Points',
        value: '$xpPoints',
        sub: '$streak day(s) active streak',
        icon: Icons.stars_rounded,
        color: const Color(0xFFA78BFA),
        route: '/student/leaderboard',
      ),
    ];

    return Container(
      padding: EdgeInsets.all(isCompact ? 18 : 24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E1B4B), const Color(0xFF0F172A)]
              : [
                  const Color(0xFF312E81),
                  const Color(0xFF4338CA),
                  const Color(0xFF2563EB)
                ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color:
                const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.25 : 0.22),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => context.go('/student/profile'),
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.3)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: avatarUrl != null && avatarUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: AppConfig.resolveUrl(avatarUrl),
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => Center(
                              child: Text(
                                fullName.isNotEmpty
                                    ? fullName[0].toUpperCase()
                                    : 'S',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 20),
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              fullName.isNotEmpty
                                  ? fullName[0].toUpperCase()
                                  : 'S',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 20),
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      greeting,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.78),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      fullName,
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: isCompact ? 19 : 23,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    if (infoChips.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          infoChips.join(' • '),
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.8),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _loadDashboard,
                tooltip: 'Refresh Dashboard',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11)),
                ),
                icon: _isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.refresh_rounded,
                        color: Colors.white, size: 20),
              ),
              const SizedBox(width: 8),
              Stack(
                children: [
                  IconButton(
                    onPressed: () => context.go('/student/alerts-notifications'),
                    tooltip: 'Alerts & Notifications',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11)),
                    ),
                    icon: const Icon(Icons.notifications_outlined,
                        color: Colors.white, size: 20),
                  ),
                  if (unread > 0)
                    Positioned(
                      right: 4,
                      top: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$unread',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, constraints) {
              final wMax = constraints.maxWidth;
              final cols = wMax >= 780 ? 4 : 2;
              final spacing = wMax < 380 ? 8.0 : 12.0;
              final w = (wMax - (spacing * (cols - 1))) / cols;
              final compactCard = w < 170;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: metricCards.map((m) {
                  return InkWell(
                    onTap: () => context.go(m.route),
                    borderRadius: BorderRadius.circular(13),
                    child: Container(
                      width: w,
                      padding: EdgeInsets.all(compactCard ? 10 : 14),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: EdgeInsets.all(compactCard ? 7 : 9),
                            decoration: BoxDecoration(
                              color: m.color.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              m.icon,
                              color: m.color,
                              size: compactCard ? 17 : 19,
                            ),
                          ),
                          SizedBox(width: compactCard ? 8 : 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    m.value,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontFamily: AppFonts.heading,
                                      fontSize: compactCard ? 18 : 20,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Text(
                                  m.label,
                                  style: TextStyle(
                                    fontSize: compactCard ? 11 : 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.9),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  m.sub,
                                  style: TextStyle(
                                    fontSize: compactCard ? 10 : 10.5,
                                    color:
                                        Colors.white.withValues(alpha: 0.68),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 2. REAL DATA-DRIVEN INSIGHTS & ACTION ALERTS
  // ===========================================================================
  Widget _buildLiveInsightsBanner(Map<String, dynamic> data, bool isDark) {
    final insights = (data['insights'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    if (insights.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        decoration: BoxDecoration(
          color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: const Color(0xFF10B981).withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Icon(Icons.verified_rounded,
                size: 19, color: Color(0xFF10B981)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'All caught up — no urgent pending exams, overdue fees, or attendance alerts.',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _txtPrimary(isDark)),
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth;
        final cols = availW >= 960 ? 3 : (availW >= 620 ? 2 : 1);
        final cardW = (availW - (12 * (cols - 1))) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: insights.map((ins) {
            final t = ins['type']?.toString().toUpperCase() ?? 'INFO';
            final col = t == 'URGENT'
                ? const Color(0xFF4F46E5)
                : (t == 'WARNING'
                    ? const Color(0xFFF59E0B)
                    : (t == 'SUCCESS'
                        ? const Color(0xFF10B981)
                        : const Color(0xFF2563EB)));
            final route = ins['route']?.toString();

            return SizedBox(
              width: cardW,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                decoration: BoxDecoration(
                  color: col.withValues(alpha: isDark ? 0.14 : 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: col.withValues(alpha: 0.28)),
                ),
                child: Row(
                  children: [
                    Icon(
                      t == 'WARNING'
                          ? Icons.warning_amber_rounded
                          : (t == 'SUCCESS'
                              ? Icons.trending_up_rounded
                              : Icons.bolt_rounded),
                      color: col,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ins['title']?.toString() ?? '',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _txtPrimary(isDark),
                            ),
                          ),
                          Text(
                            ins['message']?.toString() ?? '',
                            style: TextStyle(
                                fontSize: 11.5, color: _txtSecondary(isDark)),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (route != null && _allowedRoutes.contains(route))
                      TextButton(
                        onPressed: () => context.go(route),
                        child: Text(ins['cta']?.toString() ?? 'Open',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: col)),
                      ),
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  // ===========================================================================
  // 3. QUICK ACCESS (ONLY VERIFIED SYSTEM ROUTES — ZERO SETTINGS / 404 LINKS)
  // ===========================================================================
  Widget _buildQuickAccessSection(
      Map<String, dynamic> data, bool isDark, bool isCompact) {
    return Container(
      padding: EdgeInsets.all(isCompact ? 14 : 18),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Quick Access',
            style: TextStyle(
              fontFamily: AppFonts.heading,
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: _txtPrimary(isDark),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final availW = constraints.maxWidth;
              final cols = availW >= 960
                  ? 6
                  : (availW >= 680
                      ? 5
                      : (availW >= 480
                          ? 4
                          : (availW >= 300 ? 3 : 2)));
              const spacing = 10.0;
              final tileW = (availW - (spacing * (cols - 1))) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: _verifiedQuickAccess.map((item) {
                  final c = Color(item['color'] as int);
                  return InkWell(
                    onTap: () => context.go(item['route'] as String),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: tileW,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 12),
                      decoration: BoxDecoration(
                        color: _canvasBg(isDark),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _borderCol(isDark)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: c.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(item['icon'] as IconData,
                                size: 19, color: c),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            item['title'] as String,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: _txtPrimary(isDark),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 4. REAL LIVE FEED PANELS (EXAMS, WORK/HOMEWORK, CLASSES, NOTICES & FEES)
  // ===========================================================================
  Widget _buildMainWorkspaceGrid(
      Map<String, dynamic> data, bool isDark, bool isDesktop) {
    final examsCard = _buildUpcomingExamsCard(data, isDark);
    final workCard = _buildPendingWorkCard(data, isDark);
    final scheduleCard = _buildTodayScheduleCard(data, isDark);
    final noticesFeesCard = _buildNoticesAndFeesCard(data, isDark);

    if (isDesktop) {
      return Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: examsCard),
              const SizedBox(width: 18),
              Expanded(child: workCard),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: scheduleCard),
              const SizedBox(width: 18),
              Expanded(child: noticesFeesCard),
            ],
          ),
        ],
      );
    }

    return Column(
      children: [
        examsCard,
        const SizedBox(height: 16),
        workCard,
        const SizedBox(height: 16),
        scheduleCard,
        const SizedBox(height: 16),
        noticesFeesCard,
      ],
    );
  }

  Widget _buildUpcomingExamsCard(Map<String, dynamic> data, bool isDark) {
    final exams = (data['upcoming_exams'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return _sectionShell(
      title: 'Examinations & Open Tests',
      subtitle: 'Assigned scheduled & active exams',
      actionLabel: 'All Exams →',
      onAction: () => context.go('/student/exams'),
      isDark: isDark,
      child: exams.isEmpty
          ? _emptyPlaceholder(
              Icons.quiz_outlined, 'No ongoing or upcoming exams.', isDark)
          : Column(
              children: exams.map((ex) {
                final canTake = ex['can_take_exam'] == true;
                final col =
                    canTake ? const Color(0xFFF59E0B) : const Color(0xFF4F46E5);
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: _borderCol(isDark)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ex['title']?.toString() ?? 'Exam',
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: _txtPrimary(isDark)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${ex['subject'] ?? 'General'} • ${ex['formatted_date'] ?? '-'} • ${ex['duration_minutes'] ?? 60}m',
                              style: TextStyle(
                                  fontSize: 11.5, color: _txtSecondary(isDark)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (canTake)
                        FilledButton(
                          onPressed: () => context.go('/student/exams'),
                          style: FilledButton.styleFrom(
                            backgroundColor: col,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                          ),
                          child: const Text('Take Exam',
                              style: TextStyle(fontSize: 11.5)),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: col.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            ex['status']?.toString() ?? 'Scheduled',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: col),
                          ),
                        ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildPendingWorkCard(Map<String, dynamic> data, bool isDark) {
    final items = (data['pending_homework'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return _sectionShell(
      title: 'Pending Assignments & Homework',
      subtitle: 'Active tasks assigned to you or your class',
      actionLabel: 'Work Hub →',
      onAction: () => context.go('/student/work'),
      isDark: isDark,
      child: items.isEmpty
          ? _emptyPlaceholder(Icons.task_alt_rounded,
              'No pending work or homework right now.', isDark)
          : Column(
              children: items.map((hw) {
                final route = hw['route']?.toString() ?? '/student/work';
                return InkWell(
                  onTap: () => context.go(
                      _allowedRoutes.contains(route) ? route : '/student/work'),
                  borderRadius: BorderRadius.circular(11),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _canvasBg(isDark),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: _borderCol(isDark)),
                    ),
                    child: Row(
                      children: [
                        Text(hw['icon']?.toString() ?? '📝',
                            style: const TextStyle(fontSize: 20)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hw['title']?.toString() ?? 'Assignment',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: _txtPrimary(isDark)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${hw['subject'] ?? 'Subject'} • Due: ${hw['due_date'] ?? '-'}',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: _txtSecondary(isDark)),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            color: _txtSecondary(isDark)),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildTodayScheduleCard(Map<String, dynamic> data, bool isDark) {
    final schedule = (data['today_schedule'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return _sectionShell(
      title: "Today's Classes & Schedule",
      subtitle: 'Live timetable & academic calendar sessions',
      actionLabel: 'Calendar →',
      onAction: () => context.go('/student/calendar'),
      isDark: isDark,
      child: schedule.isEmpty
          ? _emptyPlaceholder(Icons.event_available_rounded,
              'No classes or calendar sessions scheduled for today.', isDark)
          : Column(
              children: schedule.map((item) {
                final isNow = item['is_now'] == true;
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: isNow
                          ? const Color(0xFF10B981).withValues(alpha: 0.45)
                          : _borderCol(isDark),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(item['icon']?.toString() ?? '📚',
                          style: const TextStyle(fontSize: 20)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item['subject']?.toString() ?? 'Class',
                              style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: _txtPrimary(isDark)),
                            ),
                            Text(
                              '${item['start_time']} - ${item['end_time']} • ${item['teacher']} • ${item['room']}',
                              style: TextStyle(
                                  fontSize: 11.5, color: _txtSecondary(isDark)),
                            ),
                          ],
                        ),
                      ),
                      if (isNow)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'NOW',
                            style: TextStyle(
                                color: Color(0xFF10B981),
                                fontSize: 10,
                                fontWeight: FontWeight.w800),
                          ),
                        ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildNoticesAndFeesCard(Map<String, dynamic> data, bool isDark) {
    final notices = (data['recent_notices'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final fee = (data['fee_summary'] is Map)
        ? Map<String, dynamic>.from(data['fee_summary'])
        : const <String, dynamic>{};
    final outAmt = (fee['outstanding_amount'] as num? ?? 0).toDouble();
    final overdueCnt = (fee['overdue_count'] as num? ?? 0).toInt();

    return _sectionShell(
      title: 'Notices & Fee Standing',
      subtitle: 'Recent institute circulars & fee balance summary',
      actionLabel: 'Notices →',
      onAction: () => context.go('/student/notices'),
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => context.go('/student/fees'),
            borderRadius: BorderRadius.circular(11),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: (outAmt > 0
                        ? (overdueCnt > 0
                            ? const Color(0xFFEF4444)
                            : const Color(0xFFF59E0B))
                        : const Color(0xFF10B981))
                    .withValues(alpha: isDark ? 0.15 : 0.08),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: (outAmt > 0
                          ? (overdueCnt > 0
                              ? const Color(0xFFEF4444)
                              : const Color(0xFFF59E0B))
                          : const Color(0xFF10B981))
                      .withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    outAmt > 0
                        ? Icons.account_balance_wallet_rounded
                        : Icons.check_circle_rounded,
                    color: outAmt > 0
                        ? (overdueCnt > 0
                            ? const Color(0xFFEF4444)
                            : const Color(0xFFF59E0B))
                        : const Color(0xFF10B981),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          outAmt > 0
                              ? 'Pending Fees: ₹${outAmt.toStringAsFixed(0)}'
                              : 'All Fees Cleared',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _txtPrimary(isDark)),
                        ),
                        Text(
                          outAmt > 0
                              ? (overdueCnt > 0
                                  ? '$overdueCnt overdue invoice(s) — tap to pay'
                                  : 'Tap to inspect invoices & receipts')
                              : 'Zero outstanding dues on your account',
                          style: TextStyle(
                              fontSize: 11.5, color: _txtSecondary(isDark)),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded,
                      color: _txtSecondary(isDark)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (notices.isEmpty)
            _emptyPlaceholder(Icons.campaign_outlined,
                'No recent published notices.', isDark)
          else
            Column(
              children: notices.map((n) {
                final isUrg = n['is_urgent'] == true;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _borderCol(isDark)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.campaign_rounded,
                        size: 17,
                        color: isUrg
                            ? const Color(0xFFEF4444)
                            : const Color(0xFF4F46E5),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              n['title']?.toString() ?? 'Notice',
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: _txtPrimary(isDark)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${n['category']} • ${n['published_at']}',
                              style: TextStyle(
                                  fontSize: 11, color: _txtSecondary(isDark)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _sectionShell({
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onAction,
    required bool isDark,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _txtPrimary(isDark),
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                          fontSize: 12, color: _txtSecondary(isDark)),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: onAction,
                child: Text(actionLabel, style: const TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _emptyPlaceholder(IconData icon, String msg, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 14),
      decoration: BoxDecoration(
        color: _canvasBg(isDark),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 22, color: _txtSecondary(isDark)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(msg,
                style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark))),
          ),
        ],
      ),
    );
  }
}

class _DashMetric {
  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;
  final String route;

  const _DashMetric({
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    required this.color,
    required this.route,
  });
}
