import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_models.dart';
import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 7 — Navigation & Nested Menu Builder + Header/Footer Settings (`/admin/website/navigation`).
class WebsiteCmsNavigationScreen extends ConsumerStatefulWidget {
  const WebsiteCmsNavigationScreen({super.key});

  @override
  ConsumerState<WebsiteCmsNavigationScreen> createState() => _WebsiteCmsNavigationScreenState();
}

class _WebsiteCmsNavigationScreenState extends ConsumerState<WebsiteCmsNavigationScreen> {
  int _activeTab = 0;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _menus = [];
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _pages = [];
  List<Map<String, dynamic>> _brokenLinks = [];
  Map<String, dynamic> _theme = {};

  String _activeMenuKey = 'header';
  Map<String, dynamic>? _selectedItem;

  // Menu item editor controllers
  final _labelCtrl = TextEditingController();
  final _targetUrlCtrl = TextEditingController();
  String _linkType = 'internal';
  String _iconName = 'info_outline';
  bool _itemVisible = true;
  bool _openNewTab = false;

  // Header & Footer settings controllers
  final _ctaLabelCtrl = TextEditingController();
  final _ctaRouteCtrl = TextEditingController();
  final _footerDescCtrl = TextEditingController();
  final _footerCopyrightCtrl = TextEditingController();
  bool _utilityBar = true;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _targetUrlCtrl.dispose();
    _ctaLabelCtrl.dispose();
    _ctaRouteCtrl.dispose();
    _footerDescCtrl.dispose();
    _footerCopyrightCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.listMenus(),
        repo.listNavigationItems(_activeMenuKey),
        repo.listPages(),
        repo.findBrokenNavLinks(),
        repo.getTheme(),
      ]);
      if (mounted) {
        setState(() {
          _menus = res[0] as List<Map<String, dynamic>>;
          _items = res[1] as List<Map<String, dynamic>>;
          _pages = res[2] as List<Map<String, dynamic>>;
          _brokenLinks = res[3] as List<Map<String, dynamic>>;
          _theme = res[4] as Map<String, dynamic>;
          _utilityBar = _theme['utility_bar_enabled'] != false;
          _ctaLabelCtrl.text = (_theme['header_cta_label'] ?? 'Apply Now').toString();
          _ctaRouteCtrl.text = (_theme['header_cta_route'] ?? '/admissions/apply').toString();
          final footer = (_theme['footer_layout'] as Map?) ?? {};
          _footerDescCtrl.text = (footer['description'] ?? '').toString();
          _footerCopyrightCtrl.text = (footer['copyright'] ?? '').toString();
          if (_items.isNotEmpty) _selectItem(_items.first);
        });
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _selectItem(Map<String, dynamic> it) {
    _selectedItem = it;
    _labelCtrl.text = (it['label'] ?? '').toString();
    _targetUrlCtrl.text = (it['target_url'] ?? '/').toString();
    _linkType = (it['link_type'] ?? 'internal').toString();
    _iconName = (it['icon_name'] ?? 'info_outline').toString();
    _itemVisible = it['is_visible'] != false;
    _openNewTab = it['open_in_new_tab'] == true;
  }

  Future<void> _selectMenu(String key) async {
    setState(() => _activeMenuKey = key);
    final items = await ref.read(websiteCmsRepositoryProvider).listNavigationItems(key);
    if (mounted) {
      setState(() {
        _items = items;
        _selectedItem = items.isNotEmpty ? items.first : null;
        if (_selectedItem != null) _selectItem(_selectedItem!);
      });
    }
  }

  Future<void> _addMenuItem({String? parentId}) async {
    await ref.read(websiteCmsRepositoryProvider).upsertNavigationItem({
      'menu_key': _activeMenuKey,
      'parent_id': parentId,
      'label': parentId != null ? 'New Submenu Item' : 'New Menu Item',
      'link_type': 'internal',
      'target_url': '/',
      'icon_name': 'info_outline',
      'sort_order': _items.length + 1,
      'is_visible': true,
    });
    ref.invalidate(instituteWebsiteProvider);
    await _selectMenu(_activeMenuKey);
  }

  Future<void> _saveSelectedItem() async {
    if (_selectedItem == null) return;
    await ref.read(websiteCmsRepositoryProvider).upsertNavigationItem({
      'id': _selectedItem!['id'],
      'menu_key': _activeMenuKey,
      'parent_id': _selectedItem!['parent_id'],
      'label': _labelCtrl.text.trim(),
      'link_type': _linkType,
      'target_url': _targetUrlCtrl.text.trim(),
      'icon_name': _iconName,
      'is_visible': _itemVisible,
      'open_in_new_tab': _openNewTab,
      'sort_order': _selectedItem!['sort_order'] ?? 0,
    });
    ref.invalidate(instituteWebsiteProvider);
    await _selectMenu(_activeMenuKey);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Menu item saved & synced.')));
    }
  }

  Future<void> _toggleVisibility(Map<String, dynamic> it, bool nextVal) async {
    await ref.read(websiteCmsRepositoryProvider).upsertNavigationItem({
      'id': it['id'],
      'menu_key': _activeMenuKey,
      'parent_id': it['parent_id'],
      'label': it['label'],
      'link_type': it['link_type'] ?? 'internal',
      'target_url': it['target_url'] ?? '/',
      'icon_name': it['icon_name'] ?? 'info_outline',
      'is_visible': nextVal,
      'open_in_new_tab': it['open_in_new_tab'] == true,
      'sort_order': it['sort_order'] ?? 0,
    });
    ref.invalidate(instituteWebsiteProvider);
    await _selectMenu(_activeMenuKey);
  }

  Future<void> _swapSiblingOrder(List<Map<String, dynamic>> siblings, int index, int delta) async {
    final targetIdx = index + delta;
    if (targetIdx < 0 || targetIdx >= siblings.length) return;
    final a = siblings[index];
    final b = siblings[targetIdx];
    final repo = ref.read(websiteCmsRepositoryProvider);
    final aOrder = (b['sort_order'] as num?)?.toInt() ?? targetIdx + 1;
    final bOrder = (a['sort_order'] as num?)?.toInt() ?? index + 1;
    await Future.wait([
      repo.upsertNavigationItem({
        'id': a['id'],
        'menu_key': _activeMenuKey,
        'parent_id': a['parent_id'],
        'label': a['label'],
        'link_type': a['link_type'] ?? 'internal',
        'target_url': a['target_url'] ?? '/',
        'icon_name': a['icon_name'] ?? 'info_outline',
        'is_visible': a['is_visible'] != false,
        'open_in_new_tab': a['open_in_new_tab'] == true,
        'sort_order': aOrder == bOrder ? targetIdx + 1 : aOrder,
      }),
      repo.upsertNavigationItem({
        'id': b['id'],
        'menu_key': _activeMenuKey,
        'parent_id': b['parent_id'],
        'label': b['label'],
        'link_type': b['link_type'] ?? 'internal',
        'target_url': b['target_url'] ?? '/',
        'icon_name': b['icon_name'] ?? 'info_outline',
        'is_visible': b['is_visible'] != false,
        'open_in_new_tab': b['open_in_new_tab'] == true,
        'sort_order': aOrder == bOrder ? index + 1 : bOrder,
      }),
    ]);
    ref.invalidate(instituteWebsiteProvider);
    await _selectMenu(_activeMenuKey);
  }

  Future<void> _createMenu() async {
    final ct = CmsTheme.of(context);
    final titleCtrl = TextEditingController();
    String key = 'footer_quick';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: ct.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Text('Create Navigation Menu', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CMSFormField(label: 'Menu Title', controller: titleCtrl, required: true, hint: 'e.g. Footer Admission Links'),
                const SizedBox(height: 10),
                CMSLookupDropdown(
                  lookupKey: 'CMS_NAV_MENU_TYPE',
                  value: key,
                  label: 'Menu Location Type',
                  onChanged: (v) => setDlg(() => key = v ?? key),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                await ref.read(websiteCmsRepositoryProvider).upsertMenu({'title': titleCtrl.text.trim(), 'menu_key': key});
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              child: const Text('Create Menu'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _loadAll);

    final ct = CmsTheme.of(context);
    final topItems = _items.where((i) => i['parent_id'] == null).toList();
    final activeMenu = _menus.where((m) => m['menu_key'].toString() == _activeMenuKey).firstOrNull;
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull ??
        const InstituteWebsiteBundle(
          institute: InstituteInfo(id: '', name: 'Institute Portal', code: ''),
          theme: InstituteThemeConfig(),
        );

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.menu_open_rounded,
            title: 'Website CMS – Navigation & Menus',
            subtitle: 'Configure desktop headers, nested dropdowns, mobile drawers & footer links dynamically.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Navigation & Menus', null)],
            actions: [
              OutlinedButton.icon(onPressed: () => context.go('/'), icon: const Icon(Icons.visibility_outlined, size: 16), label: const Text('Preview Website')),
              ElevatedButton.icon(
                onPressed: _createMenu,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create Menu'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),
          CMSPillTabBar(
            selectedIndex: _activeTab,
            onSelected: (i) => setState(() => _activeTab = i),
            tabs: [
              ('Menu Builder', Icons.account_tree_outlined, '${_menus.length}'),
              ('Broken Link Check', Icons.link_off_rounded, '${_brokenLinks.length}'),
              ('Header Settings', Icons.web_asset_rounded, null),
              ('Footer Settings', Icons.call_to_action_outlined, null),
            ],
          ),
          const SizedBox(height: 14),

          if (_activeTab == 0)
            LayoutBuilder(
              builder: (_, c) {
                final wide = c.maxWidth >= 1040;
                final menusCol = CMSSectionCard(
                  title: 'Menus',
                  icon: Icons.list_alt_rounded,
                  trailing: IconButton(
                    onPressed: _createMenu,
                    icon: Icon(Icons.add_circle_outline_rounded, size: 19, color: ct.primary),
                    tooltip: 'Create Menu',
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Column(
                    children: _menus.map((m) {
                      final mk = m['menu_key'].toString();
                      final isSel = _activeMenuKey == mk;
                      return InkWell(
                        onTap: () => _selectMenu(mk),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSel ? ct.primary : ct.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isSel ? ct.primary : ct.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (m['title'] ?? mk).toString(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: isSel ? Colors.white : ct.heading),
                                    ),
                                    Text(
                                      '${m['item_count'] ?? 0} items',
                                      style: TextStyle(fontSize: 11, color: isSel ? Colors.white70 : ct.textMuted),
                                    ),
                                  ],
                                ),
                              ),
                              if (mk == 'header')
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isSel ? Colors.white.withValues(alpha: 0.22) : ct.primary.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text('Primary', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: isSel ? Colors.white : ct.primary)),
                                ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                );

                final treeCol = CMSSectionCard(
                  title: '${activeMenu?['title'] ?? 'Menu Items'} (${_items.length})',
                  subtitle: 'Expand parents, toggle visibility, reorder or nest submenus.',
                  icon: Icons.account_tree_outlined,
                  trailing: Wrap(
                    spacing: 8,
                    children: [
                      const CMSStatusBadge(status: 'active'),
                      ElevatedButton.icon(
                        onPressed: () => _addMenuItem(),
                        icon: const Icon(Icons.add, size: 15),
                        label: const Text('Add Menu Item', style: TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                      ),
                    ],
                  ),
                  child: _items.isEmpty
                      ? CMSEmptyState(
                          icon: Icons.menu_rounded,
                          title: 'No menu items yet',
                          message: 'Add your first link or dropdown menu item above.',
                          action: ElevatedButton.icon(
                            onPressed: () => _addMenuItem(),
                            icon: const Icon(Icons.add),
                            label: const Text('Add Menu Item'),
                            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                color: ct.surfaceAlt,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: ct.border),
                              ),
                              child: Row(
                                children: [
                                  Expanded(flex: 5, child: Text('Menu Item & Route', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ct.textMuted))),
                                  SizedBox(width: 90, child: Text('Type', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ct.textMuted))),
                                  SizedBox(width: 72, child: Text('Visible', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ct.textMuted))),
                                  SizedBox(width: 120, child: Text('Actions', textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: ct.textMuted))),
                                ],
                              ),
                            ),
                            for (int i = 0; i < topItems.length; i++) ...[
                              () {
                                final children = _items.where((ch) => ch['parent_id'] == topItems[i]['id']).toList();
                                return _menuTreeRow(
                                  ct,
                                  topItems[i],
                                  isChild: false,
                                  hasChildren: children.isNotEmpty,
                                  canMoveUp: i > 0,
                                  canMoveDown: i < topItems.length - 1,
                                  onMoveUp: () => _swapSiblingOrder(topItems, i, -1),
                                  onMoveDown: () => _swapSiblingOrder(topItems, i, 1),
                                );
                              }(),
                              for (int ci = 0; ci < _items.where((ch) => ch['parent_id'] == topItems[i]['id']).length; ci++)
                                () {
                                  final children = _items.where((ch) => ch['parent_id'] == topItems[i]['id']).toList();
                                  return _menuTreeRow(
                                    ct,
                                    children[ci],
                                    isChild: true,
                                    hasChildren: false,
                                    canMoveUp: ci > 0,
                                    canMoveDown: ci < children.length - 1,
                                    onMoveUp: () => _swapSiblingOrder(children, ci, -1),
                                    onMoveDown: () => _swapSiblingOrder(children, ci, 1),
                                  );
                                }(),
                            ],
                          ],
                        ),
                );

                final rightCol = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSSectionCard(
                      title: 'Menu Item Settings',
                      icon: Icons.tune_rounded,
                      child: _selectedItem == null
                          ? const CMSEmptyState(icon: Icons.touch_app_outlined, title: 'Select an item', message: 'Click any item in the menu tree to edit its label, target page, icon or visibility.')
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                CMSFormField(label: 'Display Label', controller: _labelCtrl, required: true),
                                const SizedBox(height: 10),
                                CMSLookupDropdown(
                                  lookupKey: 'CMS_NAV_LINK_TYPE',
                                  value: _linkType,
                                  label: 'Link Type',
                                  onChanged: (v) => setState(() => _linkType = v ?? 'internal'),
                                ),
                                const SizedBox(height: 10),
                                if (_linkType == 'internal' || _linkType == 'page')
                                  CMSPageDropdown(
                                    pages: _pages,
                                    valueSlugOrRoute: _targetUrlCtrl.text,
                                    label: 'Internal Target Page',
                                    onChanged: (v) {
                                      if (v != null) setState(() => _targetUrlCtrl.text = v);
                                    },
                                  )
                                else
                                  CMSFormField(label: 'External URL / Section Anchor', controller: _targetUrlCtrl),
                                const SizedBox(height: 10),
                                CMSLookupDropdown(
                                  lookupKey: 'CMS_ICON_OPTION',
                                  value: _iconName,
                                  label: 'Icon',
                                  onChanged: (v) => setState(() => _iconName = v ?? 'info_outline'),
                                ),
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: _itemVisible,
                                  title: Text('Visible on Website', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                                  onChanged: (v) => setState(() => _itemVisible = v),
                                ),
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: _openNewTab,
                                  title: Text('Open in New Tab', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                                  onChanged: (v) => setState(() => _openNewTab = v),
                                ),
                                const SizedBox(height: 8),
                                ElevatedButton.icon(
                                  onPressed: _saveSelectedItem,
                                  icon: const Icon(Icons.save_outlined, size: 16),
                                  label: const Text('Save Menu Item'),
                                  style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                                ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 14),
                    CMSSectionCard(
                      title: 'Live Preview (Header)',
                      icon: Icons.preview_outlined,
                      child: Theme(
                        data: ThemeData(useMaterial3: true, brightness: Brightness.light),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: ct.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  WebsiteMediaImage(
                                    url: bundle.displayLogoUrl,
                                    fallbackAsset: 'brand_crest_logo.png',
                                    width: 24,
                                    height: 24,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      bundle.displayBrandName.isNotEmpty ? bundle.displayBrandName : 'Institute Portal',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF0B3A82)),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(color: const Color(0xFF1D63DC), borderRadius: BorderRadius.circular(6)),
                                    child: Text(_ctaLabelCtrl.text.isEmpty ? 'Apply Now' : _ctaLabelCtrl.text, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Colors.white)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: topItems.where((i) => i['is_visible'] != false).take(6).map((t) {
                                  final isSel = _selectedItem?['id'] == t['id'];
                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isSel ? const Color(0xFFDBEAFE) : const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      (t['label'] ?? '').toString(),
                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: isSel ? const Color(0xFF1D63DC) : const Color(0xFF334155)),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    CMSSectionCard(
                      title: 'Quick Actions',
                      icon: Icons.bolt_rounded,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _addMenuItem(),
                            icon: const Icon(Icons.add, size: 15),
                            label: const Text('Add Menu Item', style: TextStyle(fontSize: 12)),
                          ),
                          OutlinedButton.icon(
                            onPressed: _selectedItem != null && _selectedItem!['parent_id'] == null
                                ? () => _addMenuItem(parentId: _selectedItem!['id'].toString())
                                : null,
                            icon: const Icon(Icons.subdirectory_arrow_right_rounded, size: 15),
                            label: const Text('Add Submenu', style: TextStyle(fontSize: 12)),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => setState(() => _activeTab = 1),
                            icon: const Icon(Icons.link_off_rounded, size: 15),
                            label: Text('Broken Links (${_brokenLinks.length})', style: const TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 225, child: menusCol),
                      const SizedBox(width: 14),
                      Expanded(flex: 5, child: treeCol),
                      const SizedBox(width: 14),
                      SizedBox(width: 325, child: rightCol),
                    ],
                  );
                }
                return Column(children: [menusCol, const SizedBox(height: 14), treeCol, const SizedBox(height: 14), rightCol]);
              },
            )
          else if (_activeTab == 1)
            CMSSectionCard(
              title: 'Broken Internal Menu Links',
              icon: Icons.link_off_rounded,
              child: _brokenLinks.isEmpty
                  ? const CMSEmptyState(icon: Icons.check_circle_outline, title: 'All menu links are healthy!', message: 'Every navigation item resolves cleanly to an active published page or system route.')
                  : Column(
                      children: [
                        for (final b in _brokenLinks)
                          ListTile(
                            leading: const Icon(Icons.warning_amber_rounded, color: CmsColors.amber),
                            title: Text('${b['label']} → ${b['target_url']}', style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                            trailing: ElevatedButton(
                              onPressed: () => setState(() => _activeTab = 0),
                              style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                              child: const Text('Repair Link'),
                            ),
                          ),
                      ],
                    ),
            )
          else if (_activeTab == 2)
            CMSSectionCard(
              title: 'Header Settings',
              icon: Icons.web_asset_rounded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    value: _utilityBar,
                    title: Text('Show Top Utility Bar (Address, Phone, Portal Login Link)', style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark)),
                    onChanged: (v) => setState(() => _utilityBar = v),
                  ),
                  const SizedBox(height: 12),
                  CMSFormField(label: 'Header Primary CTA Button Label', controller: _ctaLabelCtrl),
                  const SizedBox(height: 10),
                  CMSPageDropdown(
                    pages: _pages,
                    valueSlugOrRoute: _ctaRouteCtrl.text,
                    label: 'Header CTA Target Page',
                    onChanged: (v) {
                      if (v != null) _ctaRouteCtrl.text = v;
                    },
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await ref.read(websiteCmsRepositoryProvider).saveTheme({
                          'utility_bar_enabled': _utilityBar,
                          'header_cta_label': _ctaLabelCtrl.text.trim(),
                          'header_cta_route': _ctaRouteCtrl.text.trim(),
                        });
                        ref.invalidate(instituteWebsiteProvider);
                        if (mounted) messenger.showSnackBar(const SnackBar(content: Text('Header settings updated.')));
                      },
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Save Header Settings'),
                      style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                    ),
                  ),
                ],
              ),
            )
          else
            CMSSectionCard(
              title: 'Footer Settings',
              icon: Icons.call_to_action_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSFormField(label: 'Footer Institute Description', controller: _footerDescCtrl, maxLines: 3),
                  const SizedBox(height: 10),
                  CMSFormField(label: 'Copyright Notice', controller: _footerCopyrightCtrl, hint: 'Leave blank to use dynamic institute copyright'),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await ref.read(websiteCmsRepositoryProvider).saveTheme({
                          'footer_layout': {
                            'description': _footerDescCtrl.text.trim(),
                            'copyright': _footerCopyrightCtrl.text.trim(),
                          },
                        });
                        ref.invalidate(instituteWebsiteProvider);
                        if (mounted) messenger.showSnackBar(const SnackBar(content: Text('Footer settings saved.')));
                      },
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Save Footer Settings'),
                      style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _menuTreeRow(
    CmsTheme ct,
    Map<String, dynamic> it, {
    required bool isChild,
    required bool hasChildren,
    required bool canMoveUp,
    required bool canMoveDown,
    required VoidCallback onMoveUp,
    required VoidCallback onMoveDown,
  }) {
    final sel = _selectedItem?['id'] == it['id'];
    final visible = it['is_visible'] != false;
    final ltype = (it['link_type'] ?? 'internal').toString().toLowerCase();
    final typeLabel = hasChildren ? 'Dropdown' : (ltype == 'external' ? 'External' : 'Page');
    final typeColor = hasChildren ? CmsColors.purple : (ltype == 'external' ? CmsColors.amber : ct.primary);

    return InkWell(
      onTap: () => setState(() => _selectItem(it)),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: EdgeInsets.only(left: isChild ? 26 : 0, bottom: 7),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: sel ? ct.primary.withValues(alpha: ct.isDark ? 0.16 : 0.08) : ct.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: sel ? ct.primary : ct.border, width: sel ? 1.5 : 1),
        ),
        child: Row(
          children: [
            Icon(Icons.drag_indicator_rounded, size: 16, color: ct.textMuted),
            const SizedBox(width: 6),
            Icon(resolveWebsiteIcon(it['icon_name']?.toString()), size: 17, color: ct.primary),
            const SizedBox(width: 10),
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (it['label'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ct.heading),
                  ),
                  Text(
                    (it['target_url'] ?? '/').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: ct.textMuted),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: typeColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
              child: Text(typeLabel, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: typeColor)),
            ),
            const SizedBox(width: 8),
            Transform.scale(
              scale: 0.78,
              child: Switch(
                value: visible,
                onChanged: (v) => _toggleVisibility(it, v),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.arrow_upward_rounded, size: 15, color: canMoveUp ? ct.textMuted : ct.border),
                  tooltip: 'Move Up',
                  visualDensity: VisualDensity.compact,
                  onPressed: canMoveUp ? onMoveUp : null,
                ),
                IconButton(
                  icon: Icon(Icons.arrow_downward_rounded, size: 15, color: canMoveDown ? ct.textMuted : ct.border),
                  tooltip: 'Move Down',
                  visualDensity: VisualDensity.compact,
                  onPressed: canMoveDown ? onMoveDown : null,
                ),
                if (!isChild)
                  IconButton(
                    icon: Icon(Icons.add_circle_outline, size: 16, color: ct.primary),
                    tooltip: 'Add Submenu',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _addMenuItem(parentId: it['id'].toString()),
                  ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                  tooltip: 'Delete',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    await ref.read(websiteCmsRepositoryProvider).deleteNavigationItem(it['id'].toString());
                    ref.invalidate(instituteWebsiteProvider);
                    _selectMenu(_activeMenuKey);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
