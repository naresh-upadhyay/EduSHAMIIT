import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 1 — Central Website CMS Dashboard (`/admin/website`).
class WebsiteCmsDashboardScreen extends ConsumerStatefulWidget {
  const WebsiteCmsDashboardScreen({super.key});

  @override
  ConsumerState<WebsiteCmsDashboardScreen> createState() => _WebsiteCmsDashboardScreenState();
}

class _WebsiteCmsDashboardScreenState extends ConsumerState<WebsiteCmsDashboardScreen> {
  bool _loading = true;
  bool _runningSeo = false;
  bool _purgingCache = false;
  String? _error;
  Map<String, dynamic> _data = {};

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
      final res = await repo.getDashboardFull(days: 30);
      if (mounted) setState(() => _data = res);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _purgeCache() async {
    if (_purgingCache) return;
    setState(() => _purgingCache = true);
    try {
      final res = await ref.read(websiteCmsRepositoryProvider).clearWebsiteCache();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${res['message'] ?? 'Public website cache cleared & re-warmed.'}'),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Clear cache failed: $e'), backgroundColor: const Color(0xFFEF4444)),
        );
      }
    } finally {
      if (mounted) setState(() => _purgingCache = false);
    }
  }

  Future<void> _runSeoCheck() async {
    setState(() => _runningSeo = true);
    try {
      await ref.read(websiteCmsRepositoryProvider).runSeoAudit();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('SEO health check completed.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('SEO audit failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _runningSeo = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _load);

    final ct = CmsTheme.of(context);
    final stats = (_data['stats'] as Map?)?.cast<String, dynamic>() ?? const {};
    final overview = (_data['overview'] as Map?)?.cast<String, dynamic>() ?? const {};
    final sections = (_data['section_breakdown'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final traffic = (_data['traffic_series'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final activity = (_data['recent_activity'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final enquiries = (_data['recent_enquiries'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    final hasVisits = traffic.any((t) => ((t['views'] as num?)?.toInt() ?? 0) > 0);
    final totalPages = (stats['total_pages'] as num?)?.toInt() ?? 0;

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.web_rounded,
            title: 'Website CMS – Dashboard',
            subtitle: 'Manage, customize and monitor your institute\'s public website.',
            actions: [
              OutlinedButton.icon(
                onPressed: _purgingCache ? null : _purgeCache,
                icon: _purgingCache
                    ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cleaning_services_rounded, size: 16),
                label: Text(_purgingCache ? 'Clearing...' : 'Clear Cache'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/'),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Preview Website'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/admin/website/builder'),
                icon: const Icon(Icons.edit_note_rounded, size: 17),
                label: const Text('Edit Homepage'),
              ),
              ElevatedButton.icon(
                onPressed: () => context.go('/admin/website/pages?create=1'),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create Page'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Top 6 KPI Stat Cards
          LayoutBuilder(
            builder: (_, c) {
              final cols = c.maxWidth >= 1150 ? 6 : (c.maxWidth >= 700 ? 3 : 2);
              const spacing = 12.0;
              final itemW = (c.maxWidth - spacing * (cols - 1)) / cols;
              final items = [
                CMSStatCard(label: 'Total Pages', value: '${stats['total_pages'] ?? 0}', icon: Icons.layers_outlined, accent: CmsColors.primary, tint: const Color(0xFFEEF4FF), onTap: () => context.go('/admin/website/pages')),
                CMSStatCard(label: 'Published', value: '${stats['published_pages'] ?? 0}', icon: Icons.check_circle_outline, accent: CmsColors.emerald, tint: const Color(0xFFECFDF5), onTap: () => context.go('/admin/website/pages')),
                CMSStatCard(label: 'Drafts', value: '${stats['draft_pages'] ?? 0}', icon: Icons.edit_document, accent: CmsColors.purple, tint: const Color(0xFFF5F3FF), onTap: () => context.go('/admin/website/pages')),
                CMSStatCard(label: 'Pending Reviews', value: '${stats['in_review_pages'] ?? 0}', icon: Icons.pending_actions_rounded, accent: CmsColors.amber, tint: const Color(0xFFFFFBEB), onTap: () => context.go('/admin/website/pages')),
                CMSStatCard(label: 'Media Assets', value: '${stats['media_count'] ?? 0}', icon: Icons.photo_library_outlined, accent: const Color(0xFF0284C7), tint: const Color(0xFFE0F2FE), onTap: () => context.go('/admin/website/media')),
                CMSStatCard(label: 'Website Enquiries', value: '${stats['total_enquiries'] ?? 0}', icon: Icons.mail_outline_rounded, accent: const Color(0xFFDB2777), tint: const Color(0xFFFCE7F3), onTap: () => context.go('/admin/website/forms')),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: items.map((w) => SizedBox(width: itemW, child: w)).toList(),
              );
            },
          ),
          const SizedBox(height: 16),

          // Main 2-column Dashboard Grid
          LayoutBuilder(
            builder: (_, c) {
              final wide = c.maxWidth >= 980;
              final leftCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    title: 'Website Overview',
                    icon: Icons.public_rounded,
                    trailing: OutlinedButton.icon(
                      onPressed: () => context.go('/admin/website/builder'),
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Edit Homepage', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                    ),
                    child: Wrap(
                      spacing: 18,
                      runSpacing: 14,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          width: 240,
                          height: 142,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: CmsColors.border),
                            gradient: const LinearGradient(colors: [Color(0xFF0B3A82), Color(0xFF1D63DC)]),
                          ),
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  WebsiteMediaImage(
                                    url: (overview['logo_url'] ?? '').toString(),
                                    fallbackAsset: 'brand_crest_logo.png',
                                    width: 34,
                                    height: 34,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      (overview['website_name'] ?? 'Public Website').toString(),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5),
                                    ),
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 6,
                                children: [
                                  CMSStatusBadge(status: (overview['status'] ?? 'Published').toString()),
                                  TextButton.icon(
                                    onPressed: () => openWebsiteLivePreview(context, 'home'),
                                    icon: const Icon(Icons.visibility_rounded, size: 14, color: Colors.white),
                                    label: const Text('Live Preview', style: TextStyle(color: Colors.white, fontSize: 11.5)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 250, maxWidth: 420),
                          child: Column(
                            children: [
                              _kvRow('Website Name', (overview['website_name'] ?? 'Not configured').toString()),
                              _kvRow('Current Homepage', '${overview['homepage_title'] ?? 'Home'} (${overview['homepage_slug'] ?? '/'})'),
                              _kvRow('Active Theme', (overview['active_theme'] ?? 'Institutional Blue').toString()),
                              _kvRow('Academic Session', (overview['academic_session'] ?? '2026-27').toString()),
                              _kvRow('Last Modified', _fmtTs(overview['last_modified_at'])),
                              _kvRow('Last Published', _fmtTs(overview['last_published_at'])),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Content Breakdown Donut + Traffic Chart
                  LayoutBuilder(
                    builder: (_, inner) {
                      final split = inner.maxWidth >= 680;
                      final donutCard = CMSSectionCard(
                        title: 'Content by Section',
                        icon: Icons.pie_chart_outline_rounded,
                        child: sections.isEmpty
                            ? const CMSEmptyState(icon: Icons.pie_chart_outline, title: 'No pages yet', message: 'Create your first page to see section breakdown.')
                            : Row(
                                children: [
                                  SizedBox(
                                    width: 120,
                                    height: 120,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        PieChart(
                                          PieChartData(
                                            sectionsSpace: 2,
                                            centerSpaceRadius: 34,
                                            sections: _donutSections(sections),
                                          ),
                                        ),
                                        Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text('$totalPages', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: ct.heading)),
                                            Text('Pages', style: TextStyle(fontSize: 10.5, color: ct.textMuted)),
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
                                        for (int i = 0; i < math.min(sections.length, 6); i++)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 5),
                                            child: Row(
                                              children: [
                                                Container(width: 9, height: 9, decoration: BoxDecoration(color: _palette[i % _palette.length], shape: BoxShape.circle)),
                                                const SizedBox(width: 7),
                                                Expanded(child: Text(_prettyGroup(sections[i]['page_group']), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark))),
                                                Text('${sections[i]['count']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ct.heading)),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      );

                      final trafficCard = CMSSectionCard(
                        title: 'Website Traffic (Last 30 Days)',
                        icon: Icons.bar_chart_rounded,
                        trailing: TextButton(
                          onPressed: () => context.go('/admin/website/seo'),
                          child: const Text('View Analytics →', style: TextStyle(fontSize: 12)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 16,
                              runSpacing: 6,
                              children: [
                                _miniMetric('Visitors', '${stats['total_visitors'] ?? 0}'),
                                _miniMetric('Unique', '${stats['unique_visitors'] ?? 0}'),
                                _miniMetric('Page Views', '${stats['page_views'] ?? 0}'),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (!hasVisits)
                              Container(
                                height: 112,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10)),
                                child: Text(
                                  'Live traffic telemetry will populate automatically as visitors browse your public pages.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12, color: ct.textMuted),
                                ),
                              )
                            else
                              SizedBox(
                                height: 125,
                                child: BarChart(
                                  BarChartData(
                                    gridData: const FlGridData(show: false),
                                    borderData: FlBorderData(show: false),
                                    titlesData: const FlTitlesData(show: false),
                                    barGroups: [
                                      for (int i = 0; i < traffic.length; i++)
                                        BarChartGroupData(
                                          x: i,
                                          barRods: [
                                            BarChartRodData(
                                              toY: ((traffic[i]['views'] as num?)?.toDouble() ?? 0),
                                              color: CmsColors.primary,
                                              width: 7,
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );

                      if (split) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: donutCard),
                            const SizedBox(width: 16),
                            Expanded(child: trafficCard),
                          ],
                        );
                      }
                      return Column(children: [donutCard, const SizedBox(height: 16), trafficCard]);
                    },
                  ),
                  const SizedBox(height: 16),

                  // Quick Access Cards for all 9 functional destinations
                  CMSSectionCard(
                    title: 'Quick Access Modules',
                    icon: Icons.grid_view_rounded,
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _quickModuleBtn('Pages', Icons.description_outlined, '/admin/website/pages'),
                        _quickModuleBtn('Page Builder', Icons.dashboard_customize_outlined, '/admin/website/builder'),
                        _quickModuleBtn('Content Management', Icons.article_outlined, '/admin/website/content'),
                        _quickModuleBtn('Media Library', Icons.photo_library_outlined, '/admin/website/media'),
                        _quickModuleBtn('Navigation & Menus', Icons.menu_open_rounded, '/admin/website/navigation'),
                        _quickModuleBtn('Theme & Branding', Icons.palette_outlined, '/admin/website/theme'),
                        _quickModuleBtn('Forms & Enquiries', Icons.dynamic_form_outlined, '/admin/website/forms'),
                        _quickModuleBtn('SEO & Analytics', Icons.query_stats_rounded, '/admin/website/seo'),
                        _quickModuleBtn('Settings', Icons.settings_outlined, '/admin/website/settings'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Recent Activity
                  CMSSectionCard(
                    title: 'Recent Activity',
                    icon: Icons.history_rounded,
                    trailing: TextButton(onPressed: () => context.go('/admin/website/settings?tab=7'), child: const Text('View All →', style: TextStyle(fontSize: 12))),
                    child: activity.isEmpty
                        ? Text('No recent CMS edits recorded yet.', style: TextStyle(fontSize: 12.5, color: ct.textMuted))
                        : Column(
                            children: activity
                                .map((a) => Padding(
                                      padding: const EdgeInsets.only(bottom: 10),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.check_circle_rounded, size: 16, color: CmsColors.emerald),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              '${a['action']}: ${a['resource']}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: ct.textDark),
                                            ),
                                          ),
                                          Text(_fmtTs(a['created_at']), style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                                        ],
                                      ),
                                    ))
                                .toList(),
                          ),
                  ),
                ],
              );

              final rightCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    title: 'Quick Actions',
                    icon: Icons.bolt_rounded,
                    child: GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 2.1,
                      children: [
                        _qaTile('Edit Homepage', Icons.home_work_outlined, () => context.go('/admin/website/builder')),
                        _qaTile('Create Page', Icons.add_box_outlined, () => context.go('/admin/website/pages?create=1')),
                        _qaTile('Add News', Icons.newspaper_rounded, () => context.go('/admin/website/content')),
                        _qaTile('Upload Media', Icons.cloud_upload_outlined, () => context.go('/admin/website/media')),
                        _qaTile('Manage Menu', Icons.menu_rounded, () => context.go('/admin/website/navigation')),
                        _qaTile('Change Theme', Icons.palette_outlined, () => context.go('/admin/website/theme')),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  CMSSectionCard(
                    title: 'Website Health & SEO',
                    icon: Icons.verified_user_outlined,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _statusRow('Sitemap Pages', '${overview['sitemap_count'] ?? 0} published URLs'),
                        _statusRow('SEO Health Score', overview['seo_score'] != null ? '${overview['seo_score']} / 100' : 'Not audited yet'),
                        _statusRow('Last Audited', _fmtTs(overview['seo_audited_at'])),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _runningSeo ? null : _runSeoCheck,
                          icon: const Icon(Icons.search_rounded, size: 16),
                          label: Text(_runningSeo ? 'Auditing...' : 'Run SEO Check'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  CMSSectionCard(
                    title: 'Recent Enquiries',
                    icon: Icons.support_agent_rounded,
                    trailing: TextButton(onPressed: () => context.go('/admin/website/forms'), child: const Text('View All →', style: TextStyle(fontSize: 12))),
                    child: enquiries.isEmpty
                        ? Text('No public website enquiries received yet.', style: TextStyle(fontSize: 12.5, color: ct.textMuted))
                        : Column(
                            children: enquiries
                                .map((e) => InkWell(
                                      onTap: () => context.go('/admin/website/forms?enquiry=${e['id']}'),
                                      child: Padding(
                                        padding: const EdgeInsets.only(bottom: 10),
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 16,
                                              backgroundColor: ct.primary.withValues(alpha: 0.16),
                                              child: Text(
                                                ((e['full_name'] ?? 'V').toString().trim().isNotEmpty ? (e['full_name'] ?? 'V').toString().trim()[0] : 'V').toUpperCase(),
                                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ct.primary),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text((e['full_name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ct.textDark)),
                                                  Text((e['subject'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                                                ],
                                              ),
                                            ),
                                            CMSStatusBadge(status: (e['status'] ?? 'new').toString()),
                                          ],
                                        ),
                                      ),
                                    ))
                                .toList(),
                          ),
                  ),
                ],
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 7, child: leftCol),
                    const SizedBox(width: 16),
                    Expanded(flex: 4, child: rightCol),
                  ],
                );
              }
              return Column(children: [leftCol, const SizedBox(height: 16), rightCol]);
            },
          ),
        ],
      ),
    );
  }

  static const _palette = [CmsColors.primary, CmsColors.emerald, CmsColors.amber, CmsColors.purple, Color(0xFF0284C7), Color(0xFF64748B)];

  List<PieChartSectionData> _donutSections(List<Map<String, dynamic>> items) {
    return [
      for (int i = 0; i < math.min(items.length, 6); i++)
        PieChartSectionData(
          value: ((items[i]['count'] as num?)?.toDouble() ?? 1).clamp(1, 9999),
          color: _palette[i % _palette.length],
          radius: 16,
          showTitle: false,
        ),
    ];
  }

  Widget _kvRow(String k, String v) {
    final ct = CmsTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          SizedBox(width: 130, child: Text(k, style: TextStyle(fontSize: 12, color: ct.textMuted, fontWeight: FontWeight.w600))),
          Expanded(child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark))),
        ],
      ),
    );
  }

  Widget _miniMetric(String label, String val) {
    final ct = CmsTheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label: ', style: TextStyle(fontSize: 12, color: ct.textMuted)),
        Text(val, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: ct.heading)),
      ],
    );
  }

  Widget _quickModuleBtn(String label, IconData icon, String route) {
    final ct = CmsTheme.of(context);
    return InkWell(
      onTap: () => context.go(route),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: ct.primary),
            const SizedBox(width: 7),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.heading)),
          ],
        ),
      ),
    );
  }

  Widget _qaTile(String label, IconData icon, VoidCallback onTap) {
    final ct = CmsTheme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
        child: Row(
          children: [
            Icon(icon, size: 17, color: ct.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark))),
          ],
        ),
      ),
    );
  }

  Widget _statusRow(String label, String val) {
    final ct = CmsTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 12.5, color: ct.textMuted)),
          Text(val, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
        ],
      ),
    );
  }

  String _prettyGroup(dynamic g) {
    final s = (g ?? 'other').toString().replaceAll('_', ' ');
    return s.split(' ').map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
  }

  String _fmtTs(dynamic raw) {
    if (raw == null) return '—';
    final s = raw.toString();
    return s.length >= 16 ? s.substring(0, 16).replaceAll('T', ' ') : s;
  }
}
