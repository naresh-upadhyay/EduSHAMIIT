import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

/// Public Website -> Announcements Listing Page (`/news-events/announcements`).
class InstituteAnnouncementsPublicScreen extends ConsumerStatefulWidget {
  final String? initialCategory;
  const InstituteAnnouncementsPublicScreen({super.key, this.initialCategory});

  @override
  ConsumerState<InstituteAnnouncementsPublicScreen> createState() =>
      _InstituteAnnouncementsPublicScreenState();
}

class _InstituteAnnouncementsPublicScreenState
    extends ConsumerState<InstituteAnnouncementsPublicScreen> {
  final _searchCtrl = TextEditingController();
  late String _category;
  String _sidebarCategory = 'all';
  String _academicSession = 'all';
  int? _month;
  String _search = '';
  String _sort = 'latest';
  int _page = 1;
  final int _pageSize = 5;

  @override
  void initState() {
    super.initState();
    _category = (widget.initialCategory?.isNotEmpty == true) ? widget.initialCategory! : 'all';
    _sidebarCategory = _category;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static const _months = [
    (0, 'All Months'),
    (1, 'January'),
    (2, 'February'),
    (3, 'March'),
    (4, 'April'),
    (5, 'May'),
    (6, 'June'),
    (7, 'July'),
    (8, 'August'),
    (9, 'September'),
    (10, 'October'),
    (11, 'November'),
    (12, 'December'),
  ];

  (Color bg, Color fg, IconData icon) _catVisual(String category) {
    final l = category.toLowerCase();
    if (l.contains('exam')) {
      return (const Color(0xFFE0ECFF), const Color(0xFF1D63DC), Icons.fact_check_rounded);
    }
    if (l.contains('circular')) {
      return (const Color(0xFFDCFCE7), const Color(0xFF15803D), Icons.description_rounded);
    }
    if (l.contains('holiday')) {
      return (const Color(0xFFFFF7ED), const Color(0xFFD97706), Icons.event_available_rounded);
    }
    if (l.contains('academic')) {
      return (const Color(0xFFF3E8FF), const Color(0xFF7C3AED), Icons.school_rounded);
    }
    return (const Color(0xFFEFF6FF), const Color(0xFF1D63DC), Icons.campaign_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final filter = PublicAnnouncementsFilter(
      category: _category,
      academicSession: _academicSession,
      month: _month,
      search: _search,
      sort: _sort,
      page: _page,
      pageSize: _pageSize,
    );
    final asyncRes = ref.watch(institutePublicAnnouncementsProvider(filter));
    final data = asyncRes.valueOrNull ?? const {};
    final categories = (data['categories'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final items = (data['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final important = (data['important_notices'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final sessions = (data['academic_sessions'] as List? ?? const ['2026-27']).map((e) => '$e').toList();
    final pagination = (data['pagination'] as Map?)?.cast<String, dynamic>() ?? const {};
    final total = (pagination['total'] as num?)?.toInt() ?? items.length;
    final totalPages = (pagination['total_pages'] as num?)?.toInt() ?? 1;
    final allCount = categories.fold<int>(0, (acc, c) => acc + ((c['count'] as num?)?.toInt() ?? 0));

    return InstituteSubpageFrame(
      slug: 'news-events/announcements',
      fallbackTitle: 'Announcements',
      fallbackSubtitle: 'Important updates, circulars, notices and information for students, parents and staff.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('News & Events', '/news-events'),
        WebsiteBreadcrumbItem('Announcements'),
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
              _buildCategoryTabs(categories, allCount),
              const SizedBox(height: 16),
              if (asyncRes.isLoading && data.isEmpty)
                const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              else if (items.isEmpty)
                Container(
                  padding: const EdgeInsets.all(36),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: WebsiteColors.border),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.campaign_outlined, size: 40, color: WebsiteColors.primaryBlue),
                      const SizedBox(height: 10),
                      const Text('No Announcements Match Your Filters', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      const SizedBox(height: 6),
                      const Text('Try clearing search keywords or choosing another category.', style: TextStyle(color: WebsiteColors.textMuted)),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () => setState(() {
                          _searchCtrl.clear();
                          _search = '';
                          _category = 'all';
                          _sidebarCategory = 'all';
                          _academicSession = 'all';
                          _month = null;
                          _page = 1;
                        }),
                        child: const Text('Reset Filters'),
                      ),
                    ],
                  ),
                )
              else
                for (final a in items) _buildAnnouncementCard(context, a),
              const SizedBox(height: 8),
              _buildPaginationBar(total, totalPages),
            ],
          );

          final sideCol = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSearchSidebarCard(),
              const SizedBox(height: 16),
              _buildFilterSidebarCard(categories, sessions),
              const SizedBox(height: 16),
              if (important.isNotEmpty) ...[
                _buildImportantNoticesCard(important),
                const SizedBox(height: 16),
              ],
              _buildQuickLinksCard(),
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
            children: [mainCol, const SizedBox(height: 22), sideCol],
          );
        },
      ),
    );
  }

  Widget _buildCategoryTabs(List<Map<String, dynamic>> categories, int allCount) {
    final tabEntries = <({String slug, String name, int count})>[
      (slug: 'all', name: 'All Announcements', count: allCount),
      ...categories.map((c) => (
            slug: '${c['slug'] ?? c['name']}',
            name: '${c['name'] ?? ''}',
            count: (c['count'] as num?)?.toInt() ?? 0,
          )),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: tabEntries.map((t) {
              final active = _category.toLowerCase() == t.slug.toLowerCase();
              return InkWell(
                onTap: () => setState(() {
                  _category = t.slug;
                  _sidebarCategory = t.slug;
                  _page = 1;
                }),
                borderRadius: BorderRadius.circular(9),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                  decoration: BoxDecoration(
                    color: active ? WebsiteColors.primaryBlue : const Color(0xFFF8FAFD),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: active ? WebsiteColors.primaryBlue : WebsiteColors.border),
                  ),
                  child: Text(
                    '${t.name} (${t.count})',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: active ? Colors.white : WebsiteColors.navyDark,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          SizedBox(
            width: 150,
            child: AppSearchableDropdown<String>(
              value: _sort,
              items: const ['latest', 'oldest', 'priority'],
              itemLabel: (v) => v == 'oldest' ? 'Oldest First' : (v == 'priority' ? 'Priority First' : 'Latest First'),
              onChanged: (v) => setState(() {
                _sort = v ?? 'latest';
                _page = 1;
              }),
              compact: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnnouncementCard(BuildContext context, Map<String, dynamic> a) {
    final cat = '${a['category'] ?? 'Notices'}';
    final vis = _catVisual(cat);
    final isNew = a['is_new'] == true;
    final slug = '${a['slug'] ?? a['id']}';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(color: vis.$1, borderRadius: BorderRadius.circular(14)),
            child: Icon(vis.$3, color: vis.$2, size: 30),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${a['title'] ?? ''}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.calendar_today_outlined, size: 13, color: WebsiteColors.textMuted),
                        const SizedBox(width: 4),
                        Text('${a['published_date'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(color: vis.$1, borderRadius: BorderRadius.circular(14)),
                      child: Text(cat, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: vis.$2)),
                    ),
                    if (isNew)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(6)),
                        child: const Text('New', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                WebsiteFormattedText(
                  text: '${a['short_description'] ?? ''}',
                  maxLines: 2,
                  baseStyle: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.5),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: WebsiteColors.primaryBlue,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                  onPressed: () => context.go('/news-events/announcements/$slug'),
                  child: const Text('View Details  →', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationBar(int total, int totalPages) {
    final start = total == 0 ? 0 : ((_page - 1) * _pageSize) + 1;
    final end = (_page * _pageSize) > total ? total : (_page * _pageSize);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          Text('Showing $start – $end of $total announcements', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: _page > 1 ? () => setState(() => _page--) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              for (int p = 1; p <= totalPages.clamp(1, 5); p++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: InkWell(
                    onTap: () => setState(() => _page = p),
                    borderRadius: BorderRadius.circular(7),
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p == _page ? WebsiteColors.primaryBlue : Colors.transparent,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text('$p', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: p == _page ? Colors.white : WebsiteColors.navyDark)),
                    ),
                  ),
                ),
              IconButton(
                onPressed: _page < totalPages ? () => setState(() => _page++) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchSidebarCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.search_rounded, color: WebsiteColors.primaryBlue, size: 19),
              SizedBox(width: 7),
              Expanded(child: Text('Search Announcements', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onSubmitted: (v) => setState(() {
              _search = v;
              _page = 1;
            }),
            decoration: InputDecoration(
              hintText: 'Search announcements...',
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              suffixIcon: IconButton(
                icon: const Icon(Icons.search_rounded),
                onPressed: () => setState(() {
                  _search = _searchCtrl.text;
                  _page = 1;
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterSidebarCard(List<Map<String, dynamic>> categories, List<String> sessions) {
    final catSlugs = ['all', ...categories.map((c) => '${c['slug'] ?? c['name']}')];
    final sessItems = ['all', ...sessions];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.filter_alt_outlined, color: WebsiteColors.primaryBlue, size: 19),
              SizedBox(width: 7),
              Expanded(child: Text('Filter Announcements', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const Divider(height: 16, color: WebsiteColors.border),
          AppSearchableDropdown<String>(
            label: 'Category',
            value: catSlugs.contains(_sidebarCategory) ? _sidebarCategory : 'all',
            items: catSlugs,
            itemLabel: (s) {
              if (s == 'all') return 'All Categories';
              final m = categories.where((c) => '${c['slug']}' == s).firstOrNull;
              return '${m?['name'] ?? s}';
            },
            onChanged: (v) => setState(() => _sidebarCategory = v ?? 'all'),
            compact: true,
          ),
          const SizedBox(height: 10),
          AppSearchableDropdown<int>(
            label: 'Month',
            value: _month ?? 0,
            items: _months.map((e) => e.$1).toList(),
            itemLabel: (m) => _months.firstWhere((e) => e.$1 == m).$2,
            onChanged: (v) => setState(() => _month = (v == null || v == 0) ? null : v),
            compact: true,
          ),
          const SizedBox(height: 10),
          AppSearchableDropdown<String>(
            label: 'Academic Session',
            value: sessItems.contains(_academicSession) ? _academicSession : 'all',
            items: sessItems,
            itemLabel: (s) => s == 'all' ? 'All Sessions' : s,
            onChanged: (v) => setState(() => _academicSession = v ?? 'all'),
            compact: true,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, padding: const EdgeInsets.symmetric(vertical: 12)),
                  onPressed: () => setState(() {
                    _category = _sidebarCategory;
                    _search = _searchCtrl.text;
                    _page = 1;
                  }),
                  child: const Text('Apply Filters', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                  onPressed: () => setState(() {
                    _searchCtrl.clear();
                    _search = '';
                    _category = 'all';
                    _sidebarCategory = 'all';
                    _academicSession = 'all';
                    _month = null;
                    _page = 1;
                  }),
                  child: const Text('Reset', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImportantNoticesCard(List<Map<String, dynamic>> notices) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.priority_high_rounded, color: Color(0xFFDC2626), size: 19),
              SizedBox(width: 7),
              Expanded(child: Text('Important Notices', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const Divider(height: 16, color: WebsiteColors.border),
          for (final n in notices)
            InkWell(
              onTap: () => context.go('/news-events/announcements/${n['slug'] ?? n['id']}'),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: n['priority'] == 'urgent' ? const Color(0xFFFEF2F2) : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: n['priority'] == 'urgent' ? const Color(0xFFFECACA) : const Color(0xFFFDE68A)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${n['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                    const SizedBox(height: 3),
                    Text('${n['published_date'] ?? ''} · ${n['category'] ?? ''}', style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickLinksCard() {
    Widget link(IconData icon, String label, String route) {
      return InkWell(
        onTap: () => context.go(route),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Icon(icon, size: 17, color: WebsiteColors.primaryBlue),
              const SizedBox(width: 9),
              Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: WebsiteColors.navyDark))),
              const Icon(Icons.chevron_right_rounded, size: 17, color: WebsiteColors.textMuted),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.link_rounded, color: WebsiteColors.primaryBlue, size: 19),
              SizedBox(width: 7),
              Text('Quick Links', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
            ],
          ),
          const Divider(height: 14, color: WebsiteColors.border),
          link(Icons.download_rounded, 'Download Forms & Circulars', '/admissions/downloads'),
          link(Icons.calendar_month_rounded, 'Academic Calendar', '/academics/calendar'),
          link(Icons.fact_check_rounded, 'Examination Information', '/academics/assessment'),
          link(Icons.emoji_events_rounded, 'Achievements Showcase', '/news-events/achievements'),
        ],
      ),
    );
  }
}

/// Public Website -> Announcement Details Page (`/news-events/announcements/:slug`).
class InstituteAnnouncementDetailScreen extends ConsumerWidget {
  final String slug;
  const InstituteAnnouncementDetailScreen({super.key, required this.slug});

  String _formatSize(dynamic raw) {
    final b = (raw as num?)?.toInt() ?? 0;
    if (b <= 0) return 'PDF Document';
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).round()} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncDetail = ref.watch(institutePublicAnnouncementDetailProvider(slug));
    final data = asyncDetail.valueOrNull;
    final item = (data?['item'] as Map?)?.cast<String, dynamic>() ?? const {};
    final keyInfo = (data?['key_information'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final attachments = (data?['attachments'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final related = (data?['related_announcements'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final dates = (data?['important_dates'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final title = '${item['title'] ?? 'Announcement Details'}';

    return InstituteSubpageFrame(
      slug: 'news-events/announcements',
      fallbackTitle: 'Announcement Details',
      fallbackSubtitle: 'View complete information about this announcement.',
      breadcrumbs: [
        const WebsiteBreadcrumbItem('Home', '/'),
        const WebsiteBreadcrumbItem('News & Events', '/news-events'),
        const WebsiteBreadcrumbItem('Announcements', '/news-events/announcements'),
        WebsiteBreadcrumbItem(title),
      ],
      showLeftSidebar: false,
      showRightRail: false,
      child: asyncDetail.isLoading
          ? const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
          : item.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(40),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                  child: Column(
                    children: [
                      const Icon(Icons.campaign_outlined, size: 42, color: WebsiteColors.primaryBlue),
                      const SizedBox(height: 10),
                      const Text('Announcement Not Found', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 10),
                      FilledButton(onPressed: () => context.go('/news-events/announcements'), child: const Text('Back to Announcements')),
                    ],
                  ),
                )
              : Builder(
                  builder: (context) {
                    final availW = WebsiteAvailableWidth.of(context);
                    final isDesktop = availW >= 880;
                    final mainCol = Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: WebsiteColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => context.go('/news-events/announcements'),
                                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                                label: const Text('Back to Announcements'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: Uri.base.toString()));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Announcement link copied to clipboard!')),
                                  );
                                },
                                icon: const Icon(Icons.share_outlined, size: 16),
                                label: const Text('Share'),
                              ),
                            ],
                          ),
                          const Divider(height: 24, color: WebsiteColors.border),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(color: const Color(0xFFE0ECFF), borderRadius: BorderRadius.circular(14)),
                                child: const Icon(Icons.fact_check_rounded, color: WebsiteColors.primaryBlue, size: 30),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 10,
                                      runSpacing: 6,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.calendar_today_outlined, size: 13, color: WebsiteColors.textMuted),
                                            const SizedBox(width: 4),
                                            Text('${item['published_date'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                                          ],
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                          decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(14)),
                                          child: Text('${item['category'] ?? 'Notices'}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                                        ),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.visibility_outlined, size: 14, color: WebsiteColors.textMuted),
                                            const SizedBox(width: 4),
                                            Text('${item['views_count'] ?? 0} Views', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                                          ],
                                        ),
                                        if (item['is_new'] == true)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(6)),
                                            child: const Text('New', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if ('${item['featured_image_url'] ?? ''}'.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            WebsiteMediaImage(
                              url: '${item['featured_image_url']}',
                              height: 220,
                              width: double.infinity,
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ],
                          const SizedBox(height: 18),
                          WebsiteFormattedText(
                            text: '${item['body_md'] ?? item['short_description'] ?? ''}',
                            baseStyle: const TextStyle(fontSize: 14.5, color: WebsiteColors.textDark, height: 1.65),
                          ),
                          if (keyInfo.isNotEmpty) ...[
                            const SizedBox(height: 20),
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF2F6FC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: WebsiteColors.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Row(
                                    children: [
                                      Icon(Icons.info_outline_rounded, color: WebsiteColors.primaryBlue, size: 19),
                                      SizedBox(width: 8),
                                      Expanded(child: Text('Key Information', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  for (final k in keyInfo)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Icon(Icons.check_box_rounded, size: 17, color: WebsiteColors.primaryBlue),
                                          const SizedBox(width: 9),
                                          Expanded(
                                            child: Text.rich(
                                              TextSpan(
                                                children: [
                                                  TextSpan(text: '${k['label']}: ', style: const TextStyle(fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                                  TextSpan(text: '${k['value'] ?? ''}', style: const TextStyle(color: WebsiteColors.textDark)),
                                                ],
                                              ),
                                              style: const TextStyle(fontSize: 13.5),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                          if ('${item['instructions_html'] ?? ''}'.trim().isNotEmpty) ...[
                            const SizedBox(height: 20),
                            const Text('Important Instructions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 8),
                            WebsiteFormattedText(
                              text: '${item['instructions_html']}',
                              baseStyle: const TextStyle(fontSize: 14, color: WebsiteColors.textDark, height: 1.65),
                            ),
                          ],
                          if (attachments.isNotEmpty) ...[
                            const SizedBox(height: 22),
                            Text('Attachments (${attachments.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 10),
                            for (final att in attachments)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: WebsiteColors.border),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(10)),
                                      child: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFDC2626), size: 22),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${att['file_name'] ?? 'Attachment'}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontWeight: FontWeight.w700, color: WebsiteColors.navyDark),
                                          ),
                                          Text('${att['file_type'] ?? 'PDF'} · ${_formatSize(att['file_size_bytes'])}', style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                                      onPressed: () => openWebsiteDocumentUrl(context, '${att['file_url'] ?? ''}'),
                                      icon: const Icon(Icons.download_rounded, size: 16),
                                      label: const Text('Download', style: TextStyle(fontSize: 12)),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          const Divider(height: 28, color: WebsiteColors.border),
                          Wrap(
                            spacing: 18,
                            runSpacing: 6,
                            children: [
                              Text('Posted by: ${item['posted_by_department'] ?? 'Administration'}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                              Text('Published: ${item['published_date'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                              Text('Last Updated: ${item['updated_date'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ],
                      ),
                    );

                    final sideCol = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (related.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.campaign_outlined, color: WebsiteColors.primaryBlue, size: 19),
                                    SizedBox(width: 7),
                                    Expanded(child: Text('Related Announcements', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                                  ],
                                ),
                                const Divider(height: 14, color: WebsiteColors.border),
                                for (final r in related)
                                  InkWell(
                                    onTap: () => context.go('/news-events/announcements/${r['slug'] ?? r['id']}'),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('${r['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                                          Text('${r['published_date'] ?? ''} · ${r['category'] ?? ''}', style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (dates.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.event_rounded, color: WebsiteColors.primaryBlue, size: 19),
                                    SizedBox(width: 7),
                                    Text('Important Dates', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                  ],
                                ),
                                const Divider(height: 14, color: WebsiteColors.border),
                                for (final d in dates)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(8)),
                                          child: Text('${d['date_label'] ?? ''}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue)),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(child: Text('${d['title'] ?? ''}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: WebsiteColors.navyDark))),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.link_rounded, color: WebsiteColors.primaryBlue, size: 19),
                                  SizedBox(width: 7),
                                  Text('Quick Links', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                ],
                              ),
                              const Divider(height: 14, color: WebsiteColors.border),
                              _DetailQuickLink(Icons.campaign_rounded, 'All Announcements', () => context.go('/news-events/announcements')),
                              _DetailQuickLink(Icons.calendar_month_rounded, 'Academic Calendar', () => context.go('/academics/calendar')),
                              _DetailQuickLink(Icons.download_rounded, 'Download Forms & Circulars', () => context.go('/admissions/downloads')),
                              _DetailQuickLink(Icons.phone_in_talk_rounded, 'Contact Office', () => context.go('/contact')),
                            ],
                          ),
                        ),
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
                      children: [mainCol, const SizedBox(height: 22), sideCol],
                    );
                  },
                ),
    );
  }
}

class _DetailQuickLink extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _DetailQuickLink(this.icon, this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 16, color: WebsiteColors.primaryBlue),
            const SizedBox(width: 9),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: WebsiteColors.navyDark))),
            const Icon(Icons.chevron_right_rounded, size: 17, color: WebsiteColors.textMuted),
          ],
        ),
      ),
    );
  }
}
