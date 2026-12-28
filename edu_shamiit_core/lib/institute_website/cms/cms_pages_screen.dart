import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 2 — Complete Website Pages Management (`/admin/website/pages`).
class WebsiteCmsPagesScreen extends ConsumerStatefulWidget {
  final bool openCreateOnLoad;
  const WebsiteCmsPagesScreen({super.key, this.openCreateOnLoad = false});

  @override
  ConsumerState<WebsiteCmsPagesScreen> createState() => _WebsiteCmsPagesScreenState();
}

class _WebsiteCmsPagesScreenState extends ConsumerState<WebsiteCmsPagesScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _allPages = [];
  List<Map<String, dynamic>> _campuses = [];
  List<Map<String, dynamic>> _selectedVersions = [];

  String _search = '';
  String _category = 'all';
  String _status = 'all';
  String _pageType = 'all';
  String _campusId = 'all';
  int _page = 1;
  int _pageSize = 10;

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      if (widget.openCreateOnLoad && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _showCreateDialog());
      }
    });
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
        repo.listPages(),
        repo.fetchCampuses(),
      ]);
      if (mounted) {
        setState(() {
          _allPages = res[0];
          _campuses = res[1];
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadSelectedVersions(String pageId) async {
    try {
      final v = await ref.read(websiteCmsRepositoryProvider).listPageVersions(pageId);
      if (mounted) setState(() => _selectedVersions = v);
    } catch (_) {}
  }

  List<Map<String, dynamic>> get _filtered {
    return _allPages.where((p) {
      if (_category != 'all' && (p['page_group'] ?? '').toString().toLowerCase() != _category.toLowerCase()) return false;
      if (_status != 'all' && (p['workflow_status'] ?? '').toString().toLowerCase() != _status.toLowerCase()) return false;
      if (_pageType != 'all' && (p['page_type'] ?? 'standard').toString().toLowerCase() != _pageType.toLowerCase()) return false;
      if (_campusId != 'all' && (p['campus_id'] ?? '').toString() != _campusId && (p['campus_id'] ?? '').toString().isNotEmpty) return false;
      if (_search.trim().isNotEmpty) {
        final q = _search.trim().toLowerCase();
        final t = (p['title'] ?? '').toString().toLowerCase();
        final s = (p['slug'] ?? '').toString().toLowerCase();
        if (!t.contains(q) && !s.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _showCreateDialog() async {
    final titleCtrl = TextEditingController();
    final slugCtrl = TextEditingController();
    final seoTitleCtrl = TextEditingController();
    String pageGroup = _category != 'all' ? _category : 'custom';
    String pageType = 'standard';
    String? campusId;
    String status = 'draft';
    final formKey = GlobalKey<FormState>();

    final ct = CmsTheme.of(context);
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: ct.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Create Website Page', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
          content: SizedBox(
            width: 480,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSFormField(
                      label: 'Page Title',
                      controller: titleCtrl,
                      hint: 'e.g. Science Olympiad Highlights',
                      required: true,
                      onChanged: (v) {
                        if (slugCtrl.text.isEmpty || slugCtrl.text == v.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')) {
                          slugCtrl.text = v.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    CMSFormField(label: 'URL Slug', controller: slugCtrl, hint: 'e.g. science-olympiad', required: true),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: CMSLookupDropdown(
                            lookupKey: 'CMS_PAGE_CATEGORY',
                            value: pageGroup,
                            label: 'Category',
                            onChanged: (v) => setDlg(() => pageGroup = v ?? 'custom'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: CMSLookupDropdown(
                            lookupKey: 'CMS_PAGE_TYPE',
                            value: pageType,
                            label: 'Page Type',
                            onChanged: (v) => setDlg(() => pageType = v ?? 'standard'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: CMSCampusDropdown(
                            campuses: _campuses,
                            value: campusId ?? 'all',
                            label: 'Campus Scope',
                            onChanged: (v) => setDlg(() => campusId = (v == null || v == 'all') ? null : v),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: CMSLookupDropdown(
                            lookupKey: 'CMS_WORKFLOW_STATUS',
                            value: status,
                            label: 'Initial Status',
                            onChanged: (v) => setDlg(() => status = v ?? 'draft'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    CMSFormField(label: 'SEO Title (Optional)', controller: seoTitleCtrl, hint: 'Custom browser/search title'),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                try {
                  final res = await ref.read(websiteCmsRepositoryProvider).createPage({
                    'title': titleCtrl.text.trim(),
                    'slug': slugCtrl.text.trim(),
                    'page_group': pageGroup,
                    'page_type': pageType,
                    'campus_id': campusId,
                    'workflow_status': status,
                    'seo_title': seoTitleCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                  if (res['id'] != null && mounted) {
                    context.go('/admin/website/builder/${res['id']}');
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('Error: $e')));
                  }
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              child: const Text('Create & Open Builder'),
            ),
          ],
        ),
      ),
    );
    if (created == true) _load();
  }

  Future<void> _handleAction(String action, Map<String, dynamic> page) async {
    final repo = ref.read(websiteCmsRepositoryProvider);
    final id = page['id'].toString();
    final slug = (page['slug'] ?? '').toString();
    try {
      switch (action) {
        case 'edit':
          context.go('/admin/website/pages/$id/edit');
          break;
        case 'builder':
          context.go('/admin/website/builder/$id');
          break;
        case 'preview':
          context.go(slug == 'home' || slug.isEmpty ? '/' : (slug.startsWith('/') ? slug : '/$slug'));
          break;
        case 'duplicate':
          await repo.duplicatePage(id);
          invalidateAllPublicWebsiteProviders(ref, slug);
          await _load();
          break;
        case 'publish':
          await repo.transitionPageWorkflow(id, 'published');
          invalidateAllPublicWebsiteProviders(ref, slug);
          await _load();
          break;
        case 'archive':
        case 'restore':
        case 'delete':
          final ok = await showCMSConfirmationDialog(
            context,
            title: '${action[0].toUpperCase()}${action.substring(1)} Page?',
            message: action == 'delete'
                ? 'Delete "${page['title']}"? Pages linked by navigation menus or marked as system pages are protected.'
                : 'Change status for "${page['title']}"?',
            confirmLabel: action.toUpperCase(),
            confirmColor: action == 'restore' ? CmsColors.primary : CmsColors.rose,
          );
          if (!ok) return;
          await repo.pageLifecycle(id, action);
          invalidateAllPublicWebsiteProviders(ref, slug);
          await _load();
          break;
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _load);

    final ct = CmsTheme.of(context);
    final pubCount = _allPages.where((p) => p['workflow_status'] == 'published').length;
    final draftCount = _allPages.where((p) => p['workflow_status'] == 'draft').length;
    final reviewCount = _allPages.where((p) => p['workflow_status'] == 'in_review').length;
    final schedCount = _allPages.where((p) => p['schedule_publish_at'] != null && p['workflow_status'] != 'published').length;
    final archCount = _allPages.where((p) => p['workflow_status'] == 'archived').length;

    final filtered = _filtered;
    final paged = filtered.skip((_page - 1) * _pageSize).take(_pageSize).toList();

    final catDefs = <(String key, String label, IconData icon)>[
      ('all', 'All Pages', Icons.apps_rounded),
      ('home', 'Home', Icons.home_outlined),
      ('about', 'About Us', Icons.info_outline),
      ('academics', 'Academics', Icons.menu_book_outlined),
      ('admissions', 'Admissions', Icons.assignment_ind_outlined),
      ('campus_life', 'Campus Life', Icons.groups_outlined),
      ('facilities', 'Facilities', Icons.apartment_outlined),
      ('news', 'News & Events', Icons.newspaper_rounded),
      ('contact', 'Contact', Icons.call_outlined),
      ('custom', 'Custom Pages', Icons.post_add_rounded),
    ];

    int countForCat(String key) {
      if (key == 'all') return _allPages.length;
      if (key == 'custom') {
        const std = {'home', 'about', 'academics', 'admissions', 'campus_life', 'facilities', 'news', 'contact'};
        return _allPages.where((p) => !std.contains((p['page_group'] ?? '').toString().toLowerCase())).length;
      }
      return _allPages.where((p) => (p['page_group'] ?? '').toString().toLowerCase() == key).length;
    }

    final statusTabs = <(String key, String label, int count)>[
      ('all', 'All Pages', _allPages.length),
      ('published', 'Published', pubCount),
      ('draft', 'Drafts', draftCount),
      ('in_review', 'In Review', reviewCount),
      ('scheduled', 'Scheduled', schedCount),
      ('archived', 'Archived', archCount),
    ];

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.description_outlined,
            title: 'Website CMS – Pages',
            subtitle: 'Manage all public pages, custom pages, visibility, SEO & revisions.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Pages', null)],
            actions: [
              OutlinedButton.icon(
                onPressed: () => context.go('/admin/website/builder'),
                icon: const Icon(Icons.dashboard_customize_outlined, size: 16),
                label: const Text('Page Builder'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/'),
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('Preview Website'),
              ),
              ElevatedButton.icon(
                onPressed: _showCreateDialog,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create Page'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Status Tab Strip matching mockup 1:1
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: statusTabs.map((t) {
                final active = _status == t.$1;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () => setState(() {
                      _status = t.$1;
                      _page = 1;
                    }),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: active ? ct.primary : ct.card,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: active ? ct.primary : ct.border),
                      ),
                      child: Row(
                        children: [
                          Text(
                            t.$2,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: active ? Colors.white : ct.textDark),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: active ? Colors.white.withValues(alpha: 0.22) : ct.surfaceAlt,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${t.$3}',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: active ? Colors.white : ct.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          LayoutBuilder(
            builder: (_, c) {
              final wide = c.maxWidth >= 980;
              final catSidebar = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    title: 'Page Categories',
                    icon: Icons.folder_copy_outlined,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: catDefs.map((cd) {
                        final active = _category == cd.$1;
                        final cnt = countForCat(cd.$1);
                        return InkWell(
                          onTap: () => setState(() {
                            _category = cd.$1;
                            _page = 1;
                          }),
                          borderRadius: BorderRadius.circular(9),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: active ? ct.primary : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Row(
                              children: [
                                Icon(cd.$3, size: 16, color: active ? Colors.white : ct.primary),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    cd.$2,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, fontWeight: active ? FontWeight.w700 : FontWeight.w600, color: active ? Colors.white : ct.textDark),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: active ? Colors.white.withValues(alpha: 0.22) : ct.surfaceAlt,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text('$cnt', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: active ? Colors.white : ct.textMuted)),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  CMSSectionCard(
                    title: 'Media Library',
                    icon: Icons.perm_media_outlined,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Reuse images & documents across all custom & system pages.', style: TextStyle(fontSize: 11.5, color: ct.textMuted, height: 1.4)),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => context.go('/admin/website/media'),
                          icon: const Icon(Icons.photo_library_outlined, size: 15),
                          label: const Text('Manage Media', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final tableArea = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    padding: const EdgeInsets.all(12),
                    child: CMSFilterBar(
                      children: [
                        CMSSearchField(
                          width: 220,
                          hint: 'Search title or slug...',
                          onChanged: (q) => setState(() {
                            _search = q;
                            _page = 1;
                          }),
                        ),
                        CMSLookupDropdown(
                          lookupKey: 'CMS_PAGE_CATEGORY',
                          value: _category,
                          includeAllOption: true,
                          allLabel: 'All Categories',
                          width: 165,
                          onChanged: (v) => setState(() {
                            _category = v ?? 'all';
                            _page = 1;
                          }),
                        ),
                        CMSLookupDropdown(
                          lookupKey: 'CMS_WORKFLOW_STATUS',
                          value: _status,
                          includeAllOption: true,
                          allLabel: 'All Status',
                          width: 150,
                          onChanged: (v) => setState(() {
                            _status = v ?? 'all';
                            _page = 1;
                          }),
                        ),
                        CMSLookupDropdown(
                          lookupKey: 'CMS_PAGE_TYPE',
                          value: _pageType,
                          includeAllOption: true,
                          allLabel: 'All Types',
                          width: 140,
                          onChanged: (v) => setState(() {
                            _pageType = v ?? 'all';
                            _page = 1;
                          }),
                        ),
                        CMSCampusDropdown(
                          campuses: _campuses,
                          value: _campusId,
                          width: 160,
                          onChanged: (v) => setState(() {
                            _campusId = v ?? 'all';
                            _page = 1;
                          }),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (paged.isEmpty)
                    CMSEmptyState(
                      icon: Icons.web_asset_off_rounded,
                      title: 'No matching pages',
                      message: 'Adjust search/filters above or create a new custom website page.',
                      action: ElevatedButton.icon(onPressed: _showCreateDialog, icon: const Icon(Icons.add), label: const Text('Create Page')),
                    )
                  else
                    CMSDataTable(
                      columns: const ['#', 'Page Title', 'Slug', 'Category', 'Status', 'Visibility', 'Actions'],
                      totalCount: filtered.length,
                      page: _page,
                      pageSize: _pageSize,
                      onPageChanged: (p) => setState(() => _page = p),
                      onPageSizeChanged: (ps) => setState(() {
                        _pageSize = ps;
                        _page = 1;
                      }),
                      rows: [
                        for (int idx = 0; idx < paged.length; idx++)
                          (() {
                            final p = paged[idx];
                            final id = p['id'].toString();
                            final slug = (p['slug'] ?? '').toString();
                            final rowNum = (_page - 1) * _pageSize + idx + 1;
                            return <Widget>[
                              Text('$rowNum', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textMuted)),
                              InkWell(
                                onTap: () => _openDetailsModal(p),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    WebsiteMediaImage(
                                      url: (p['hero_image_url'] ?? '').toString(),
                                      fallbackAsset: 'subpage_hero_campus.png',
                                      width: 44,
                                      height: 30,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    const SizedBox(width: 10),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 190),
                                      child: Text((p['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: ct.textDark)),
                                    ),
                                  ],
                                ),
                              ),
                              InkWell(
                                onTap: () => _handleAction('preview', p),
                                child: Text(slug == 'home' ? '/' : '/$slug', style: TextStyle(fontSize: 12, color: ct.primary, fontWeight: FontWeight.w600)),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: ct.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                                child: Text((p['page_group'] ?? 'custom').toString(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ct.primary)),
                              ),
                              CMSStatusBadge(status: (p['workflow_status'] ?? 'draft').toString()),
                              Switch(
                                value: p['is_visible'] != false,
                                onChanged: (val) async {
                                  await ref.read(websiteCmsRepositoryProvider).updatePageFull(id, {'is_visible': val, 'change_note': 'Visibility toggled'});
                                  invalidateAllPublicWebsiteProviders(ref, slug);
                                  _load();
                                },
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(onPressed: () => _handleAction('edit', p), icon: const Icon(Icons.edit_outlined, size: 17), tooltip: 'Edit Page Settings', visualDensity: VisualDensity.compact),
                                  IconButton(onPressed: () => _handleAction('builder', p), icon: Icon(Icons.dashboard_customize_outlined, size: 17, color: ct.primary), tooltip: 'Visual Page Builder', visualDensity: VisualDensity.compact),
                                  IconButton(onPressed: () => _openDetailsModal(p), icon: const Icon(Icons.info_outline_rounded, size: 17), tooltip: 'Page Details & Versions', visualDensity: VisualDensity.compact),
                                  CMSActionMenu(
                                    actions: [
                                      ('edit', 'Edit Page', Icons.edit_outlined, null),
                                      ('builder', 'Open in Page Builder', Icons.dashboard_customize_outlined, ct.primary),
                                      ('preview', 'Preview Public Page', Icons.open_in_new_rounded, null),
                                      ('publish', 'Publish Now', Icons.public_rounded, CmsColors.emerald),
                                      ('duplicate', 'Duplicate Page', Icons.copy_rounded, null),
                                      if (p['workflow_status'] == 'archived')
                                        ('restore', 'Restore to Draft', Icons.restore_rounded, ct.primary)
                                      else
                                        ('archive', 'Archive Page', Icons.archive_outlined, CmsColors.amber),
                                      ('delete', 'Delete Page', Icons.delete_outline_rounded, CmsColors.rose),
                                    ],
                                    onSelected: (act) => _handleAction(act, p),
                                  ),
                                ],
                              ),
                            ];
                          })(),
                      ],
                    ),
                ],
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 225, child: catSidebar),
                    const SizedBox(width: 16),
                    Expanded(child: tableArea),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: catDefs
                          .map((cd) => Padding(
                                padding: const EdgeInsets.only(right: 8, bottom: 12),
                                child: ChoiceChip(
                                  selected: _category == cd.$1,
                                  label: Text('${cd.$2} (${countForCat(cd.$1)})'),
                                  onSelected: (_) => setState(() {
                                    _category = cd.$1;
                                    _page = 1;
                                  }),
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                  tableArea,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openDetailsModal(Map<String, dynamic> page) async {
    await _loadSelectedVersions(page['id'].toString());
    if (!mounted) return;
    final ct = CmsTheme.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ct.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Expanded(child: Text('Page Details: ${page['title']}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ct.heading))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded, size: 18)),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: WebsiteMediaImage(
                    url: (page['hero_image_url'] ?? '').toString(),
                    fallbackAsset: 'subpage_hero_campus.png',
                    height: 130,
                    width: double.infinity,
                  ),
                ),
                const SizedBox(height: 12),
                _meta(ct, 'URL', page['slug'] == 'home' ? '/' : '/${page['slug']}'),
                _meta(ct, 'Category', '${page['page_group']}'),
                _meta(ct, 'SEO Score', '${page['seo_score'] ?? 60} / 100'),
                _meta(ct, 'Sections', '${page['section_count'] ?? 0} blocks'),
                _meta(ct, 'Modified By', '${page['modified_by_name'] ?? 'Admin'}'),
                if (_selectedVersions.isNotEmpty) ...[
                  Divider(height: 22, color: ct.border),
                  Text('Version History', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: ct.heading)),
                  const SizedBox(height: 6),
                  for (final v in _selectedVersions.take(5))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('v${v['version_number']} • ${v['change_note'] ?? 'Saved'}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                      trailing: TextButton(
                        onPressed: () async {
                          await ref.read(websiteCmsRepositoryProvider).rollbackPageVersion(page['id'].toString(), v['id'].toString());
                          if (ctx.mounted) Navigator.pop(ctx);
                          _load();
                        },
                        child: const Text('Restore', style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () { Navigator.pop(ctx); _handleAction('preview', page); }, child: const Text('Preview')),
          OutlinedButton(onPressed: () { Navigator.pop(ctx); _handleAction('edit', page); }, child: const Text('Page Settings')),
          ElevatedButton.icon(
            onPressed: () { Navigator.pop(ctx); _handleAction('builder', page); },
            icon: const Icon(Icons.dashboard_customize_rounded, size: 16),
            label: const Text('Open Visual Page Builder'),
            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _meta(CmsTheme ct, String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: TextStyle(fontSize: 12, color: ct.textMuted)),
            Text(v, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.heading)),
          ],
        ),
      );
}
