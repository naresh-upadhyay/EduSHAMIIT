import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

/// Shared Public Achievements Listing Screen:
/// - `academicMode == false` -> `/news-events/achievements`
/// - `academicMode == true`  -> `/news-events/achievements/academic`
class InstituteAchievementsPublicScreen extends ConsumerStatefulWidget {
  final bool academicMode;
  final String? initialCategory;

  const InstituteAchievementsPublicScreen({
    super.key,
    this.academicMode = false,
    this.initialCategory,
  });

  @override
  ConsumerState<InstituteAchievementsPublicScreen> createState() =>
      _InstituteAchievementsPublicScreenState();
}

class _InstituteAchievementsPublicScreenState
    extends ConsumerState<InstituteAchievementsPublicScreen> {
  late String _category;
  String _level = 'all';
  String _classGrade = 'all';
  String _session = 'all';
  int? _month;
  int? _year;
  String _sort = 'latest';
  int _page = 1;
  final int _pageSize = 9;

  @override
  void initState() {
    super.initState();
    _category = widget.academicMode
        ? 'academic'
        : ((widget.initialCategory?.isNotEmpty == true) ? widget.initialCategory! : 'all');
  }

  @override
  void didUpdateWidget(InstituteAchievementsPublicScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.academicMode != widget.academicMode) {
      setState(() {
        _category = widget.academicMode ? 'academic' : 'all';
        _page = 1;
      });
    }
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

  @override
  Widget build(BuildContext context) {
    final filter = PublicAchievementsFilter(
      category: _category,
      level: _level,
      classGrade: _classGrade,
      academicSession: _session,
      month: _month,
      year: _year,
      sort: _sort,
      page: _page,
      pageSize: _pageSize,
    );
    final asyncRes = ref.watch(institutePublicAchievementsProvider(filter));
    final data = asyncRes.valueOrNull ?? const {};
    final categories = (data['categories'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final levels = (data['levels'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final featured = (data['featured'] as Map?)?.cast<String, dynamic>();
    final items = (data['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final stats = (data['statistics'] as Map?)?.cast<String, dynamic>() ?? const {};
    final acadStats = (data['academic_statistics'] as Map?)?.cast<String, dynamic>() ?? const {};
    final filtersMeta = (data['filters_meta'] as Map?)?.cast<String, dynamic>() ?? const {};
    final sessions = (filtersMeta['sessions'] as List? ?? const ['2026-27']).map((e) => '$e').toList();
    final classes = (filtersMeta['classes'] as List? ?? const []).map((e) => '$e').where((e) => e.isNotEmpty).toList();
    final years = (filtersMeta['years'] as List? ?? const [2026]).map((e) => int.tryParse('$e') ?? 2026).toSet().toList()..sort((a, b) => b.compareTo(a));
    final pagination = (data['pagination'] as Map?)?.cast<String, dynamic>() ?? const {};
    final total = (pagination['total'] as num?)?.toInt() ?? items.length;
    final totalPages = (pagination['total_pages'] as num?)?.toInt() ?? 1;
    final allCount = (stats['total'] as num?)?.toInt() ?? categories.fold<int>(0, (acc, c) => acc + ((c['count'] as num?)?.toInt() ?? 0));

    return InstituteSubpageFrame(
      slug: widget.academicMode ? 'news-events/achievements/academic' : 'news-events/achievements',
      fallbackTitle: widget.academicMode ? 'Achievements – Academic' : 'Achievements',
      fallbackSubtitle: widget.academicMode
          ? 'Academic excellence and outstanding performance by our students in various competitions, examinations and Olympiads.'
          : 'Celebrating the success, talent and excellence of our students in academics, sports, arts and beyond.',
      breadcrumbs: [
        const WebsiteBreadcrumbItem('Home', '/'),
        const WebsiteBreadcrumbItem('News & Events', '/news-events'),
        if (widget.academicMode) ...[
          const WebsiteBreadcrumbItem('Achievements', '/news-events/achievements'),
          const WebsiteBreadcrumbItem('Academic'),
        ] else
          const WebsiteBreadcrumbItem('Achievements'),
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
              _buildCategoryTabs(context, categories, allCount),
              const SizedBox(height: 18),
              if (!widget.academicMode && featured != null && _page == 1 && _category == 'all') ...[
                _buildFeaturedAchievement(context, featured),
                const SizedBox(height: 20),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.academicMode ? 'Academic Achievements ($total)' : 'All Achievements ($total)',
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                    ),
                  ),
                  SizedBox(
                    width: 145,
                    child: AppSearchableDropdown<String>(
                      value: _sort,
                      items: const ['latest', 'oldest'],
                      itemLabel: (v) => v == 'oldest' ? 'Oldest First' : 'Latest First',
                      onChanged: (v) => setState(() {
                        _sort = v ?? 'latest';
                        _page = 1;
                      }),
                      compact: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (asyncRes.isLoading && data.isEmpty)
                const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              else if (items.isEmpty)
                Container(
                  padding: const EdgeInsets.all(36),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                  child: const Column(
                    children: [
                      Icon(Icons.emoji_events_outlined, size: 40, color: WebsiteColors.primaryBlue),
                      SizedBox(height: 10),
                      Text('No Achievements Match Selected Filters', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                    ],
                  ),
                )
              else
                WebsiteResponsiveGrid(
                  itemCount: items.length,
                  desktopCols: 3,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 680,
                  tabletBreakpoint: 430,
                  spacing: 14,
                  runSpacing: 14,
                  itemBuilder: (_, idx) => _buildAchievementCard(context, items[idx]),
                ),
              const SizedBox(height: 18),
              _buildPaginationBar(total, totalPages),
            ],
          );

          final sideCol = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildFilterCard(categories, levels, classes, sessions, years),
              const SizedBox(height: 16),
              _buildHighlightsCard(widget.academicMode ? acadStats : stats),
              const SizedBox(height: 16),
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

  Widget _buildCategoryTabs(BuildContext context, List<Map<String, dynamic>> categories, int allCount) {
    final tabEntries = <({String slug, String name, int count})>[
      (slug: 'all', name: 'All Achievements', count: allCount),
      ...categories.map((c) => (
            slug: '${c['slug'] ?? c['name']}',
            name: '${c['name'] ?? ''}',
            count: (c['count'] as num?)?.toInt() ?? 0,
          )),
    ];

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: tabEntries.map((t) {
          final active = _category.toLowerCase() == t.slug.toLowerCase();
          return InkWell(
            onTap: () {
              if (t.slug == 'academic' && !widget.academicMode) {
                context.go('/news-events/achievements/academic');
                return;
              }
              if (t.slug != 'academic' && widget.academicMode) {
                context.go('/news-events/achievements${t.slug == 'all' ? '' : '?category=${t.slug}'}');
                return;
              }
              setState(() {
                _category = t.slug;
                _page = 1;
              });
            },
            borderRadius: BorderRadius.circular(9),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                color: active ? WebsiteColors.primaryBlue : const Color(0xFFF8FAFD),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: active ? WebsiteColors.primaryBlue : WebsiteColors.border),
              ),
              child: Text(
                '${t.name} (${t.count})',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: active ? Colors.white : WebsiteColors.navyDark),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildFeaturedAchievement(BuildContext context, Map<String, dynamic> feat) {
    final slug = '${feat['slug'] ?? feat['id']}';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.04), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.workspace_premium_rounded, color: WebsiteColors.amber, size: 22),
              SizedBox(width: 8),
              Expanded(child: Text('Featured Achievement', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const SizedBox(height: 14),
          Builder(
            builder: (ctx) {
              final wide = WebsiteAvailableWidth.of(ctx) >= 560;
              final img = WebsiteMediaImage(
                url: '${feat['image_url'] ?? ''}',
                fallbackAsset: 'subpage_hero_campus.png',
                height: 205,
                width: double.infinity,
                borderRadius: BorderRadius.circular(12),
              );
              final info = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text('${feat['title'] ?? ''}', style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(14)),
                        child: Text('${feat['achievement_level'] ?? 'National Level'}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.calendar_today_outlined, size: 13, color: WebsiteColors.textMuted),
                          const SizedBox(width: 4),
                          Text('${feat['achievement_date'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(12)),
                        child: Text('${feat['category'] ?? 'Academic'}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  WebsiteFormattedText(
                    text: '${feat['short_description'] ?? ''}',
                    maxLines: 3,
                    baseStyle: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.5),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue),
                    onPressed: () => context.go('/news-events/achievements/$slug'),
                    child: const Text('View Details  →', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              );
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: img),
                    const SizedBox(width: 18),
                    Expanded(flex: 6, child: info),
                  ],
                );
              }
              return Column(children: [img, const SizedBox(height: 12), info]);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAchievementCard(BuildContext context, Map<String, dynamic> ch) {
    final slug = '${ch['slug'] ?? ch['id']}';
    final badgeText = widget.academicMode ? '${ch['achievement_level'] ?? 'National Level'}' : '${ch['category'] ?? 'Academic'}';
    final bgColor = parseWebsiteHexColor('${ch['level_badge_color'] ?? '#DBEAFE'}', const Color(0xFFDBEAFE));
    final fgColor = parseWebsiteHexColor('${ch['level_text_color'] ?? '#1D4ED8'}', const Color(0xFF1D4ED8));

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            children: [
              WebsiteMediaImage(
                url: '${ch['image_url'] ?? ''}',
                fallbackAsset: 'subpage_hero_campus.png',
                height: 150,
                width: double.infinity,
              ),
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: widget.academicMode ? bgColor : WebsiteColors.primaryBlue,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: widget.academicMode ? fgColor : Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${ch['title'] ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.calendar_today_outlined, size: 12, color: WebsiteColors.textMuted),
                        const SizedBox(width: 4),
                        Text('${ch['achievement_date'] ?? ''}', style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        widget.academicMode && '${ch['class_grade'] ?? ''}'.isNotEmpty
                            ? '${ch['class_grade']}'
                            : '${ch['achievement_level'] ?? 'School Level'}',
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                WebsiteFormattedText(
                  text: '${ch['short_description'] ?? ''}',
                  maxLines: 2,
                  baseStyle: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, height: 1.45),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: WebsiteColors.primaryBlue,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => context.go('/news-events/achievements/$slug'),
                  child: const Text('View Details  →', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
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
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [
          Text('Showing $start – $end of $total achievements', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(onPressed: _page > 1 ? () => setState(() => _page--) : null, icon: const Icon(Icons.chevron_left_rounded)),
              for (int p = 1; p <= totalPages.clamp(1, 5); p++)
                InkWell(
                  onTap: () => setState(() => _page = p),
                  child: Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: p == _page ? WebsiteColors.primaryBlue : Colors.transparent, borderRadius: BorderRadius.circular(7)),
                    child: Text('$p', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: p == _page ? Colors.white : WebsiteColors.navyDark)),
                  ),
                ),
              IconButton(onPressed: _page < totalPages ? () => setState(() => _page++) : null, icon: const Icon(Icons.chevron_right_rounded)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilterCard(
    List<Map<String, dynamic>> categories,
    List<Map<String, dynamic>> levels,
    List<String> classes,
    List<String> sessions,
    List<int> years,
  ) {
    final catSlugs = ['all', ...categories.map((c) => '${c['slug'] ?? c['name']}')];
    final lvlSlugs = ['all', ...levels.map((l) => '${l['slug'] ?? l['name']}')];
    final sessItems = ['all', ...sessions];
    final clsItems = ['all', ...classes];
    final yrItems = [0, ...years];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.filter_alt_outlined, color: WebsiteColors.primaryBlue, size: 19),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.academicMode ? 'Filter Academic Achievements' : 'Filter Achievements',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
              ),
            ],
          ),
          const Divider(height: 16, color: WebsiteColors.border),
          if (!widget.academicMode) ...[
            AppSearchableDropdown<String>(
              label: 'Category',
              value: catSlugs.contains(_category) ? _category : 'all',
              items: catSlugs,
              itemLabel: (s) => s == 'all' ? 'All Categories' : '${categories.where((c) => '${c['slug']}' == s).firstOrNull?['name'] ?? s}',
              onChanged: (v) => setState(() => _category = v ?? 'all'),
              compact: true,
            ),
            const SizedBox(height: 10),
          ],
          AppSearchableDropdown<String>(
            label: 'Achievement Level',
            value: lvlSlugs.contains(_level) ? _level : 'all',
            items: lvlSlugs,
            itemLabel: (s) => s == 'all' ? 'All Levels' : '${levels.where((l) => '${l['slug']}' == s).firstOrNull?['name'] ?? s}',
            onChanged: (v) => setState(() => _level = v ?? 'all'),
            compact: true,
          ),
          if (widget.academicMode) ...[
            const SizedBox(height: 10),
            AppSearchableDropdown<String>(
              label: 'Class / Grade',
              value: clsItems.contains(_classGrade) ? _classGrade : 'all',
              items: clsItems,
              itemLabel: (s) => s == 'all' ? 'All Classes' : s,
              onChanged: (v) => setState(() => _classGrade = v ?? 'all'),
              compact: true,
            ),
          ],
          const SizedBox(height: 10),
          AppSearchableDropdown<String>(
            label: 'Academic Session',
            value: sessItems.contains(_session) ? _session : 'all',
            items: sessItems,
            itemLabel: (s) => s == 'all' ? 'All Sessions' : s,
            onChanged: (v) => setState(() => _session = v ?? 'all'),
            compact: true,
          ),
          const SizedBox(height: 10),
          if (!widget.academicMode)
            AppSearchableDropdown<int>(
              label: 'Month',
              value: _month ?? 0,
              items: _months.map((e) => e.$1).toList(),
              itemLabel: (m) => _months.firstWhere((e) => e.$1 == m).$2,
              onChanged: (v) => setState(() => _month = (v == null || v == 0) ? null : v),
              compact: true,
            )
          else
            AppSearchableDropdown<int>(
              label: 'Year',
              value: yrItems.contains(_year ?? 0) ? (_year ?? 0) : 0,
              items: yrItems,
              itemLabel: (y) => y == 0 ? 'All Years' : '$y',
              onChanged: (v) => setState(() => _year = (v == null || v == 0) ? null : v),
              compact: true,
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, padding: const EdgeInsets.symmetric(vertical: 12)),
                  onPressed: () => setState(() => _page = 1),
                  child: const Text('Apply Filters', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                  onPressed: () => setState(() {
                    if (!widget.academicMode) _category = 'all';
                    _level = 'all';
                    _classGrade = 'all';
                    _session = 'all';
                    _month = null;
                    _year = null;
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

  Widget _buildHighlightsCard(Map<String, dynamic> stats) {
    Widget statBox(String value, String label, Color bg, Color fg) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Column(
          children: [
            Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: fg)),
            const SizedBox(height: 3),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: WebsiteColors.textMuted)),
          ],
        ),
      );
    }

    final boxes = widget.academicMode
        ? [
            statBox('${stats['total'] ?? 0}', 'Total Academic', const Color(0xFFEFF6FF), WebsiteColors.primaryBlue),
            statBox('${stats['national'] ?? 0}', 'National Level', const Color(0xFFFFFBEB), const Color(0xFFD97706)),
            statBox('${stats['international'] ?? 0}', 'International Level', const Color(0xFFECFDF5), const Color(0xFF059669)),
            statBox('${stats['state'] ?? 0}', 'State Level', const Color(0xFFFEF2F2), const Color(0xFFDC2626)),
          ]
        : [
            statBox('${stats['total'] ?? 0}', 'Total Achievements', const Color(0xFFEFF6FF), WebsiteColors.primaryBlue),
            statBox('${stats['academic'] ?? 0}', 'Academic', const Color(0xFFFFFBEB), const Color(0xFFD97706)),
            statBox('${stats['sports'] ?? 0}', 'Sports', const Color(0xFFECFDF5), const Color(0xFF059669)),
            statBox('${stats['arts_culture'] ?? 0}', 'Arts & Culture', const Color(0xFFF3E8FF), const Color(0xFF7C3AED)),
          ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.emoji_events_outlined, color: WebsiteColors.primaryBlue, size: 19),
              const SizedBox(width: 7),
              Expanded(child: Text(widget.academicMode ? 'Academic Highlights' : 'Achievement Highlights', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const Divider(height: 16, color: WebsiteColors.border),
          Row(children: [Expanded(child: boxes[0]), const SizedBox(width: 8), Expanded(child: boxes[1])]),
          const SizedBox(height: 8),
          Row(children: [Expanded(child: boxes[2]), const SizedBox(width: 8), Expanded(child: boxes[3])]),
        ],
      ),
    );
  }

  Widget _buildQuickLinksCard() {
    Widget link(IconData icon, String label, String route) => InkWell(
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
              Text('Quick Links', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
            ],
          ),
          const Divider(height: 14, color: WebsiteColors.border),
          link(Icons.school_rounded, 'Academic Achievements', '/news-events/achievements/academic'),
          link(Icons.photo_library_outlined, 'Campus Gallery', '/campus-life/gallery'),
          link(Icons.campaign_rounded, 'Announcements & Circulars', '/news-events/announcements'),
          link(Icons.menu_book_rounded, 'Academic Programmes', '/academics/programmes'),
        ],
      ),
    );
  }
}

/// Public Website -> Achievement Details Page (`/news-events/achievements/:slug`).
class InstituteAchievementDetailScreen extends ConsumerWidget {
  final String slug;
  const InstituteAchievementDetailScreen({super.key, required this.slug});

  void _openLightbox(BuildContext context, List<Map<String, dynamic>> gallery, int initialIndex) {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        int current = initialIndex;
        return StatefulBuilder(
          builder: (ctx, setS) => Dialog(
            backgroundColor: Colors.black,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820, maxHeight: 620),
              child: Column(
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 16),
                      Expanded(child: Text('${gallery[current]['caption'] ?? gallery[current]['alt_text'] ?? 'Gallery Photo'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
                      IconButton(icon: const Icon(Icons.close_rounded, color: Colors.white), onPressed: () => Navigator.pop(ctx)),
                    ],
                  ),
                  Expanded(
                    child: WebsiteMediaImage(url: '${gallery[current]['media_url'] ?? ''}', fit: BoxFit.contain),
                  ),
                  if (gallery.length > 1)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                            onPressed: current > 0 ? () => setS(() => current--) : null,
                          ),
                          Text('${current + 1} / ${gallery.length}', style: const TextStyle(color: Colors.white)),
                          IconButton(
                            icon: const Icon(Icons.chevron_right_rounded, color: Colors.white),
                            onPressed: current < gallery.length - 1 ? () => setS(() => current++) : null,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncDetail = ref.watch(institutePublicAchievementDetailProvider(slug));
    final data = asyncDetail.valueOrNull;
    final item = (data?['item'] as Map?)?.cast<String, dynamic>() ?? const {};
    final students = (data?['winning_students'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final gallery = (data?['gallery'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final docs = (data?['documents'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final related = (data?['related_achievements'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    final category = '${item['category'] ?? 'Academic'}';
    final isAcademic = category.toLowerCase() == 'academic';
    final backRoute = isAcademic ? '/news-events/achievements/academic' : '/news-events/achievements';
    final backLabel = isAcademic ? 'Back to Academic Achievements' : 'Back to Achievements';
    final title = '${item['title'] ?? 'Achievement Details'}';
    final highlights = (item['highlights'] as List? ?? const []).map((e) => '$e').toList();

    return InstituteSubpageFrame(
      slug: 'news-events/achievements',
      fallbackTitle: 'Achievement Details',
      fallbackSubtitle: "A closer look at our students' outstanding achievement.",
      breadcrumbs: [
        const WebsiteBreadcrumbItem('Home', '/'),
        const WebsiteBreadcrumbItem('News & Events', '/news-events'),
        const WebsiteBreadcrumbItem('Achievements', '/news-events/achievements'),
        if (isAcademic) const WebsiteBreadcrumbItem('Academic', '/news-events/achievements/academic'),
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
                      const Icon(Icons.emoji_events_outlined, size: 42, color: WebsiteColors.primaryBlue),
                      const SizedBox(height: 10),
                      const Text('Achievement Not Found', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 10),
                      FilledButton(onPressed: () => context.go('/news-events/achievements'), child: const Text('Back to Achievements')),
                    ],
                  ),
                )
              : Builder(
                  builder: (context) {
                    final availW = WebsiteAvailableWidth.of(context);
                    final isDesktop = availW >= 880;
                    final mainCol = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: WebsiteColors.border)),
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
                                    onPressed: () => context.go(backRoute),
                                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                                    label: Text(backLabel),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () {
                                      Clipboard.setData(ClipboardData(text: Uri.base.toString()));
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Achievement link copied to clipboard!')),
                                      );
                                    },
                                    icon: const Icon(Icons.share_outlined, size: 16),
                                    label: const Text('Share'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                              const SizedBox(height: 8),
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
                                      Text('${item['achievement_date'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                                    ],
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(14)),
                                    child: Text(category, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                                  ),
                                  if ('${item['class_grade'] ?? ''}'.isNotEmpty)
                                    Text('${item['class_grade']}', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, fontWeight: FontWeight.w600)),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.visibility_outlined, size: 14, color: WebsiteColors.textMuted),
                                      const SizedBox(width: 4),
                                      Text('${item['views_count'] ?? 0} Views', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                                    ],
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: parseWebsiteHexColor('${item['level_badge_color'] ?? '#FEF3C7'}', const Color(0xFFFEF3C7)),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Text(
                                      '${item['achievement_level'] ?? 'School Level'}',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: parseWebsiteHexColor('${item['level_text_color'] ?? '#B45309'}', const Color(0xFFB45309)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              Builder(
                                builder: (ctx) {
                                  final wide = WebsiteAvailableWidth.of(ctx) >= 560;
                                  final img = WebsiteMediaImage(
                                    url: '${item['featured_image_url'] ?? ''}',
                                    fallbackAsset: 'news_science_windmill.png',
                                    height: 240,
                                    width: double.infinity,
                                    borderRadius: BorderRadius.circular(14),
                                  );
                                  final desc = Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      WebsiteFormattedText(
                                        text: '${item['body_md'] ?? item['short_description'] ?? ''}',
                                        baseStyle: const TextStyle(fontSize: 14, color: WebsiteColors.textDark, height: 1.6),
                                      ),
                                      if (highlights.isNotEmpty) ...[
                                        const SizedBox(height: 16),
                                        const Text('Key Highlights', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                        const SizedBox(height: 8),
                                        for (final h in highlights)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 7),
                                            child: Row(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                const Icon(Icons.check_circle_rounded, size: 17, color: Color(0xFF16A34A)),
                                                const SizedBox(width: 8),
                                                Expanded(child: Text(h, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: WebsiteColors.textDark))),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ],
                                  );
                                  if (wide) {
                                    return Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(flex: 5, child: img),
                                        const SizedBox(width: 20),
                                        Expanded(flex: 6, child: desc),
                                      ],
                                    );
                                  }
                                  return Column(children: [img, const SizedBox(height: 14), desc]);
                                },
                              ),
                            ],
                          ),
                        ),
                        if (students.isNotEmpty || gallery.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Builder(
                            builder: (ctx) {
                              final wide = WebsiteAvailableWidth.of(ctx) >= 600 && students.isNotEmpty && gallery.isNotEmpty;
                              final studentCard = Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Our Winning Students', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    const SizedBox(height: 12),
                                    Table(
                                      columnWidths: const {
                                        0: FixedColumnWidth(28),
                                        1: FlexColumnWidth(2),
                                        2: FlexColumnWidth(1.2),
                                        3: FlexColumnWidth(1.8),
                                      },
                                      border: const TableBorder(horizontalInside: BorderSide(color: Color(0xFFF1F5F9))),
                                      children: [
                                        const TableRow(
                                          children: [
                                            Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('#', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: WebsiteColors.textMuted))),
                                            Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Student Name', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: WebsiteColors.textMuted))),
                                            Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Class', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: WebsiteColors.textMuted))),
                                            Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Achievement', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: WebsiteColors.textMuted))),
                                          ],
                                        ),
                                        for (int i = 0; i < students.length; i++)
                                          TableRow(
                                            children: [
                                              Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: Text('${i + 1}', style: const TextStyle(fontSize: 12.5))),
                                              Padding(
                                                padding: const EdgeInsets.symmetric(vertical: 7),
                                                child: Row(
                                                  children: [
                                                    if ('${students[i]['photo_url'] ?? ''}'.isNotEmpty) ...[
                                                      ClipOval(child: SizedBox(width: 24, height: 24, child: WebsiteMediaImage(url: '${students[i]['photo_url']}'))),
                                                      const SizedBox(width: 6),
                                                    ],
                                                    Expanded(child: Text('${students[i]['student_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: WebsiteColors.navyDark))),
                                                  ],
                                                ),
                                              ),
                                              Padding(
                                                padding: const EdgeInsets.symmetric(vertical: 9),
                                                child: Text(
                                                  '${students[i]['class_name'] ?? ''} ${students[i]['section_name'] ?? ''}'.trim(),
                                                  style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted),
                                                ),
                                              ),
                                              Padding(
                                                padding: const EdgeInsets.symmetric(vertical: 9),
                                                child: Text('${students[i]['award_received'] ?? ''}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                                              ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                              final galleryCard = Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Expanded(child: Text('Achievement Gallery', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                                        if (gallery.isNotEmpty)
                                          TextButton(onPressed: () => _openLightbox(context, gallery, 0), child: const Text('View All Photos →')),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    WebsiteResponsiveGrid(
                                      itemCount: gallery.take(4).length,
                                      desktopCols: 2,
                                      tabletCols: 2,
                                      mobileCols: 2,
                                      spacing: 8,
                                      runSpacing: 8,
                                      itemBuilder: (_, idx) => InkWell(
                                        onTap: () => _openLightbox(context, gallery, idx),
                                        child: WebsiteMediaImage(
                                          url: '${gallery[idx]['thumbnail_url'] ?? gallery[idx]['media_url']}',
                                          height: 92,
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                              if (wide) {
                                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 6, child: studentCard), const SizedBox(width: 16), Expanded(flex: 5, child: galleryCard)]);
                              }
                              return Column(children: [if (students.isNotEmpty) studentCard, if (students.isNotEmpty && gallery.isNotEmpty) const SizedBox(height: 14), if (gallery.isNotEmpty) galleryCard]);
                            },
                          ),
                        ],
                        if (item['principal_message_enabled'] == true || docs.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Builder(
                            builder: (ctx) {
                              final hasPrinc = item['principal_message_enabled'] == true && '${item['principal_message'] ?? ''}'.isNotEmpty;
                              final wide = WebsiteAvailableWidth.of(ctx) >= 600 && hasPrinc && docs.isNotEmpty;
                              final princCard = Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('From the Principal', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    const SizedBox(height: 12),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        if ('${item['principal_photo_url'] ?? ''}'.isNotEmpty) ...[
                                          WebsiteMediaImage(
                                            url: '${item['principal_photo_url']}',
                                            width: 68,
                                            height: 68,
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          const SizedBox(width: 12),
                                        ],
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              WebsiteFormattedText(
                                                text: '"${item['principal_message'] ?? ''}"',
                                                baseStyle: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: WebsiteColors.textDark, height: 1.5),
                                              ),
                                              const SizedBox(height: 8),
                                              Text('– ${item['principal_name'] ?? ''}, ${item['principal_designation'] ?? 'Principal'}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                              final docsCard = Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Downloads', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    const SizedBox(height: 10),
                                    for (final d in docs)
                                      Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: WebsiteColors.border)),
                                        child: Row(
                                          children: [
                                            const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFFDC2626), size: 22),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                '${d['file_name'] ?? d['doc_type'] ?? ''}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: WebsiteColors.navyDark),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            FilledButton(
                                              style: FilledButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6)),
                                              onPressed: () => openWebsiteDocumentUrl(context, '${d['file_url'] ?? ''}'),
                                              child: const Text('Download', style: TextStyle(fontSize: 11.5)),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              );
                              if (wide) {
                                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 6, child: princCard), const SizedBox(width: 16), Expanded(flex: 5, child: docsCard)]);
                              }
                              return Column(children: [if (hasPrinc) princCard, if (hasPrinc && docs.isNotEmpty) const SizedBox(height: 14), if (docs.isNotEmpty) docsCard]);
                            },
                          ),
                        ],
                      ],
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
                                Row(
                                  children: [
                                    const Icon(Icons.emoji_events_outlined, color: WebsiteColors.primaryBlue, size: 19),
                                    const SizedBox(width: 7),
                                    const Expanded(child: Text('Related Achievements', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                                    TextButton(onPressed: () => context.go('/news-events/achievements'), child: const Text('View All →', style: TextStyle(fontSize: 11.5))),
                                  ],
                                ),
                                const Divider(height: 12, color: WebsiteColors.border),
                                for (final r in related)
                                  InkWell(
                                    onTap: () => context.go('/news-events/achievements/${r['slug'] ?? r['id']}'),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: Row(
                                        children: [
                                          WebsiteMediaImage(url: '${r['image_url'] ?? ''}', width: 58, height: 48, borderRadius: BorderRadius.circular(8)),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('${r['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                                                Text('${r['achievement_date'] ?? ''} · ${r['achievement_level'] ?? ''}', style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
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
                                  Icon(Icons.info_outline_rounded, color: WebsiteColors.primaryBlue, size: 19),
                                  SizedBox(width: 7),
                                  Expanded(child: Text('Achievement Information', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                                ],
                              ),
                              const Divider(height: 14, color: WebsiteColors.border),
                              _InfoRow('Category', category),
                              _InfoRow('Level', '${item['achievement_level'] ?? ''}'),
                              if ('${item['class_grade'] ?? ''}'.isNotEmpty) _InfoRow('Classes', '${item['class_grade']}'),
                              _InfoRow('Date', '${item['achievement_date'] ?? ''}'),
                              if ('${item['organizer'] ?? ''}'.isNotEmpty) _InfoRow('Organizer', '${item['organizer']}'),
                              _InfoRow('Academic Session', '${item['academic_session'] ?? '2026-27'}'),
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
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [mainCol, const SizedBox(height: 22), sideCol]);
                  },
                ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 110, child: Text('$label:', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted))),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark))),
        ],
      ),
    );
  }
}
