import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_page_seo_studio.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 11 — SEO & Traffic Analytics (`/admin/website/seo`).
class WebsiteCmsSeoAnalyticsScreen extends ConsumerStatefulWidget {
  const WebsiteCmsSeoAnalyticsScreen({super.key});

  @override
  ConsumerState<WebsiteCmsSeoAnalyticsScreen> createState() => _WebsiteCmsSeoAnalyticsScreenState();
}

class _WebsiteCmsSeoAnalyticsScreenState extends ConsumerState<WebsiteCmsSeoAnalyticsScreen> {
  int _activeTab = 0;
  bool _loading = true;
  bool _auditing = false;
  bool _optimizing = false;
  String? _error;

  String _rangeDays = '30';
  String _campusId = 'all';
  Map<String, dynamic> _overview = {};
  List<Map<String, dynamic>> _pages = [];
  List<Map<String, dynamic>> _campuses = [];

  // Page SEO table search/filter/pagination
  String _seoSearch = '';
  String _seoFilter = 'all'; // all, needs_review, optimized
  String _seoCategory = 'all';
  int _seoPage = 1;
  int _seoPageSize = 10;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.getSeoOverview(days: int.tryParse(_rangeDays) ?? 30, campusId: _campusId),
        repo.listPages(),
        repo.fetchCampuses(),
      ]);
      if (mounted) {
        setState(() {
          _overview = res[0] as Map<String, dynamic>;
          _pages = res[1] as List<Map<String, dynamic>>;
          _campuses = res[2] as List<Map<String, dynamic>>;
        });
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _runAudit() async {
    setState(() => _auditing = true);
    try {
      await ref.read(websiteCmsRepositoryProvider).runSeoAudit();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('SEO health audit refreshed.')));
      }
    } finally {
      if (mounted) setState(() => _auditing = false);
    }
  }

  Future<void> _autoOptimizeMissingSeo() async {
    setState(() => _optimizing = true);
    try {
      final res = await ref.read(websiteCmsRepositoryProvider).autoOptimizeMissingSeo();
      invalidateAllPublicWebsiteProviders(ref);
      await _load();
      if (mounted) {
        final updated = (res['updated_pages'] as num?)?.toInt() ?? 0;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updated > 0
                  ? 'Auto-optimized SEO metadata & Schema for $updated pages!'
                  : 'All published pages already have SEO titles & descriptions.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Auto-optimize failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _optimizing = false);
    }
  }

  Future<void> _openPageSeoStudio(Map<String, dynamic> page) async {
    final bundle = ref.read(instituteWebsiteProvider).valueOrNull;
    final changed = await showPageSeoStudioDialog(context, ref, page: page, bundle: bundle);
    if (changed && mounted) {
      await _load();
    }
  }

  Future<void> _addKeyword() async {
    final ct = CmsTheme.of(context);
    final kwCtrl = TextEditingController();
    final catCtrl = TextEditingController(text: 'Admissions');
    final urlCtrl = TextEditingController(text: '/admissions');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ct.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Add Target SEO Keyword', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CMSFormField(label: 'Keyword / Phrase', controller: kwCtrl, required: true, hint: 'e.g. best cbse school'),
              const SizedBox(height: 8),
              CMSFormField(label: 'Category', controller: catCtrl),
              const SizedBox(height: 8),
              CMSPageDropdown(pages: _pages, valueSlugOrRoute: urlCtrl.text, label: 'Target Page', onChanged: (v) => urlCtrl.text = v ?? '/'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (kwCtrl.text.trim().isEmpty) return;
              await ref.read(websiteCmsRepositoryProvider).upsertKeyword({
                'keyword': kwCtrl.text.trim(),
                'category': catCtrl.text.trim(),
                'target_url': urlCtrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
            child: const Text('Save Keyword'),
          ),
        ],
      ),
    );
    if (ok == true) _load();
  }

  Future<void> _addRedirect() async {
    final ct = CmsTheme.of(context);
    final fromCtrl = TextEditingController();
    final toCtrl = TextEditingController(text: '/admissions');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ct.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Create URL Redirect (301)', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CMSFormField(label: 'From Path', controller: fromCtrl, required: true, hint: '/old-admission-page'),
              const SizedBox(height: 8),
              CMSPageDropdown(pages: _pages, valueSlugOrRoute: toCtrl.text, label: 'Destination Page', onChanged: (v) => toCtrl.text = v ?? '/'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (fromCtrl.text.trim().isEmpty) return;
              await ref.read(websiteCmsRepositoryProvider).upsertRedirect({
                'from_path': fromCtrl.text.trim(),
                'to_path': toCtrl.text.trim(),
                'status_code': 301,
              });
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
            child: const Text('Save Redirect'),
          ),
        ],
      ),
    );
    if (ok == true) _load();
  }

  List<Map<String, dynamic>> get _filteredSeoPages {
    return _pages.where((p) {
      final score = (p['seo_score'] as num?)?.toInt() ?? 0;
      if (_seoFilter == 'optimized' && score < 80) return false;
      if (_seoFilter == 'needs_review' && score >= 80) return false;
      if (_seoCategory != 'all' && (p['page_group'] ?? 'custom').toString() != _seoCategory) return false;
      if (_seoSearch.trim().isNotEmpty) {
        final q = _seoSearch.trim().toLowerCase();
        final t = (p['title'] ?? '').toString().toLowerCase();
        final s = (p['slug'] ?? '').toString().toLowerCase();
        final st = (p['seo_title'] ?? '').toString().toLowerCase();
        if (!t.contains(q) && !s.contains(q) && !st.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _load);

    final ct = CmsTheme.of(context);
    final audit = (_overview['audit'] as Map?)?.cast<String, dynamic>() ?? const {};
    final summary = (audit['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
    final issues = (audit['issues'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final analytics = (_overview['analytics'] as Map?)?.cast<String, dynamic>() ?? const {};
    final topPages = (analytics['top_pages'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final devices = (analytics['devices'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final series = (analytics['traffic_series'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final redirects = (_overview['redirects'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final keywords = (_overview['keywords'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    final hasTraffic = series.any((p) => ((p['views'] as num?)?.toInt() ?? 0) > 0);
    final score = ((audit['score'] as num?)?.toInt() ?? 0).clamp(0, 100);
    final filteredSeo = _filteredSeoPages;
    final pagedSeo = filteredSeo.skip((_seoPage - 1) * _seoPageSize).take(_seoPageSize).toList();
    final optimizedCount = _pages.where((p) => ((p['seo_score'] as num?)?.toInt() ?? 0) >= 80).length;
    final needsAttentionCount = _pages.length - optimizedCount;

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.query_stats_rounded,
            title: 'Website CMS – SEO & Analytics',
            subtitle: 'Track live visitors, optimize page metadata, manage redirects & run health audits.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('SEO & Analytics', null)],
            actions: [
              CMSLookupDropdown(
                lookupKey: 'CMS_ANALYTICS_RANGE',
                value: _rangeDays,
                width: 155,
                onChanged: (v) {
                  _rangeDays = v ?? '30';
                  _load();
                },
              ),
              CMSCampusDropdown(
                campuses: _campuses,
                value: _campusId,
                width: 165,
                onChanged: (v) {
                  _campusId = v ?? 'all';
                  _load();
                },
              ),
              ElevatedButton.icon(
                onPressed: _auditing ? null : _runAudit,
                icon: const Icon(Icons.health_and_safety_outlined, size: 17),
                label: Text(_auditing ? 'Auditing...' : 'Run SEO Audit'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),

          LayoutBuilder(
            builder: (_, c) {
              final cols = c.maxWidth >= 980 ? 6 : 2;
              const sp = 12.0;
              final w = (c.maxWidth - sp * (cols - 1)) / cols;
              final avgSec = (analytics['avg_session_duration_sec'] as num?)?.toDouble() ?? 0;
              final bouncePct = (analytics['bounce_rate_pct'] as num?)?.toDouble() ?? 0;
              return Wrap(
                spacing: sp,
                runSpacing: sp,
                children: [
                  SizedBox(width: w, child: CMSStatCard(label: 'SEO Health Score', value: '$score / 100', icon: Icons.verified_outlined, accent: CmsColors.emerald, tint: const Color(0xFFECFDF5))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Page Views', value: '${analytics['total_views'] ?? 0}', icon: Icons.visibility_outlined, accent: ct.primary, tint: const Color(0xFFEEF4FF))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Unique Visitors', value: '${analytics['unique_visitors'] ?? 0}', icon: Icons.people_outline_rounded, accent: CmsColors.purple, tint: const Color(0xFFF5F3FF))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Avg. Duration', value: '${avgSec.toStringAsFixed(0)}s', icon: Icons.timer_outlined, accent: const Color(0xFF0EA5E9), tint: const Color(0xFFF0F9FF))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Bounce Rate', value: '${bouncePct.toStringAsFixed(0)}%', icon: Icons.trending_down_rounded, accent: CmsColors.amber, tint: const Color(0xFFFFFBEB))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Published URLs', value: '${summary['published_pages'] ?? _pages.length}', icon: Icons.public_rounded, accent: const Color(0xFF0284C7), tint: const Color(0xFFE0F2FE))),
                ],
              );
            },
          ),
          const SizedBox(height: 14),

          CMSPillTabBar(
            selectedIndex: _activeTab,
            onSelected: (i) => setState(() => _activeTab = i),
            tabs: [
              ('Overview & Traffic', Icons.show_chart_rounded, null),
              ('Page SEO', Icons.article_outlined, '${_pages.length}'),
              ('Keywords', Icons.key_outlined, '${keywords.length}'),
              ('Redirects & Sitemap', Icons.alt_route_rounded, '${redirects.length}'),
              ('Health Checks', Icons.fact_check_outlined, '${issues.length}'),
            ],
          ),
          const SizedBox(height: 14),

          if (_activeTab == 0)
            LayoutBuilder(
              builder: (_, c) {
                final wide = c.maxWidth >= 980;
                final leftCol = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSSectionCard(
                      title: 'Website Traffic (Last $_rangeDays Days)',
                      icon: Icons.show_chart_rounded,
                      child: !hasTraffic
                          ? const CMSEmptyState(icon: Icons.analytics_outlined, title: 'No live visitor events in selected range', message: 'Real analytics appear here automatically from public website page views.')
                          : SizedBox(
                              height: 220,
                              child: LineChart(
                                LineChartData(
                                  gridData: FlGridData(show: true, getDrawingHorizontalLine: (_) => FlLine(color: ct.border, strokeWidth: 1)),
                                  borderData: FlBorderData(show: false),
                                  titlesData: const FlTitlesData(show: false),
                                  lineBarsData: [
                                    LineChartBarData(
                                      isCurved: true,
                                      color: ct.primary,
                                      barWidth: 3,
                                      belowBarData: BarAreaData(show: true, color: ct.primary.withValues(alpha: 0.14)),
                                      spots: [
                                        for (int i = 0; i < series.length; i++)
                                          FlSpot(i.toDouble(), ((series[i]['views'] as num?)?.toDouble() ?? 0)),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (_, inner) {
                        final twoCol = inner.maxWidth >= 620;
                        final topCard = CMSSectionCard(
                          title: 'Top Pages by Traffic',
                          icon: Icons.trending_up_rounded,
                          child: topPages.isEmpty
                              ? Text('No page views recorded yet.', style: TextStyle(color: ct.textMuted))
                              : Column(
                                  children: topPages
                                      .take(8)
                                      .map((p) => ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            title: Text((p['page_path'] ?? '/').toString(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                                            trailing: Text('${p['views']} views', style: TextStyle(fontWeight: FontWeight.w800, color: ct.primary)),
                                          ))
                                      .toList(),
                                ),
                        );
                        final devCard = CMSSectionCard(
                          title: 'Device Breakdown',
                          icon: Icons.devices_rounded,
                          child: devices.isEmpty
                              ? Text('No device telemetry recorded yet.', style: TextStyle(color: ct.textMuted))
                              : Column(
                                  children: devices
                                      .map((d) => ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            title: Text((d['device_type'] ?? 'desktop').toString().toUpperCase(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                                            trailing: Text('${d['count']}', style: TextStyle(fontWeight: FontWeight.w800, color: ct.textDark)),
                                          ))
                                      .toList(),
                                ),
                        );
                        if (twoCol) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [Expanded(child: topCard), const SizedBox(width: 14), Expanded(child: devCard)],
                          );
                        }
                        return Column(children: [topCard, const SizedBox(height: 14), devCard]);
                      },
                    ),
                  ],
                );

                final rightCol = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSSectionCard(
                      title: 'SEO Health Score',
                      icon: Icons.verified_user_outlined,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 110,
                            height: 110,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                PieChart(
                                  PieChartData(
                                    startDegreeOffset: -90,
                                    sectionsSpace: 0,
                                    centerSpaceRadius: 36,
                                    sections: [
                                      PieChartSectionData(value: score.toDouble(), color: ct.primary, radius: 14, showTitle: false),
                                      PieChartSectionData(value: (100 - score).toDouble().clamp(0, 100), color: ct.border, radius: 14, showTitle: false),
                                    ],
                                  ),
                                ),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('$score', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: ct.heading)),
                                    Text('/100', style: TextStyle(fontSize: 11, color: ct.textMuted)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _checkRow(ct, 'XML Sitemap Active', true),
                                _checkRow(ct, 'Optimized Pages ($optimizedCount)', optimizedCount > 0),
                                _checkRow(ct, 'Needs Metadata ($needsAttentionCount)', needsAttentionCount == 0),
                                _checkRow(ct, 'Clean Redirects (${redirects.length})', true),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    CMSSectionCard(
                      title: 'SEO Quick Actions',
                      icon: Icons.bolt_rounded,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton.icon(onPressed: _auditing ? null : _runAudit, icon: const Icon(Icons.health_and_safety_outlined, size: 16), label: const Text('Run Full SEO Audit')),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(onPressed: () => openWebsiteDocumentUrl(context, '/api/v1/public/sitemap.xml'), icon: const Icon(Icons.account_tree_outlined, size: 16), label: const Text('Open XML Sitemap')),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(onPressed: () => setState(() => _activeTab = 1), icon: const Icon(Icons.edit_note_rounded, size: 16), label: Text('Review Page SEO ($needsAttentionCount)')),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(onPressed: _addRedirect, icon: const Icon(Icons.alt_route_rounded, size: 16), label: const Text('Add 301 Redirect')),
                        ],
                      ),
                    ),
                  ],
                );

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 7, child: leftCol),
                      const SizedBox(width: 14),
                      SizedBox(width: 340, child: rightCol),
                    ],
                  );
                }
                return Column(children: [leftCol, const SizedBox(height: 14), rightCol]);
              },
            )
          else if (_activeTab == 1)
            Builder(
              builder: (_) {
                final avgScore = _pages.isEmpty
                    ? 0
                    : (_pages.fold<int>(0, (acc, p) => acc + ((p['seo_score'] as num?)?.toInt() ?? 0)) / _pages.length).round();
                final missingOgCount = _pages.where((p) {
                  final og = (p['og_image_url'] ?? '').toString().trim();
                  final hero = (p['hero_image_url'] ?? '').toString().trim();
                  return og.isEmpty && hero.isEmpty;
                }).length;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (_, c) {
                        final cols = c.maxWidth >= 900 ? 4 : 2;
                        const sp = 12.0;
                        final w = (c.maxWidth - sp * (cols - 1)) / cols;
                        return Wrap(
                          spacing: sp,
                          runSpacing: sp,
                          children: [
                            SizedBox(width: w, child: CMSStatCard(label: 'Average Page SEO Score', value: '$avgScore / 100', icon: Icons.speed_rounded, accent: ct.primary, tint: const Color(0xFFEEF4FF))),
                            SizedBox(width: w, child: CMSStatCard(label: 'Optimized Pages (>=80)', value: '$optimizedCount', icon: Icons.check_circle_outline, accent: CmsColors.emerald, tint: const Color(0xFFECFDF5))),
                            SizedBox(width: w, child: CMSStatCard(label: 'Needs Review (<80)', value: '$needsAttentionCount', icon: Icons.warning_amber_rounded, accent: CmsColors.amber, tint: const Color(0xFFFFFBEB))),
                            SizedBox(width: w, child: CMSStatCard(label: 'Missing Social Image', value: '$missingOgCount', icon: Icons.image_not_supported_outlined, accent: CmsColors.rose, tint: const Color(0xFFFFF1F2))),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    CMSSectionCard(
                      padding: const EdgeInsets.all(12),
                      child: CMSFilterBar(
                        trailing: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _seoFilterChip(ct, 'all', 'All (${_pages.length})'),
                              _seoFilterChip(ct, 'needs_review', 'Needs Review ($needsAttentionCount)'),
                              _seoFilterChip(ct, 'optimized', 'Optimized ($optimizedCount)'),
                              ElevatedButton.icon(
                                onPressed: _optimizing ? null : _autoOptimizeMissingSeo,
                                icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                                label: Text(_optimizing ? 'Optimizing...' : 'Auto-Optimize Missing SEO', style: const TextStyle(fontSize: 12)),
                                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                              ),
                            ],
                          ),
                        ],
                        children: [
                          CMSSearchField(
                            width: 240,
                            hint: 'Search title, slug, meta...',
                            onChanged: (q) => setState(() {
                              _seoSearch = q;
                              _seoPage = 1;
                            }),
                          ),
                          CMSLookupDropdown(
                            lookupKey: 'CMS_PAGE_CATEGORY',
                            value: _seoCategory,
                            includeAllOption: true,
                            allLabel: 'All Categories',
                            width: 175,
                            onChanged: (v) => setState(() {
                              _seoCategory = v ?? 'all';
                              _seoPage = 1;
                            }),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    CMSDataTable(
                      columns: const ['Page', 'Slug', 'SEO Title & Meta', 'OG & Schema', 'SEO Score', 'Issues', 'Robots', 'Actions'],
                      totalCount: filteredSeo.length,
                      page: _seoPage,
                      pageSize: _seoPageSize,
                      onPageChanged: (p) => setState(() => _seoPage = p),
                      onPageSizeChanged: (ps) => setState(() {
                        _seoPageSize = ps;
                        _seoPage = 1;
                      }),
                      rows: pagedSeo.map((p) {
                        final pScore = (p['seo_score'] as num?)?.toInt() ?? 0;
                        final pIssues = (p['seo_issues_count'] as num?)?.toInt() ?? 0;
                        final sTitle = (p['seo_title'] ?? '').toString().trim();
                        final sDesc = (p['seo_description'] ?? '').toString().trim();
                        final ogImg = (p['og_image_url'] ?? p['hero_image_url'] ?? '').toString().trim();
                        final jsonLd = p['json_ld'];
                        final hasSchema = jsonLd is Map && jsonLd.isNotEmpty;
                        final slug = (p['slug'] ?? '').toString();
                        final cat = (p['page_group'] ?? 'custom').toString();

                        return [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text((p['title'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                              Text(cat.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: ct.textMuted)),
                            ],
                          ),
                          Text(slug == 'home' ? '/' : '/$slug', style: TextStyle(fontSize: 12, color: ct.primary, fontWeight: FontWeight.w600)),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 250),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  sTitle.isEmpty ? '— Missing SEO Title —' : sTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: sTitle.isEmpty ? CmsColors.amber : ct.heading),
                                ),
                                Text(
                                  sDesc.isEmpty ? 'No meta description set' : sDesc,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: ct.textMuted),
                                ),
                              ],
                            ),
                          ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _miniTag(ct, ogImg.isNotEmpty ? 'OG Image' : 'No OG', ogImg.isNotEmpty),
                              _miniTag(ct, hasSchema ? 'JSON-LD' : 'No Schema', hasSchema),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CMSStatusBadge(status: pScore >= 80 ? 'optimized' : 'needs_review'),
                              const SizedBox(width: 6),
                              Text('$pScore/100', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: pScore >= 80 ? CmsColors.emerald : CmsColors.amber)),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: (pIssues == 0 ? CmsColors.emerald : CmsColors.rose).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              pIssues == 0 ? '0 issues' : '$pIssues issue${pIssues == 1 ? '' : 's'}',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: pIssues == 0 ? CmsColors.emerald : CmsColors.rose),
                            ),
                          ),
                          Text((p['robots_directive'] ?? 'index, follow').toString(), style: TextStyle(fontSize: 11.5, color: ct.textDark)),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ElevatedButton.icon(
                                onPressed: () => _openPageSeoStudio(p),
                                icon: const Icon(Icons.travel_explore_rounded, size: 14),
                                label: const Text('SEO Studio', style: TextStyle(fontSize: 11.5)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: ct.primary,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  minimumSize: const Size(0, 32),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: 'Open Visual Page Builder',
                                icon: Icon(Icons.dashboard_customize_outlined, size: 17, color: ct.textDark),
                                onPressed: () => context.go('/admin/website/builder/${p['id']}'),
                              ),
                              IconButton(
                                tooltip: 'Preview Public Page',
                                icon: Icon(Icons.open_in_new_rounded, size: 16, color: ct.textMuted),
                                onPressed: () => openWebsiteDocumentUrl(context, slug == 'home' ? '/' : '/$slug'),
                              ),
                            ],
                          ),
                        ];
                      }).toList(),
                    ),
                  ],
                );
              },
            )
          else if (_activeTab == 2)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton.icon(
                    onPressed: _addKeyword,
                    icon: const Icon(Icons.add),
                    label: const Text('Add Target Keyword'),
                    style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                  ),
                ),
                const SizedBox(height: 10),
                if (keywords.isEmpty)
                  const CMSEmptyState(icon: Icons.key_outlined, title: 'No target keywords added', message: 'Add target search keywords per page. Connect Google Search Console in CMS Settings to sync impressions & clicks.')
                else
                  CMSDataTable(
                    columns: const ['Keyword', 'Category', 'Target Page', 'Impressions', 'Clicks', 'Actions'],
                    totalCount: keywords.length,
                    page: 1,
                    pageSize: 50,
                    onPageChanged: (_) {},
                    rows: keywords.map((k) => [
                          Text((k['keyword'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                          Text((k['category'] ?? '').toString(), style: TextStyle(color: ct.textDark)),
                          Text((k['target_url'] ?? '/').toString(), style: TextStyle(color: ct.primary)),
                          Text(k['impressions'] != null ? '${k['impressions']}' : 'Search Console not synced', style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                          Text(k['clicks'] != null ? '${k['clicks']}' : '—', style: TextStyle(color: ct.textDark)),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: CmsColors.rose, size: 18),
                            onPressed: () async {
                              await ref.read(websiteCmsRepositoryProvider).deleteKeyword(k['id'].toString());
                              _load();
                            },
                          ),
                        ]).toList(),
                  ),
              ],
            )
          else if (_activeTab == 3)
            Builder(
              builder: (_) {
                final bundle = ref.read(instituteWebsiteProvider).valueOrNull;
                final instName = (bundle?.displayBrandName.trim().isNotEmpty == true)
                    ? bundle!.displayBrandName
                    : (bundle?.institute.name ?? 'Institute Portal');
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSSectionCard(
                      title: 'Knowledge Graph & Search Crawlers Profile',
                      icon: Icons.hub_outlined,
                      trailing: OutlinedButton.icon(
                        onPressed: () => context.go('/admin/website/settings'),
                        icon: const Icon(Icons.settings_outlined, size: 15),
                        label: const Text('Configure GA4 & GSC'),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Google Knowledge Graph identity & automated crawler endpoints for $instName:',
                            style: TextStyle(fontSize: 12.5, color: ct.textMuted),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              _miniTag(ct, 'Schema: EducationalOrganization', true),
                              _miniTag(ct, 'XML Sitemap: ${summary['published_pages'] ?? _pages.length} URLs', true),
                              _miniTag(ct, 'Robots: index, follow', true),
                              _miniTag(ct, '301 Redirects: ${redirects.length} active', redirects.isNotEmpty),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => openWebsiteDocumentUrl(context, '/sitemap.xml'),
                                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                label: const Text('Open Sitemap XML'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => openWebsiteDocumentUrl(context, '/robots.txt'),
                                icon: const Icon(Icons.smart_toy_outlined, size: 16),
                                label: const Text('Open robots.txt'),
                              ),
                              ElevatedButton.icon(
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  try {
                                    final rep = await ref.read(websiteCmsRepositoryProvider).pingIndexNow();
                                    messenger.showSnackBar(SnackBar(content: Text('IndexNow Ping: ${rep['status'] ?? 'Submitted'}')));
                                  } catch (e) {
                                    messenger.showSnackBar(SnackBar(content: Text('IndexNow error: $e')));
                                  }
                                },
                                icon: const Icon(Icons.bolt_rounded, size: 16),
                                label: const Text('Notify Google & Bing (IndexNow)'),
                                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ElevatedButton.icon(
                        onPressed: _addRedirect,
                        icon: const Icon(Icons.add),
                        label: const Text('Add Redirect'),
                        style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (redirects.isEmpty)
                      const CMSEmptyState(icon: Icons.alt_route_rounded, title: 'No redirects configured', message: 'Create 301/302 URL redirects whenever you rename or retire old pages.')
                    else
                      CMSDataTable(
                        columns: const ['From Path', 'To Path', 'Code', 'Action'],
                        totalCount: redirects.length,
                        page: 1,
                        pageSize: 50,
                        onPageChanged: (_) {},
                        rows: redirects.map((r) => [
                              Text((r['from_path'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                              Text((r['to_path'] ?? '/').toString(), style: TextStyle(color: ct.primary)),
                              Text('${r['status_code'] ?? 301}', style: TextStyle(color: ct.textDark)),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: CmsColors.rose, size: 18),
                                onPressed: () async {
                                  await ref.read(websiteCmsRepositoryProvider).deleteRedirect(r['id'].toString());
                                  _load();
                                },
                              ),
                            ]).toList(),
                      ),
                  ],
                );
              },
            )
          else
            CMSSectionCard(
              title: 'SEO Audit Diagnostics (Score: $score / 100)',
              icon: Icons.fact_check_outlined,
              child: issues.isEmpty
                  ? const CMSEmptyState(icon: Icons.verified_rounded, title: 'No SEO Issues Found', message: 'Published pages, alt texts, navigation links & XML sitemap passed all checks!')
                  : Column(
                      children: [
                        for (int i = 0; i < issues.length; i++) ...[
                          if (i > 0) Divider(color: ct.border),
                          ListTile(
                            leading: Icon(issues[i]['severity'] == 'error' ? Icons.error_outline : Icons.warning_amber_rounded, color: issues[i]['severity'] == 'error' ? CmsColors.rose : CmsColors.amber),
                            title: Text((issues[i]['check'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                            subtitle: Text((issues[i]['message'] ?? '').toString(), style: TextStyle(color: ct.textMuted)),
                            trailing: CMSStatusBadge(status: '${issues[i]['count']}'),
                          ),
                        ],
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _seoFilterChip(CmsTheme ct, String key, String label) {
    final active = _seoFilter == key;
    return InkWell(
      onTap: () => setState(() {
        _seoFilter = key;
        _seoPage = 1;
      }),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active ? ct.primary : ct.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? ct.primary : ct.border),
        ),
        child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: active ? Colors.white : ct.textDark)),
      ),
    );
  }

  Widget _miniTag(CmsTheme ct, String text, bool ok) {
    final c = ok ? CmsColors.emerald : CmsColors.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(text, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c)),
    );
  }

  Widget _checkRow(CmsTheme ct, String text, bool ok) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            Icon(ok ? Icons.check_circle_rounded : Icons.warning_amber_rounded, size: 15, color: ok ? CmsColors.emerald : CmsColors.amber),
            const SizedBox(width: 7),
            Expanded(child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark))),
          ],
        ),
      );
}
