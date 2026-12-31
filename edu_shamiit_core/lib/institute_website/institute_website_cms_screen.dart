import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/permission_provider.dart';
import '../services/api_service.dart';
import '../widgets/permission_gate.dart';

/// Advanced Multi-Tenant Institute Website CMS & Admissions Console (`/admin/website`).
class InstituteWebsiteCmsScreen extends ConsumerStatefulWidget {
  const InstituteWebsiteCmsScreen({super.key});

  @override
  ConsumerState<InstituteWebsiteCmsScreen> createState() => _InstituteWebsiteCmsScreenState();
}

class _InstituteWebsiteCmsScreenState extends ConsumerState<InstituteWebsiteCmsScreen> with TickerProviderStateMixin {
  TabController? _tabs;
  String _tabSignature = '';
  final ApiService _api = ApiService();
  bool _loading = true;
  bool _purgingCache = false;
  Map<String, dynamic> _cacheStatus = {};
  String? _statusMsg;

  Map<String, dynamic> _dashboard = {};
  List<Map<String, dynamic>> _pages = [];
  List<Map<String, dynamic>> _content = [];
  List<Map<String, dynamic>> _media = [];
  List<Map<String, dynamic>> _admissions = [];
  List<Map<String, dynamic>> _nav = [];
  Map<String, dynamic> _theme = {};
  Map<String, dynamic> _analytics = {};
  String _contentType = 'news';

  final _primaryColorCtrl = TextEditingController(text: '#1D63DC');
  final _darkColorCtrl = TextEditingController(text: '#0B3A82');
  final _ctaLabelCtrl = TextEditingController(text: 'Apply Now');
  final _ctaRouteCtrl = TextEditingController(text: '/admissions/apply');

  static const List<({String label, String perm})> _allCmsTabs = [
    (label: 'Dashboard', perm: 'website_cms.screen.main.tab.cms_dashboard.view'),
    (label: 'Pages & Builder', perm: 'website_cms.screen.main.tab.pages.view'),
    (label: 'Theme & Brand', perm: 'website_cms.screen.main.tab.theme_branding.view'),
    (label: 'Navigation', perm: 'website_cms.screen.main.tab.navigation_menus.view'),
    (label: 'Content', perm: 'website_cms.screen.main.tab.content_management.view'),
    (label: 'Media Library', perm: 'website_cms.screen.main.tab.media_library.view'),
    (label: 'Admissions', perm: 'website_cms.screen.main.tab.forms_enquiries.view'),
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _tabs?.dispose();
    _primaryColorCtrl.dispose();
    _darkColorCtrl.dispose();
    _ctaLabelCtrl.dispose();
    _ctaRouteCtrl.dispose();
    super.dispose();
  }

  void _syncTabs(List<int> visibleIndices) {
    final sig = visibleIndices.join(',');
    if (_tabs != null && _tabSignature == sig) return;
    _tabs?.dispose();
    _tabSignature = sig;
    _tabs = TabController(
      length: visibleIndices.isEmpty ? 1 : visibleIndices.length,
      vsync: this,
    );
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _api.get('/v1/admin/website/dashboard'),
        _api.get('/v1/admin/website/pages'),
        _api.get('/v1/admin/website/content/$_contentType'),
        _api.get('/v1/admin/website/media'),
        _api.get('/v1/admin/website/admissions'),
        _api.get('/v1/admin/website/navigation'),
        _api.get('/v1/admin/website/theme'),
        _api.get('/v1/admin/website/analytics'),
        _api.get('/v1/admin/website/cache/status').catchError((_) => <String, dynamic>{}),
      ]);
      _dashboard = (results[0]['data'] as Map?)?.cast<String, dynamic>() ?? {};
      _pages = _castList(results[1]['data']);
      _content = _castList(results[2]['data']);
      _media = _castList(results[3]['data']);
      _admissions = _castList(results[4]['data']);
      _nav = _castList(results[5]['data']);
      _theme = (results[6]['data'] as Map?)?.cast<String, dynamic>() ?? {};
      _analytics = (results[7]['data'] as Map?)?.cast<String, dynamic>() ?? {};
      _cacheStatus = (results[8]['data'] as Map?)?.cast<String, dynamic>() ?? {};
      if (_theme['primary_color'] != null) _primaryColorCtrl.text = _theme['primary_color'].toString();
      if (_theme['primary_dark_color'] != null) _darkColorCtrl.text = _theme['primary_dark_color'].toString();
      if (_theme['header_cta_label'] != null) _ctaLabelCtrl.text = _theme['header_cta_label'].toString();
      if (_theme['header_cta_route'] != null) _ctaRouteCtrl.text = _theme['header_cta_route'].toString();
    } catch (e) {
      _statusMsg = 'Error loading CMS: $e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _castList(dynamic v) =>
      v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];

  Future<void> _purgePublicCache() async {
    if (_purgingCache) return;
    setState(() => _purgingCache = true);
    try {
      final res = await _api.post('/v1/admin/website/cache/purge', {
        'purge_cloudflare': true,
        'warm_cache': true,
      });
      final d = (res['data'] as Map?)?.cast<String, dynamic>() ?? {};
      final diskCleared = d['disk_snapshots_cleared'] ?? 0;
      final redisCleared = d['redis_keys_cleared'] ?? 0;
      final stats = d['stats'];
      if (mounted) {
        if (stats is Map) {
          setState(() => _cacheStatus = Map<String, dynamic>.from(stats));
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Public website cache cleared ($diskCleared disk snapshots, $redisCleared Redis keys) & re-warmed!',
            ),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to clear cache: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _purgingCache = false);
    }
  }

  Future<void> _reloadContent() async {
    final res = await _api.get('/v1/admin/website/content/$_contentType');
    setState(() => _content = _castList(res['data']));
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final perm = ref.watch(permissionProvider);
    final visibleTabIndices = <int>[
      for (int i = 0; i < _allCmsTabs.length; i++)
        if (perm.canViewTab(_allCmsTabs[i].perm) ||
            (i == 1 && perm.canViewTab('website_cms.screen.main.tab.page_builder.view')))
          i,
    ];
    _syncTabs(visibleTabIndices);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FC),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.web_rounded, color: Color(0xFF1D63DC), size: 26),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Institute Public Website CMS', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF0B3A82))),
                          Text('Manage pages, theme, navigation, content, media, admissions & analytics.', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                        ],
                      ),
                    ),
                    PermissionGate(
                      permissionKey: 'website_cms.screen.main.update',
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: OutlinedButton.icon(
                          onPressed: _purgingCache ? null : _purgePublicCache,
                          icon: _purgingCache
                              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.cleaning_services_rounded, size: 17),
                          label: Text(_purgingCache ? 'Clearing...' : 'Clear Cache'),
                        ),
                      ),
                    ),
                    IconButton(onPressed: _loadAll, icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh'),
                  ],
                ),
                const SizedBox(height: 10),
                if (visibleTabIndices.isNotEmpty)
                  TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    labelColor: const Color(0xFF1D63DC),
                    indicatorColor: const Color(0xFF1D63DC),
                    tabs: [
                      for (final idx in visibleTabIndices) Tab(text: _allCmsTabs[idx].label),
                    ],
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : visibleTabIndices.isEmpty
                    ? const Center(child: Text('No Website CMS sections are permitted for your role.'))
                    : TabBarView(
                        controller: _tabs,
                        children: [
                          for (final idx in visibleTabIndices)
                            switch (idx) {
                              0 => _buildDashboardTab(),
                              1 => _buildPagesTab(),
                              2 => _buildThemeTab(),
                              3 => _buildNavTab(),
                              4 => _buildContentTab(),
                              5 => _buildMediaTab(),
                              _ => _buildAdmissionsTab(),
                            },
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildDashboardTab() {
    final stats = (_dashboard['stats'] as Map?) ?? {};
    final domains = _castList(_dashboard['domains']);
    final cards = [
      ['Total Pages', '${stats['total_pages'] ?? 0}', Icons.layers_outlined],
      ['Published Pages', '${stats['published_pages'] ?? 0}', Icons.public],
      ['Pending Review', '${stats['pending_pages'] ?? 0}', Icons.pending_actions],
      ['Content Items', '${stats['content_items'] ?? 0}', Icons.article_outlined],
      ['Media Assets', '${stats['media_count'] ?? 0}', Icons.photo_library_outlined],
      ['Applications', '${stats['total_applications'] ?? 0}', Icons.how_to_reg_outlined],
      ['Enrolled', '${stats['enrolled_count'] ?? 0}', Icons.school_outlined],
      ['Views (30d)', '${stats['views_30d'] ?? 0}', Icons.bar_chart_rounded],
    ];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_statusMsg != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_statusMsg!, style: const TextStyle(color: Colors.red))),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: cards.map((c) => Container(
                width: 220,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.blueGrey.shade100)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(c[2] as IconData, color: const Color(0xFF1D63DC)),
                    const SizedBox(height: 10),
                    Text(c[1] as String, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: Color(0xFF0B3A82))),
                    Text(c[0] as String, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                  ],
                ),
              )).toList(),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.blueGrey.shade100)),
          child: Row(
            children: [
              const Icon(Icons.bolt_rounded, color: Color(0xFF1D63DC), size: 28),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('24-Hour Public Cache & CDN Acceleration', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF0B3A82))),
                    const SizedBox(height: 3),
                    Text(
                      'Crawler HTML, sitemaps, feeds & public API responses are cached for 24h (${_cacheStatus['disk_snapshots_count'] ?? 0} disk snapshots cached).',
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              PermissionGate(
                permissionKey: 'website_cms.screen.main.update',
                child: ElevatedButton.icon(
                  onPressed: _purgingCache ? null : _purgePublicCache,
                  icon: const Icon(Icons.cleaning_services_rounded, size: 17),
                  label: Text(_purgingCache ? 'Clearing...' : 'Clear Public Cache'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D63DC), foregroundColor: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.blueGrey.shade100)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Connected Domains', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF0B3A82))),
              const SizedBox(height: 8),
              if (domains.isEmpty)
                const Text('No custom domains mapped yet.')
              else
                ...domains.map((d) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(d['is_active'] == true ? Icons.verified : Icons.pending, color: d['is_active'] == true ? Colors.green : Colors.orange),
                      title: Text((d['domain'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('DNS: ${d['dns_status']} • TLS: ${d['tls_status']}'),
                    )),
            ],
          ),
        ),
        if (_castList(_analytics['top_pages']).isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.blueGrey.shade100)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Top Pages (30 days)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF0B3A82))),
                const SizedBox(height: 8),
                ..._castList(_analytics['top_pages']).take(10).map((p) => ListTile(
                      dense: true,
                      title: Text((p['page_path'] ?? '/').toString()),
                      trailing: Text('${p['views']} views'),
                    )),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPagesTab() {
    final canUpdate = ref.watch(permissionProvider).canUpdate('website_cms.screen.main');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PermissionGate(
          permissionKey: 'website_cms.screen.main.create',
          child: Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: _createPageDialog,
              icon: const Icon(Icons.add, size: 17),
              label: const Text('New Custom Page'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D63DC), foregroundColor: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 14),
        ..._pages.map((p) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Text('${p['title']} (/${p['slug']})', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('Status: ${p['workflow_status']} • Sections: ${p['section_count'] ?? 0}'),
                trailing: canUpdate
                    ? Wrap(
                        spacing: 6,
                        children: [
                          PopupMenuButton<String>(
                            tooltip: 'Change workflow status',
                            onSelected: (st) async {
                              await _api.put('/v1/admin/website/pages/${p['id']}/workflow', {'workflow_status': st});
                              _snack('Page status updated to $st');
                              await _loadAll();
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'draft', child: Text('Mark Draft')),
                              PopupMenuItem(value: 'in_review', child: Text('Send for Review')),
                              PopupMenuItem(value: 'approved', child: Text('Approve')),
                              PopupMenuItem(value: 'published', child: Text('Publish Live')),
                              PopupMenuItem(value: 'archived', child: Text('Archive')),
                            ],
                            child: Chip(label: Text((p['workflow_status'] ?? 'draft').toString().toUpperCase(), style: const TextStyle(fontSize: 11))),
                          ),
                        ],
                      )
                    : Chip(label: Text((p['workflow_status'] ?? 'draft').toString().toUpperCase(), style: const TextStyle(fontSize: 11))),
              ),
            )),
      ],
    );
  }

  Future<void> _createPageDialog() async {
    final titleCtrl = TextEditingController();
    final slugCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Custom Page'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Page Title')),
            TextField(controller: slugCtrl, decoration: const InputDecoration(labelText: 'URL Slug (optional)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok == true && titleCtrl.text.trim().isNotEmpty) {
      await _api.post('/v1/admin/website/pages', {'title': titleCtrl.text.trim(), 'slug': slugCtrl.text.trim(), 'workflow_status': 'draft'});
      _snack('Page created');
      await _loadAll();
    }
  }

  Widget _buildThemeTab() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.blueGrey.shade100)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Global Brand Theme', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0B3A82))),
              const SizedBox(height: 14),
              TextField(controller: _primaryColorCtrl, decoration: const InputDecoration(labelText: 'Primary Color (#RRGGBB)', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _darkColorCtrl, decoration: const InputDecoration(labelText: 'Header Dark Color (#RRGGBB)', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _ctaLabelCtrl, decoration: const InputDecoration(labelText: 'Navbar CTA Label', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _ctaRouteCtrl, decoration: const InputDecoration(labelText: 'Navbar CTA Route', border: OutlineInputBorder())),
              const SizedBox(height: 16),
              PermissionGate(
                permissionKey: 'website_cms.screen.main.update',
                anyOf: const ['website_cms.screen.main.create'],
                child: ElevatedButton.icon(
                  onPressed: () async {
                    await _api.put('/v1/admin/website/theme', {
                      'primary_color': _primaryColorCtrl.text.trim(),
                      'primary_dark_color': _darkColorCtrl.text.trim(),
                      'header_cta_label': _ctaLabelCtrl.text.trim(),
                      'header_cta_route': _ctaRouteCtrl.text.trim(),
                    });
                    _snack('Theme saved and published.');
                  },
                  icon: const Icon(Icons.save_outlined, size: 17),
                  label: const Text('Save Theme'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D63DC), foregroundColor: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNavTab() {
    final canDelete = ref.watch(permissionProvider).canDelete('website_cms.screen.main');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: _nav
          .map((n) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: Icon(n['parent_id'] == null ? Icons.folder_outlined : Icons.subdirectory_arrow_right, color: const Color(0xFF1D63DC)),
                  title: Text((n['label'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${n['target_url']} • visible: ${n['is_visible']}'),
                  trailing: canDelete
                      ? IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () async {
                            await _api.delete('/v1/admin/website/navigation/${n['id']}');
                            await _loadAll();
                          },
                        )
                      : null,
                ),
              ))
          .toList(),
    );
  }

  Widget _buildContentTab() {
    const types = ['news', 'announcement', 'achievement', 'testimonial', 'leadership', 'principal_message', 'timeline', 'accreditation', 'policy', 'faq', 'download', 'important_date'];
    final canDelete = ref.watch(permissionProvider).canDelete('website_cms.screen.main');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<String>(
              value: _contentType,
              items: types.map((t) => DropdownMenuItem(value: t, child: Text(t.replaceAll('_', ' ').toUpperCase()))).toList(),
              onChanged: (v) async {
                if (v == null) return;
                setState(() => _contentType = v);
                await _reloadContent();
              },
            ),
            PermissionGate(
              permissionKey: 'website_cms.screen.main.create',
              child: ElevatedButton.icon(
                onPressed: _createContentDialog,
                icon: const Icon(Icons.add, size: 17),
                label: Text('Add ${_contentType.replaceAll('_', ' ')}'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D63DC), foregroundColor: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_content.isEmpty)
          const Text('No items added yet for this content type.')
        else
          ..._content.map((it) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text((it['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${it['category'] ?? 'General'} • ${it['workflow_status']}'),
                  trailing: canDelete
                      ? IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () async {
                            await _api.delete('/v1/admin/website/content/$_contentType/${it['id']}');
                            await _reloadContent();
                          },
                        )
                      : null,
                ),
              )),
      ],
    );
  }

  Future<void> _createContentDialog() async {
    final titleCtrl = TextEditingController();
    final summaryCtrl = TextEditingController();
    final catCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add ${_contentType.replaceAll('_', ' ')}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title *')),
            TextField(controller: catCtrl, decoration: const InputDecoration(labelText: 'Category')),
            TextField(controller: summaryCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Summary / Body')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Publish')),
        ],
      ),
    );
    if (ok == true && titleCtrl.text.trim().isNotEmpty) {
      await _api.post('/v1/admin/website/content/$_contentType', {
        'title': titleCtrl.text.trim(),
        'category': catCtrl.text.trim().isEmpty ? null : catCtrl.text.trim(),
        'summary': summaryCtrl.text.trim(),
        'body_md': summaryCtrl.text.trim(),
        'workflow_status': 'published',
      });
      _snack('Content item published');
      await _reloadContent();
    }
  }

  Widget _buildMediaTab() {
    final canDelete = ref.watch(permissionProvider).canDelete('website_cms.screen.main');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PermissionGate(
          permissionKey: 'website_cms.screen.main.create',
          child: Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: () async {
                final p = await FilePicker.platform.pickFiles(withData: true);
                if (p == null || p.files.isEmpty || p.files.first.bytes == null) return;
                final f = p.files.first;
                await _api.multipartPostBytes('/v1/admin/website/media/upload', f.bytes!, f.name, 'file');
                _snack('Media uploaded');
                await _loadAll();
              },
              icon: const Icon(Icons.upload_file),
              label: const Text('Upload Media'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1D63DC), foregroundColor: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: _media.map((m) => Container(
                width: 240,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.blueGrey.shade100)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text((m['file_name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('Used in ${m['usage_count'] ?? 0} place(s)', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                    if (canDelete)
                      Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                          onPressed: () async {
                            try {
                              await _api.delete('/v1/admin/website/media/${m['id']}');
                              await _loadAll();
                            } catch (e) {
                              _snack('$e');
                            }
                          },
                        ),
                      ),
                  ],
                ),
              )).toList(),
        ),
      ],
    );
  }

  Widget _buildAdmissionsTab() {
    final canUpdate = ref.watch(permissionProvider).canUpdate('website_cms.screen.main');
    return ListView(
      padding: const EdgeInsets.all(20),
      children: _admissions.isEmpty
          ? const [Text('No admission applications received yet.')]
          : _admissions.map((a) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  title: Text('${a['applicant_full_name'] ?? 'Applicant'} • ${a['application_number']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Grade: ${a['applying_grade'] ?? '—'} • Status: ${a['status']} • Enroll Ref: ${a['enrollment_reference'] ?? '—'}'),
                  trailing: a['status'] != 'enrolled'
                      ? (canUpdate
                          ? ElevatedButton(
                              onPressed: () async {
                                try {
                                  await _api.post('/v1/admin/website/admissions/${a['id']}/enroll', {});
                                  _snack('Applicant enrolled cleanly.');
                                  await _loadAll();
                                } catch (e) {
                                  _snack('$e');
                                }
                              },
                              child: const Text('Enroll'),
                            )
                          : const SizedBox.shrink())
                      : const Chip(label: Text('ENROLLED')),
                ),
              )).toList(),
    );
  }
}
