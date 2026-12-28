import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

/// Public Campus Life -> Birthday Celebrations Screen (`/campus-life/birthday`).
/// Strictly enforces: NO future birthdays are ever fetched or shown publicly.
class InstituteBirthdayScreen extends ConsumerStatefulWidget {
  const InstituteBirthdayScreen({super.key});

  @override
  ConsumerState<InstituteBirthdayScreen> createState() => _InstituteBirthdayScreenState();
}

class _InstituteBirthdayScreenState extends ConsumerState<InstituteBirthdayScreen> {
  String _activeTab = 'today'; // today | month | gallery | wishes
  late int _calMonth;
  late int _calYear;
  bool _popupDismissed = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _calMonth = now.month;
    _calYear = now.year;
  }

  void _prevMonth() {
    setState(() {
      if (_calMonth == 1) {
        _calMonth = 12;
        _calYear--;
      } else {
        _calMonth--;
      }
    });
  }

  void _nextMonth() {
    final now = DateTime.now();
    // Strictly prevent navigating calendar into future months beyond current month/year
    if (_calYear > now.year || (_calYear == now.year && _calMonth >= now.month)) {
      return;
    }
    setState(() {
      if (_calMonth == 12) {
        _calMonth = 1;
        _calYear++;
      } else {
        _calMonth++;
      }
    });
  }

  Future<void> _openWishModal(
    BuildContext context, {
    String? studentProfileId,
    String? studentName,
    String defaultMsg = '',
  }) async {
    final nameCtrl = TextEditingController();
    final roleCtrl = TextEditingController(text: 'Parent / Student');
    final msgCtrl = TextEditingController(
      text: defaultMsg.isNotEmpty
          ? defaultMsg
          : 'Wishing you a very Happy Birthday filled with happiness, health and success!',
    );
    bool sending = false;

    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.cake_rounded, color: WebsiteColors.primaryBlue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  studentName != null && studentName.isNotEmpty
                      ? 'Send Birthday Wishes to $studentName'
                      : 'Send Group Birthday Wishes',
                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Your Name *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: roleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Role / Relationship (e.g. Parent, Classmate, Teacher)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: msgCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Birthday Wish *',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue),
              onPressed: sending
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty || msgCtrl.text.trim().isEmpty) return;
                      setS(() => sending = true);
                      try {
                        final host = TenantDomainService.instance.activeHost;
                        final campusId = ref.read(instituteCampusIdProvider);
                        await ApiService().post(
                          '/v1/public/birthdays/wishes${host.isNotEmpty ? '?host=${Uri.encodeComponent(host)}' : ''}',
                          {
                            if (studentProfileId != null) 'student_profile_id': studentProfileId,
                            if (campusId != null && campusId.isNotEmpty) 'campus_id': campusId,
                            'sender_name': nameCtrl.text.trim(),
                            'sender_role': roleCtrl.text.trim(),
                            'message': msgCtrl.text.trim(),
                          },
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        setS(() => sending = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('Could not send wish: $e'), backgroundColor: Colors.redAccent),
                          );
                        }
                      }
                    },
              icon: const Icon(Icons.send_rounded, size: 16),
              label: Text(sending ? 'Sending...' : 'Send Wish'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    roleCtrl.dispose();
    msgCtrl.dispose();

    if (sent == true && mounted) {
      ref.invalidate(institutePublicBirthdaysProvider);
      ScaffoldMessenger.of(this.context).showSnackBar(
        const SnackBar(
          content: Text('Birthday wish sent successfully!'),
          backgroundColor: WebsiteColors.emerald,
        ),
      );
    }
  }

  void _openStudentCelebrationModal(BuildContext context, Map<String, dynamic> student) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: WebsiteColors.amber.withValues(alpha: 0.45), width: 3),
                ),
                child: ClipOval(
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: WebsiteMediaImage(
                      url: '${student['photo_url'] ?? ''}',
                      placeholderIcon: Icons.person_rounded,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${student['full_name'] ?? 'Student'}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
              ),
              const SizedBox(height: 4),
              if ('${student['class_section'] ?? ''}'.isNotEmpty)
                Text(
                  '${student['class_section']}',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: WebsiteColors.textMuted),
                ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: WebsiteColors.softBlueBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cake_rounded, size: 15, color: Color(0xFFEC4899)),
                    const SizedBox(width: 6),
                    Text(
                      'Celebrating on ${student['birthday_label'] ?? 'Today'}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue),
            onPressed: () {
              Navigator.pop(ctx);
              _openWishModal(
                context,
                studentProfileId: '${student['id']}',
                studentName: '${student['full_name'] ?? ''}',
              );
            },
            icon: const Icon(Icons.card_giftcard_rounded, size: 16),
            label: const Text('Send Wishes'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asyncData = ref.watch(institutePublicBirthdaysProvider(PublicBirthdayQuery(month: _calMonth, year: _calYear)));
    final data = asyncData.valueOrNull ?? const {};
    final settings = (data['settings'] as Map?)?.cast<String, dynamic>() ?? const {};
    final todayBirthdays = (data['today_birthdays'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final monthBirthdays = (data['month_past_birthdays'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final calendarDays = (data['calendar_days'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final wishes = (data['wishes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final gallery = (data['gallery'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final monthLabel = '${data['month_label'] ?? ''}'.isNotEmpty ? '${data['month_label']}' : '$_calMonth/$_calYear';
    final wishesEnabled = settings['enable_wishes'] != false;
    final showSpotlight = !_popupDismissed && settings['auto_popup_today'] != false && todayBirthdays.isNotEmpty;

    return InstituteSubpageFrame(
      slug: 'campus-life/birthday',
      fallbackTitle: '${settings['banner_title'] ?? 'Birthday'}',
      fallbackSubtitle:
          '${settings['banner_subtitle'] ?? 'Celebrating the special day of our students. Wishing them a year filled with happiness, health and success.'}',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Campus Life', '/campus-life'),
        WebsiteBreadcrumbItem('Birthday'),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      child: Builder(
        builder: (context) {
          final availW = WebsiteAvailableWidth.of(context);
          final isDesktop = availW >= 880;
          final mainCol = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Navigation tabs matching mockup (strictly omitting any future birthdays tab)
              _buildTabs(),
              const SizedBox(height: 16),
              if (asyncData.isLoading && data.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_activeTab == 'today') ...[
                if (showSpotlight) ...[
                  _buildTodaySpotlightBanner(todayBirthdays, wishesEnabled),
                  const SizedBox(height: 16),
                ],
                _buildTodayBirthdaysCard(todayBirthdays, wishesEnabled, settings),
                const SizedBox(height: 18),
                _buildEarlierThisMonthCard(monthBirthdays),
              ] else if (_activeTab == 'month') ...[
                _buildEarlierThisMonthCard(monthBirthdays, expandedView: true),
              ] else if (_activeTab == 'gallery') ...[
                _buildGalleryCard(gallery),
              ] else ...[
                _buildWishesWallCard(wishes, wishesEnabled, todayBirthdays),
              ],
            ],
          );

          final sideCol = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCalendarCard(monthLabel, calendarDays),
              const SizedBox(height: 16),
              _buildQuickActionsCard(wishesEnabled),
            ],
          );

          if (isDesktop) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: mainCol),
                const SizedBox(width: 24),
                SizedBox(width: 310, child: sideCol),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              mainCol,
              const SizedBox(height: 22),
              sideCol,
            ],
          );
        },
      ),
    );
  }

  Widget _buildTabs() {
    const tabs = [
      ('today', "Today's Birthdays", Icons.cake_rounded),
      ('month', 'This Month', Icons.calendar_month_rounded),
      ('gallery', 'Birthday Gallery', Icons.photo_library_outlined),
      ('wishes', 'Birthday Wishes', Icons.favorite_border_rounded),
    ];
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: tabs.map((t) {
          final active = _activeTab == t.$1;
          return InkWell(
            onTap: () => setState(() => _activeTab = t.$1),
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              decoration: BoxDecoration(
                color: active ? WebsiteColors.primaryBlue : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(t.$3, size: 17, color: active ? Colors.white : WebsiteColors.navyDark),
                  const SizedBox(width: 8),
                  Text(
                    t.$2,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: active ? Colors.white : WebsiteColors.navyDark,
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildTodaySpotlightBanner(List<Map<String, dynamic>> todayBirthdays, bool wishesEnabled) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFEFF6FF), Color(0xFFFEF3C7)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            child: const Icon(Icons.celebration_rounded, color: Color(0xFFEC4899), size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Happy Birthday Today! (${todayBirthdays.length} ${todayBirthdays.length == 1 ? 'Student' : 'Students'})',
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
                const SizedBox(height: 2),
                Text(
                  'Auto-celebrating ${todayBirthdays.map((e) => e['full_name']).take(4).join(', ')}${todayBirthdays.length > 4 ? ' & more' : ''}.',
                  style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted),
                ),
              ],
            ),
          ),
          if (wishesEnabled)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue),
              onPressed: () => _openWishModal(context),
              icon: const Icon(Icons.mail_outline_rounded, size: 15),
              label: const Text('Wish All'),
            ),
          IconButton(
            onPressed: () => setState(() => _popupDismissed = true),
            icon: const Icon(Icons.close_rounded, size: 18, color: WebsiteColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildTodayBirthdaysCard(
    List<Map<String, dynamic>> list,
    bool wishesEnabled,
    Map<String, dynamic> settings,
  ) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.cake_rounded, color: WebsiteColors.primaryBlue, size: 22),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  "Today's Birthdays (${list.length})",
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
              ),
              if (wishesEnabled)
                OutlinedButton.icon(
                  onPressed: () => _openWishModal(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: WebsiteColors.navyDark,
                    side: const BorderSide(color: WebsiteColors.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                  icon: const Icon(Icons.mail_outline_rounded, size: 16, color: WebsiteColors.primaryBlue),
                  label: const Text('Send Group Wishes', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (list.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
              decoration: BoxDecoration(
                color: WebsiteColors.pageBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: WebsiteColors.border),
              ),
              child: const Column(
                children: [
                  Icon(Icons.cake_outlined, size: 36, color: WebsiteColors.primaryBlue),
                  SizedBox(height: 10),
                  Text(
                    'No Student Birthdays Today',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Student birthdays automatically appear here on their birthday. Future birthdays are kept private.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted),
                  ),
                ],
              ),
            )
          else
            WebsiteResponsiveGrid(
              itemCount: list.length,
              desktopCols: 5,
              tabletCols: 3,
              mobileCols: 1,
              desktopBreakpoint: 720,
              tabletBreakpoint: 430,
              spacing: 12,
              runSpacing: 12,
              itemBuilder: (_, idx) {
                final s = list[idx];
                return Container(
                  padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: WebsiteColors.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: WebsiteColors.softBlueBg, width: 3),
                            ),
                            child: ClipOval(
                              child: SizedBox(
                                width: 82,
                                height: 82,
                                child: WebsiteMediaImage(
                                  url: '${s['photo_url'] ?? ''}',
                                  placeholderIcon: Icons.person_rounded,
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                border: Border.all(color: const Color(0xFFFDE68A)),
                                boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                              ),
                              child: const Icon(Icons.cake_rounded, size: 15, color: Color(0xFFEC4899)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '${s['full_name'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${s['class_section'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted),
                      ),
                      const SizedBox(height: 10),
                      if (wishesEnabled)
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => _openWishModal(
                              context,
                              studentProfileId: '${s['id']}',
                              studentName: '${s['full_name'] ?? ''}',
                              defaultMsg: '${settings['wish_default_message'] ?? ''}',
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              side: const BorderSide(color: WebsiteColors.border),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.card_giftcard_rounded, size: 14, color: WebsiteColors.primaryBlue),
                            label: const Text('Send Wishes', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                          ),
                        ),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => _openStudentCelebrationModal(context, s),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            side: const BorderSide(color: WebsiteColors.border),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.badge_outlined, size: 14, color: WebsiteColors.primaryBlue),
                          label: const Text('View Profile', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildEarlierThisMonthCard(List<Map<String, dynamic>> list, {bool expandedView = false}) {
    final displayed = expandedView ? list : list.take(6).toList();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.event_available_rounded, color: WebsiteColors.primaryBlue, size: 20),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Celebrated This Month (${list.length})',
                  style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
              ),
              if (!expandedView && list.length > 6)
                TextButton(
                  onPressed: () => setState(() => _activeTab = 'month'),
                  child: const Text('View All →', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (displayed.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text(
                'No celebrated birthdays recorded so far this month.',
                style: TextStyle(fontSize: 13, color: WebsiteColors.textMuted),
              ),
            )
          else
            WebsiteResponsiveGrid(
              itemCount: displayed.length,
              desktopCols: 6,
              tabletCols: 3,
              mobileCols: 2,
              desktopBreakpoint: 700,
              tabletBreakpoint: 420,
              spacing: 10,
              runSpacing: 10,
              itemBuilder: (_, idx) {
                final s = displayed[idx];
                final isToday = s['is_today'] == true;
                return InkWell(
                  onTap: () => _openStudentCelebrationModal(context, s),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: WebsiteColors.border),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipOval(
                          child: SizedBox(
                            width: 56,
                            height: 56,
                            child: WebsiteMediaImage(
                              url: '${s['photo_url'] ?? ''}',
                              placeholderIcon: Icons.person_rounded,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: isToday ? WebsiteColors.primaryBlue : const Color(0xFFDBEAFE),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${s['birthday_label'] ?? ''}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: isToday ? Colors.white : WebsiteColors.navyDark,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${s['full_name'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                        ),
                        Text(
                          '${s['class_section'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildGalleryCard(List<Map<String, dynamic>> gallery) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.photo_library_rounded, color: WebsiteColors.primaryBlue, size: 20),
              SizedBox(width: 8),
              Text('Birthday Celebration Gallery', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
            ],
          ),
          const SizedBox(height: 14),
          if (gallery.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Text('No birthday celebration photos uploaded yet.', style: TextStyle(color: WebsiteColors.textMuted)),
            )
          else
            WebsiteResponsiveGrid(
              itemCount: gallery.length,
              desktopCols: 3,
              tabletCols: 2,
              mobileCols: 1,
              spacing: 12,
              runSpacing: 12,
              itemBuilder: (_, idx) {
                final g = gallery[idx];
                return Container(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WebsiteMediaImage(url: '${g['image_url'] ?? ''}', height: 150, width: double.infinity),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text('${g['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildWishesWallCard(
    List<Map<String, dynamic>> wishes,
    bool wishesEnabled,
    List<Map<String, dynamic>> todayBirthdays,
  ) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.favorite_rounded, color: Color(0xFFEC4899), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Birthday Wishes Wall (${wishes.length})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
              ),
              if (wishesEnabled)
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue),
                  onPressed: () => _openWishModal(context),
                  icon: const Icon(Icons.add_comment_rounded, size: 15),
                  label: const Text('Send a Wish'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (wishes.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Text('Be the first to send birthday wishes to our celebrating students!', style: TextStyle(color: WebsiteColors.textMuted)),
            )
          else
            for (final w in wishes)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: WebsiteColors.softBlueBg.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: WebsiteColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('${w['sender_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                        const SizedBox(width: 6),
                        Text('(${w['sender_role'] ?? ''})', style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                        const Spacer(),
                        Text('${w['wish_date'] ?? ''}', style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('${w['message'] ?? ''}', style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textDark)),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildCalendarCard(String monthLabel, List<Map<String, dynamic>> days) {
    final now = DateTime.now();
    final canNext = !(_calYear > now.year || (_calYear == now.year && _calMonth >= now.month));
    final firstWeekday = DateTime(_calYear, _calMonth, 1).weekday % 7; // Sunday = 0

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.calendar_month_rounded, color: WebsiteColors.primaryBlue, size: 19),
              const SizedBox(width: 7),
              const Expanded(
                child: Text('Birthday Calendar', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark), overflow: TextOverflow.ellipsis),
              ),
              TextButton(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: () => setState(() => _activeTab = 'month'),
                child: const Text('This Month →', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Divider(height: 16, color: WebsiteColors.border),
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
                visualDensity: VisualDensity.compact,
                onPressed: _prevMonth,
              ),
              Expanded(
                child: Text(
                  monthLabel,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
              ),
              IconButton(
                icon: Icon(Icons.chevron_right_rounded, size: 20, color: canNext ? WebsiteColors.navyDark : Colors.grey.shade300),
                visualDensity: VisualDensity.compact,
                onPressed: canNext ? _nextMonth : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              Expanded(child: Center(child: Text('Sun', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
              Expanded(child: Center(child: Text('Mon', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
              Expanded(child: Center(child: Text('Tue', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
              Expanded(child: Center(child: Text('Wed', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
              Expanded(child: Center(child: Text('Thu', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
              Expanded(child: Center(child: Text('Fri', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
              Expanded(child: Center(child: Text('Sat', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)))),
            ],
          ),
          const SizedBox(height: 6),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 1.15),
            itemCount: firstWeekday + days.length,
            itemBuilder: (_, idx) {
              if (idx < firstWeekday) return const SizedBox.shrink();
              final d = days[idx - firstWeekday];
              final isToday = d['is_today'] == true;
              final isFuture = d['is_future'] == true;
              final cnt = (d['birthday_count'] as num?)?.toInt() ?? 0;
              // Never highlight future days as having birthdays!
              final hasPastBday = !isFuture && !isToday && cnt > 0;
              return Center(
                child: Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isToday
                        ? WebsiteColors.primaryBlue
                        : (hasPastBday ? const Color(0xFFDBEAFE) : null),
                  ),
                  child: Text(
                    '${d['day']}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: (isToday || hasPastBday) ? FontWeight.w800 : FontWeight.w500,
                      color: isToday
                          ? Colors.white
                          : (isFuture ? Colors.grey.shade400 : WebsiteColors.navyDark),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          const Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _LegendDot(color: WebsiteColors.primaryBlue, label: 'Today'),
              _LegendDot(color: Color(0xFFDBEAFE), label: 'Celebrated'),
              _LegendDot(color: Color(0xFFE2E8F0), label: 'Future Hidden'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsCard(bool wishesEnabled) {
    Widget row(IconData icon, String label, VoidCallback onTap) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          child: Row(
            children: [
              Icon(icon, size: 17, color: WebsiteColors.primaryBlue),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: WebsiteColors.navyDark))),
              const Icon(Icons.chevron_right_rounded, size: 17, color: WebsiteColors.textMuted),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.bolt_rounded, color: WebsiteColors.primaryBlue, size: 20),
              SizedBox(width: 7),
              Text('Quick Actions', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
            ],
          ),
          const Divider(height: 14, color: WebsiteColors.border),
          if (wishesEnabled) ...[
            row(Icons.card_giftcard_rounded, 'Send Birthday Wishes', () => _openWishModal(context)),
            const Divider(height: 2, color: Color(0xFFF1F5F9)),
          ],
          row(Icons.groups_rounded, 'Celebrated This Month', () => setState(() => _activeTab = 'month')),
          const Divider(height: 2, color: Color(0xFFF1F5F9)),
          row(Icons.photo_library_outlined, 'Birthday Gallery', () => setState(() => _activeTab = 'gallery')),
          const Divider(height: 2, color: Color(0xFFF1F5F9)),
          row(Icons.event_rounded, 'Events & Celebrations', () => context.go('/campus-life/events')),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
      ],
    );
  }
}
