import 'dart:convert';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_section_renderer.dart';
import '../institute_website_models.dart';
import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_page_seo_studio.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screens 3 & 4 — Dedicated Edit Page & 3-Panel Visual Page Builder
/// (`/admin/website/pages/:id/edit`, `/admin/website/builder`, `/admin/website/builder/:id`).
class WebsiteCmsPageBuilderScreen extends ConsumerStatefulWidget {
  final String? pageId;
  final bool openSettingsOnLoad;

  const WebsiteCmsPageBuilderScreen({
    super.key,
    this.pageId,
    this.openSettingsOnLoad = false,
  });

  @override
  ConsumerState<WebsiteCmsPageBuilderScreen> createState() => _WebsiteCmsPageBuilderScreenState();
}

class _WebsiteCmsPageBuilderScreenState extends ConsumerState<WebsiteCmsPageBuilderScreen> with TickerProviderStateMixin {
  bool _loading = true;
  bool _saving = false;
  String? _error;

  List<Map<String, dynamic>> _allPages = [];
  List<Map<String, dynamic>> _templates = [];
  List<Map<String, dynamic>> _campuses = [];
  Map<String, dynamic> _pageData = {};
  List<Map<String, dynamic>> _sections = [];
  List<Map<String, dynamic>> _versions = [];
  String? _activePageId;
  int _selectedSectionIdx = 0;

  // Undo / Redo stacks of JSON-encoded section snapshots
  final List<String> _undoStack = [];
  final List<String> _redoStack = [];

  String _previewMode = 'desktop';
  String _templateCategory = 'all';
  String _templateSearch = '';
  int _mobilePanelIdx = 1; // 0 = Library, 1 = Canvas, 2 = Settings
  late TabController _inspectorTabs;
  final ScrollController _canvasScrollCtrl = ScrollController();
  final Map<int, GlobalKey> _canvasSectionKeys = {};

  // Active section quick controllers (synced when selecting section)
  final _secTitleCtrl = TextEditingController();
  final _secEyebrowCtrl = TextEditingController();
  final _secSubtitleCtrl = TextEditingController();
  final _secBodyCtrl = TextEditingController();
  final _secDescCtrl = TextEditingController();
  final _secImgCtrl = TextEditingController();
  final _secPrimaryLabelCtrl = TextEditingController();
  final _secPrimaryRouteCtrl = TextEditingController();
  final _secSecondaryLabelCtrl = TextEditingController();
  final _secSecondaryRouteCtrl = TextEditingController();
  final _secVideoCtrl = TextEditingController();
  final _secYearsCtrl = TextEditingController();
  final _secDefaultYearCtrl = TextEditingController();
  final _secDownloadLabelCtrl = TextEditingController();
  final _secDownloadUrlCtrl = TextEditingController();
  final _secKeyEventsHeadingCtrl = TextEditingController();
  final _secBgHexCtrl = TextEditingController();
  final _secTextHexCtrl = TextEditingController();
  final _secCardBgHexCtrl = TextEditingController();
  final _secAccentHexCtrl = TextEditingController();
  final _secIdAttrCtrl = TextEditingController();
  final _secCssClassCtrl = TextEditingController();
  int _selectedSlideIdx = 0;

  @override
  void initState() {
    super.initState();
    _inspectorTabs = TabController(length: 4, vsync: this);
    _loadInitial();
  }

  @override
  void didUpdateWidget(WebsiteCmsPageBuilderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pageId != oldWidget.pageId && widget.pageId != null && widget.pageId != _activePageId) {
      _loadPage(widget.pageId!);
    }
  }

  @override
  void dispose() {
    _inspectorTabs.dispose();
    _canvasScrollCtrl.dispose();
    _secTitleCtrl.dispose();
    _secEyebrowCtrl.dispose();
    _secSubtitleCtrl.dispose();
    _secBodyCtrl.dispose();
    _secDescCtrl.dispose();
    _secImgCtrl.dispose();
    _secPrimaryLabelCtrl.dispose();
    _secPrimaryRouteCtrl.dispose();
    _secSecondaryLabelCtrl.dispose();
    _secSecondaryRouteCtrl.dispose();
    _secVideoCtrl.dispose();
    _secYearsCtrl.dispose();
    _secDefaultYearCtrl.dispose();
    _secDownloadLabelCtrl.dispose();
    _secDownloadUrlCtrl.dispose();
    _secKeyEventsHeadingCtrl.dispose();
    _secBgHexCtrl.dispose();
    _secTextHexCtrl.dispose();
    _secCardBgHexCtrl.dispose();
    _secAccentHexCtrl.dispose();
    _secIdAttrCtrl.dispose();
    _secCssClassCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.listPages(),
        repo.listSectionTemplates(),
        repo.fetchCampuses(),
      ]);
      _allPages = res[0];
      _templates = res[1];
      _campuses = res[2];

      String? targetId = widget.pageId;
      if (targetId == null || targetId.isEmpty) {
        final home = _allPages.where((p) => p['is_homepage'] == true || (p['slug'] ?? '') == 'home');
        targetId = home.isNotEmpty ? home.first['id'].toString() : (_allPages.isNotEmpty ? _allPages.first['id'].toString() : null);
      }
      if (targetId != null) {
        await _loadPage(targetId, skipSetLoading: true);
      }
      if (widget.openSettingsOnLoad && mounted && _pageData.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _openPageSettingsModal());
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadPage(String pageId, {bool skipSetLoading = false}) async {
    if (!skipSetLoading) setState(() => _loading = true);
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      final detail = await repo.getPageDetail(pageId);
      final versions = await repo.listPageVersions(pageId);
      final page = (detail['page'] as Map?)?.cast<String, dynamic>() ?? const {};
      final secs = (detail['sections'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (mounted) {
        setState(() {
          _activePageId = pageId;
          _pageData = page;
          _sections = secs;
          _versions = versions;
          _undoStack.clear();
          _redoStack.clear();
          _selectedSectionIdx = 0;
        });
        _syncInspectorControllers();
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (!skipSetLoading && mounted) setState(() => _loading = false);
    }
  }

  void _pushUndo() {
    _undoStack.add(jsonEncode(_sections));
    if (_undoStack.length > 30) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(jsonEncode(_sections));
    final prev = jsonDecode(_undoStack.removeLast()) as List;
    setState(() {
      _sections = prev.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (_selectedSectionIdx >= _sections.length) _selectedSectionIdx = (_sections.length - 1).clamp(0, 999);
    });
    _syncInspectorControllers();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(jsonEncode(_sections));
    final next = jsonDecode(_redoStack.removeLast()) as List;
    setState(() {
      _sections = next.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    });
    _syncInspectorControllers();
  }

  void _syncInspectorControllers() {
    if (_sections.isEmpty || _selectedSectionIdx < 0 || _selectedSectionIdx >= _sections.length) return;
    final sec = _sections[_selectedSectionIdx];
    final cfg = (sec['config'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final style = (sec['style_config'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};

    _secTitleCtrl.text = (cfg['title'] ?? sec['title'] ?? '').toString();
    _secEyebrowCtrl.text = (cfg['eyebrow'] ?? '').toString();
    _secSubtitleCtrl.text = (cfg['subtitle'] ?? sec['subtitle'] ?? '').toString();
    _secBodyCtrl.text = (cfg['body'] ?? cfg['content_md'] ?? cfg['html'] ?? '').toString();
    _secDescCtrl.text = (cfg['description'] ?? '').toString();
    _secImgCtrl.text = (cfg['image_url'] ?? '').toString();
    _secPrimaryLabelCtrl.text = (cfg['primary_label'] ?? cfg['label'] ?? '').toString();
    _secPrimaryRouteCtrl.text = (cfg['primary_route'] ?? cfg['route'] ?? '').toString();
    _secSecondaryLabelCtrl.text = (cfg['secondary_label'] ?? '').toString();
    _secSecondaryRouteCtrl.text = (cfg['secondary_route'] ?? '').toString();
    _secVideoCtrl.text = (cfg['video_url'] ?? '').toString();
    final yrs = (cfg['years'] as List? ?? const []).map((e) => e.toString()).join(', ');
    _secYearsCtrl.text = yrs;
    _secDefaultYearCtrl.text = (cfg['default_year'] ?? '').toString();
    _secDownloadLabelCtrl.text = (cfg['download_label'] ?? '').toString();
    _secDownloadUrlCtrl.text = (cfg['download_url'] ?? '').toString();
    _secKeyEventsHeadingCtrl.text = (cfg['key_events_heading'] ?? '').toString();
    _secBgHexCtrl.text = (style['background_color'] ?? '').toString();
    _secTextHexCtrl.text = (style['text_color'] ?? '').toString();
    _secCardBgHexCtrl.text = (style['card_bg_color'] ?? '').toString();
    _secAccentHexCtrl.text = (style['accent_color'] ?? '').toString();
    _secIdAttrCtrl.text = (style['section_id'] ?? '').toString();
    _secCssClassCtrl.text = (style['css_class'] ?? '').toString();
    _selectedSlideIdx = 0;
  }

  void _mutateSelectedConfig(String key, dynamic val) {
    if (_sections.isEmpty || _selectedSectionIdx >= _sections.length) return;
    _pushUndo();
    setState(() {
      final sec = Map<String, dynamic>.from(_sections[_selectedSectionIdx]);
      final cfg = Map<String, dynamic>.from((sec['config'] as Map?) ?? {});
      cfg[key] = val;
      sec['config'] = cfg;
      if (key == 'title') sec['title'] = val?.toString();
      if (key == 'subtitle') sec['subtitle'] = val?.toString();
      _sections[_selectedSectionIdx] = sec;
    });
  }

  void _mutateSelectedStyle(String key, dynamic val) {
    if (_sections.isEmpty || _selectedSectionIdx >= _sections.length) return;
    _pushUndo();
    setState(() {
      final sec = Map<String, dynamic>.from(_sections[_selectedSectionIdx]);
      final st = Map<String, dynamic>.from((sec['style_config'] as Map?) ?? {});
      st[key] = val;
      sec['style_config'] = st;
      _sections[_selectedSectionIdx] = sec;
    });
  }

  void _addTemplate(Map<String, dynamic> tpl, {int? insertAt}) {
    _pushUndo();
    final cfgRaw = tpl['default_config'];
    final defaultCfg = cfgRaw is Map ? Map<String, dynamic>.from(cfgRaw) : <String, dynamic>{};
    if ((defaultCfg['title'] ?? '').toString().isEmpty) {
      defaultCfg['title'] = (tpl['display_name'] ?? 'New Section').toString();
    }
    final newSec = <String, dynamic>{
      'section_type': (tpl['section_type'] ?? 'rich_text').toString(),
      'title': (tpl['display_name'] ?? 'New Section').toString(),
      'config': defaultCfg,
      'style_config': <String, dynamic>{'width_mode': 'boxed', 'padding_y': 40},
      'is_visible': true,
    };
    setState(() {
      final idx = insertAt != null ? insertAt.clamp(0, _sections.length) : _sections.length;
      _sections.insert(idx, newSec);
      _selectedSectionIdx = idx;
      _mobilePanelIdx = 2;
    });
    _syncInspectorControllers();
  }

  void _duplicateSection(int idx) {
    _pushUndo();
    final copy = jsonDecode(jsonEncode(_sections[idx])) as Map<String, dynamic>;
    copy.remove('id');
    copy['title'] = '${copy['title'] ?? 'Section'} (Copy)';
    setState(() {
      _sections.insert(idx + 1, copy);
      _selectedSectionIdx = idx + 1;
    });
    _syncInspectorControllers();
  }

  void _moveSection(int oldIdx, int newIdx) {
    if (newIdx < 0 || newIdx >= _sections.length || oldIdx == newIdx) return;
    _pushUndo();
    setState(() {
      final item = _sections.removeAt(oldIdx);
      _sections.insert(newIdx, item);
      _selectedSectionIdx = newIdx;
    });
  }

  void _deleteSection(int idx) {
    _pushUndo();
    setState(() {
      _sections.removeAt(idx);
      if (_selectedSectionIdx >= _sections.length) {
        _selectedSectionIdx = (_sections.length - 1).clamp(0, 999);
      }
    });
    _syncInspectorControllers();
  }

  Future<void> _save({bool publish = false}) async {
    if (_activePageId == null) return;
    setState(() => _saving = true);
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      final saved = await repo.bulkSaveSections(
        _activePageId!,
        _sections,
        changeNote: publish ? 'Published via Visual Page Builder' : 'Saved Draft',
      );
      if (publish) {
        await repo.transitionPageWorkflow(_activePageId!, 'published');
      } else if ((_pageData['workflow_status'] ?? 'draft') == 'published') {
        // Keep currently published status unless explicitly changed
      }
      _sections = saved;
      _versions = await repo.listPageVersions(_activePageId!);
      final slug = (_pageData['slug'] ?? '').toString();
      invalidateAllPublicWebsiteProviders(ref, slug);
      if (mounted) {
        setState(() {
          if (publish) _pageData['workflow_status'] = 'published';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(publish ? 'Page changes published to live website!' : 'Draft saved with version snapshot.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save error: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openPageSettingsModal() async {
    final titleCtrl = TextEditingController(text: (_pageData['title'] ?? '').toString());
    final slugCtrl = TextEditingController(text: (_pageData['slug'] ?? '').toString());
    final subCtrl = TextEditingController(text: (_pageData['subtitle'] ?? '').toString());
    final eyebrowCtrl = TextEditingController(text: (_pageData['eyebrow'] ?? '').toString());
    final heroImgCtrl = TextEditingController(text: (_pageData['hero_image_url'] ?? '').toString());
    final seoCtrl = PageSeoController(page: _pageData);
    String cat = (_pageData['page_group'] ?? 'custom').toString();
    String pType = (_pageData['page_type'] ?? 'standard').toString();
    String campusId = (_pageData['campus_id'] ?? 'all').toString();

    final railRaw = _pageData['right_rail_config'];
    List<Map<String, dynamic>> railCards = (railRaw is Map && railRaw['cards'] is List)
        ? (railRaw['cards'] as List).whereType<Map>().map((e) => jsonDecode(jsonEncode(e)) as Map<String, dynamic>).toList()
        : <Map<String, dynamic>>[];

    final bundle = ref.read(instituteWebsiteProvider).valueOrNull;
    final instName = (bundle?.displayBrandName.trim().isNotEmpty == true)
        ? bundle!.displayBrandName
        : (bundle?.institute.name ?? 'Institute Portal');
    final logoUrl = bundle?.displayLogoUrl ?? '';

    int modalTab = 0; // 0 = General & Hero, 1 = Right Rail, 2 = SEO & SERP Studio
    int seoSubTab = 0;
    bool serpMobile = false;
    bool savingModal = false;

    final ct = CmsTheme.of(context);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final seoEval = evaluatePageSeo(
            title: titleCtrl.text,
            slug: slugCtrl.text,
            seoTitle: seoCtrl.seoTitleCtrl.text,
            seoDescription: seoCtrl.seoDescCtrl.text,
            focusKeyword: seoCtrl.focusKwCtrl.text,
            canonicalUrl: seoCtrl.canonicalCtrl.text,
            ogImageUrl: seoCtrl.ogImgCtrl.text.trim().isNotEmpty ? seoCtrl.ogImgCtrl.text : heroImgCtrl.text,
            indexingEnabled: seoCtrl.indexingEnabled,
            jsonLdText: seoCtrl.jsonLdCtrl.text,
          );
          final scoreColor = seoEval.score >= 80
              ? CmsColors.emerald
              : (seoEval.score >= 50 ? CmsColors.amber : CmsColors.rose);

          return Dialog(
            backgroundColor: ct.card,
            insetPadding: const EdgeInsets.all(20),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120, maxHeight: 820),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    decoration: BoxDecoration(
                      color: ct.surfaceAlt,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                      border: Border(bottom: BorderSide(color: ct.border)),
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: ct.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(Icons.tune_rounded, color: ct.primary, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Page Settings, Right Rail & SEO Studio', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ct.heading)),
                                Text('${titleCtrl.text.trim().isEmpty ? 'Page' : titleCtrl.text.trim()}  •  /${slugCtrl.text.trim()}', style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                              ],
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                              decoration: BoxDecoration(
                                color: scoreColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: scoreColor.withValues(alpha: 0.45)),
                              ),
                              child: Text('SEO Score: ${seoEval.score}/100', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: scoreColor)),
                            ),
                            if (modalTab == 2)
                              OutlinedButton.icon(
                                onPressed: () => setDlg(() {
                                  seoCtrl.generateSmartSeo(
                                    pageTitle: titleCtrl.text.trim(),
                                    pageSubtitle: subCtrl.text.trim(),
                                    pageGroup: cat,
                                    slug: slugCtrl.text.trim(),
                                    heroImgUrl: heroImgCtrl.text.trim(),
                                    instituteName: instName,
                                  );
                                }),
                                icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                                label: const Text('Auto-Generate Smart SEO'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  // 3 Pill Tabs
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: CMSPillTabBar(
                      selectedIndex: modalTab,
                      onSelected: (i) => setDlg(() => modalTab = i),
                      tabs: [
                        ('General & Hero', Icons.web_asset_rounded, null),
                        ('Right Rail Cards', Icons.view_sidebar_outlined, '${railCards.length}'),
                        ('SEO & SERP Studio', Icons.travel_explore_rounded, '${seoEval.score}/100'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Body
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                      child: modalTab == 0
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: CMSFormField(label: 'Page Title', controller: titleCtrl, required: true, onChanged: (_) => setDlg(() {}))),
                                    const SizedBox(width: 12),
                                    Expanded(child: CMSFormField(label: 'URL Slug', controller: slugCtrl, required: true, onChanged: (_) => setDlg(() {}))),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                CMSFormField(label: 'Eyebrow Badge', controller: eyebrowCtrl),
                                const SizedBox(height: 10),
                                CMSFormField(label: 'Page Description / Subtitle', controller: subCtrl, maxLines: 2),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(child: CMSLookupDropdown(lookupKey: 'CMS_PAGE_CATEGORY', value: cat, label: 'Category', onChanged: (v) => setDlg(() => cat = v ?? cat))),
                                    const SizedBox(width: 10),
                                    Expanded(child: CMSLookupDropdown(lookupKey: 'CMS_PAGE_TYPE', value: pType, label: 'Page Type', onChanged: (v) => setDlg(() => pType = v ?? pType))),
                                    const SizedBox(width: 10),
                                    Expanded(child: CMSCampusDropdown(campuses: _campuses, value: campusId, label: 'Campus', onChanged: (v) => setDlg(() => campusId = v ?? 'all'))),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                CMSImageUploader(label: 'Hero / Featured Image', controller: heroImgCtrl, onChanged: () => setDlg(() {})),
                              ],
                            )
                          : modalTab == 1
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text('Right Rail Cards (${railCards.length})', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: ct.heading)),
                                        ElevatedButton.icon(
                                          onPressed: () => setDlg(() {
                                            railCards.add({
                                              'type': 'downloads_box',
                                              'title': 'Quick Downloads',
                                              'icon': 'download',
                                              'items': [{'label': 'Brochure (PDF)', 'url': '/api/v1/public/documents/prospectus.pdf'}],
                                            });
                                          }),
                                          icon: const Icon(Icons.add, size: 15),
                                          label: const Text('Add Rail Card', style: TextStyle(fontSize: 12)),
                                          style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    for (int ri = 0; ri < railCards.length; ri++)
                                      Builder(
                                        builder: (_) {
                                          final rc = railCards[ri];
                                          final rcType = (rc['type'] ?? 'card').toString();
                                          final imgKey = rc.containsKey('main_image')
                                              ? 'main_image'
                                              : (rc.containsKey('thumb') ? 'thumb' : (rc.containsKey('image') ? 'image' : 'image_url'));
                                          final curImg = (rc[imgKey] ?? rc['image_url'] ?? rc['main_image'] ?? rc['thumb'] ?? '').toString();
                                          final showImageEditor = curImg.isNotEmpty || rcType == 'video_card' || rcType == 'campus_media' || rcType == 'principal_card';
                                          final subKey = rc.containsKey('caption')
                                              ? 'caption'
                                              : (rc.containsKey('body') ? 'body' : 'subtitle');
                                          return Container(
                                            margin: const EdgeInsets.only(bottom: 10),
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.stretch,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: TextFormField(
                                                        initialValue: (rc['title'] ?? '').toString(),
                                                        decoration: InputDecoration(
                                                          labelText: 'Card Title ($rcType)',
                                                          isDense: true,
                                                          border: const OutlineInputBorder(),
                                                        ),
                                                        onChanged: (v) => railCards[ri]['title'] = v,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    IconButton(
                                                      icon: const Icon(Icons.delete_outline, color: CmsColors.rose, size: 18),
                                                      onPressed: () => setDlg(() => railCards.removeAt(ri)),
                                                    ),
                                                  ],
                                                ),
                                                if (rc.containsKey('caption') || rc.containsKey('subtitle') || rc.containsKey('body') || rcType == 'video_card' || rcType == 'help_box' || rcType == 'note_box') ...[
                                                  const SizedBox(height: 8),
                                                  TextFormField(
                                                    initialValue: (rc[subKey] ?? '').toString(),
                                                    maxLines: 2,
                                                    decoration: const InputDecoration(
                                                      labelText: 'Card Subtitle / Caption',
                                                      isDense: true,
                                                      border: OutlineInputBorder(),
                                                    ),
                                                    onChanged: (v) => railCards[ri][subKey] = v,
                                                  ),
                                                ],
                                                if (showImageEditor) ...[
                                                  const SizedBox(height: 8),
                                                  CMSInlineImageField(
                                                    label: 'Card Image / Thumbnail',
                                                    initialValue: curImg,
                                                    onChanged: (v) => setDlg(() {
                                                      railCards[ri][imgKey] = v;
                                                      if (imgKey != 'image_url') railCards[ri]['image_url'] = v;
                                                    }),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                  ],
                                )
                              : LayoutBuilder(
                                  builder: (_, lc) {
                                    final wide = lc.maxWidth >= 840;
                                    final left = PageSeoStudioEditorColumn(
                                      ctrl: seoCtrl,
                                      editorTab: seoSubTab,
                                      onTabChanged: (t) => setDlg(() => seoSubTab = t),
                                      onChanged: () => setDlg(() {}),
                                      pageTitle: titleCtrl.text.trim().isEmpty ? 'Page' : titleCtrl.text.trim(),
                                      instituteName: instName,
                                    );
                                    final right = PageSeoStudioPreviewColumn(
                                      ctrl: seoCtrl,
                                      eval: seoEval,
                                      pageTitle: titleCtrl.text.trim(),
                                      pageSubtitle: subCtrl.text.trim(),
                                      pageSlug: slugCtrl.text.trim(),
                                      instituteName: instName,
                                      logoUrl: logoUrl,
                                      serpMobile: serpMobile,
                                      onToggleSerpDevice: (m) => setDlg(() => serpMobile = m),
                                    );
                                    if (wide) {
                                      return Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(flex: 6, child: left),
                                          const SizedBox(width: 16),
                                          Expanded(flex: 5, child: right),
                                        ],
                                      );
                                    }
                                    return Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [left, const SizedBox(height: 16), right],
                                    );
                                  },
                                ),
                    ),
                  ),
                  // Footer Actions
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: BoxDecoration(
                      color: ct.surfaceAlt,
                      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                      border: Border(top: BorderSide(color: ct.border)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(onPressed: savingModal ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: savingModal
                              ? null
                              : () async {
                                  if (_activePageId == null) return;
                                  setDlg(() => savingModal = true);
                                  try {
                                    final existingMeta = _pageData['metadata'] is Map
                                        ? Map<String, dynamic>.from(_pageData['metadata'] as Map)
                                        : const <String, dynamic>{};
                                    final updated = await ref.read(websiteCmsRepositoryProvider).updatePageFull(_activePageId!, {
                                      'title': titleCtrl.text.trim(),
                                      'slug': slugCtrl.text.trim(),
                                      'subtitle': subCtrl.text.trim(),
                                      'eyebrow': eyebrowCtrl.text.trim(),
                                      'page_group': cat,
                                      'page_type': pType,
                                      'campus_id': campusId == 'all' ? null : campusId,
                                      'hero_image_url': heroImgCtrl.text.trim(),
                                      'right_rail_config': {'cards': railCards},
                                      ...seoCtrl.toPayload(existingMetadata: existingMeta),
                                      'change_note': 'Updated page settings & SEO (Score ${seoEval.score}/100)',
                                    });
                                    if (updated.isNotEmpty) {
                                      _pageData = updated;
                                    }
                                    final s = slugCtrl.text.trim();
                                    invalidateAllPublicWebsiteProviders(ref, s);
                                    if (ctx.mounted) Navigator.pop(ctx, true);
                                  } finally {
                                    if (ctx.mounted) setDlg(() => savingModal = false);
                                  }
                                },
                          icon: const Icon(Icons.save_outlined, size: 17),
                          label: Text(savingModal ? 'Saving...' : 'Save Page & SEO Settings'),
                          style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    seoCtrl.dispose();
    if (saved == true && mounted) setState(() {});
  }

  Future<void> _openVersionsModal() async {
    if (_activePageId == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Page Version History', style: TextStyle(fontWeight: FontWeight.w800, color: CmsColors.navy)),
        content: SizedBox(
          width: 460,
          height: 360,
          child: _versions.isEmpty
              ? const CMSEmptyState(icon: Icons.history, title: 'No saved revisions yet', message: 'Every draft save or publish records an automatic snapshot for instant rollback.')
              : ListView.separated(
                  itemCount: _versions.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final v = _versions[i];
                    return ListTile(
                      title: Text('Version ${v['version_number']} • ${v['change_note'] ?? 'Update'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      subtitle: Text('${v['created_at'] ?? ''}'.substring(0, ('${v['created_at'] ?? ''}'.length).clamp(0, 16)).replaceAll('T', ' '), style: const TextStyle(fontSize: 11.5)),
                      trailing: OutlinedButton(
                        onPressed: () async {
                          await ref.read(websiteCmsRepositoryProvider).rollbackPageVersion(_activePageId!, v['id'].toString());
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadPage(_activePageId!);
                        },
                        child: const Text('Restore'),
                      ),
                    );
                  },
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState(label: 'Loading Visual Page Builder...');
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _loadInitial);

    final bundleAsync = ref.watch(instituteWebsiteProvider);
    final liveBundle = bundleAsync.valueOrNull ??
        InstituteWebsiteBundle(
          institute: const InstituteInfo(id: '', name: 'Institute Preview', code: ''),
          theme: const InstituteThemeConfig(),
          navigation: InstituteWebsiteBundle.fallbackStructuralNav,
        );

    final ct = CmsTheme.of(context);
    final w = MediaQuery.of(context).size.width;
    final desktop3Col = w >= 1140;

    return Container(
      color: ct.bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Builder Toolbar (flush left-aligned across full workspace width)
          Container(
            width: double.infinity,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(color: ct.card, border: Border(bottom: BorderSide(color: ct.border))),
            child: Wrap(
              alignment: WrapAlignment.start,
              runAlignment: WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      onPressed: () => context.go('/admin/website/pages'),
                      icon: const Icon(Icons.arrow_back_rounded, size: 19),
                      tooltip: 'Back to Pages',
                    ),
                    AppSearchableDropdown<String>(
                      value: _activePageId,
                      items: _allPages.map((p) => p['id'].toString()).toList(),
                      itemLabel: (id) {
                        final m = _allPages.where((p) => p['id'].toString() == id);
                        if (m.isEmpty) return id;
                        return '${m.first['title']} (/${m.first['slug']})';
                      },
                      onChanged: (id) {
                        if (id != null && id != _activePageId) _loadPage(id);
                      },
                      width: 240,
                      dropdownWidth: 320,
                      compact: true,
                    ),
                    CMSStatusBadge(status: (_pageData['workflow_status'] ?? 'draft').toString()),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'desktop', icon: Icon(Icons.desktop_windows_rounded, size: 15)),
                        ButtonSegment(value: 'tablet', icon: Icon(Icons.tablet_mac_rounded, size: 15)),
                        ButtonSegment(value: 'mobile', icon: Icon(Icons.phone_iphone_rounded, size: 15)),
                      ],
                      selected: {_previewMode},
                      onSelectionChanged: (s) => setState(() => _previewMode = s.first),
                    ),
                    IconButton(onPressed: _undoStack.isEmpty ? null : _undo, icon: const Icon(Icons.undo_rounded, size: 18), tooltip: 'Undo'),
                    IconButton(onPressed: _redoStack.isEmpty ? null : _redo, icon: const Icon(Icons.redo_rounded, size: 18), tooltip: 'Redo'),
                    OutlinedButton.icon(onPressed: _openVersionsModal, icon: const Icon(Icons.history_rounded, size: 16), label: const Text('Versions')),
                    OutlinedButton.icon(onPressed: _openPageSettingsModal, icon: const Icon(Icons.tune_rounded, size: 16), label: const Text('Page Settings')),
                    OutlinedButton.icon(
                      onPressed: () {
                        final s = (_pageData['slug'] ?? '').toString().trim();
                        final path = (s == 'home' || s.isEmpty) ? '/?preview=1' : (s.startsWith('/') ? '$s?preview=1' : '/$s?preview=1');
                        context.go(path);
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Live Preview'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : () => _save(publish: false),
                      icon: const Icon(Icons.save_outlined, size: 16),
                      label: const Text('Save Draft'),
                    ),
                    ElevatedButton.icon(
                      onPressed: _saving ? null : () => _save(publish: true),
                      icon: const Icon(Icons.rocket_launch_rounded, size: 16),
                      label: Text(_saving ? 'Saving...' : 'Publish Changes'),
                      style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (!desktop3Col)
            Container(
              color: ct.card,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Sections')),
                  ButtonSegment(value: 1, label: Text('Canvas')),
                  ButtonSegment(value: 2, label: Text('Inspector')),
                ],
                selected: {_mobilePanelIdx},
                onSelectionChanged: (s) => setState(() => _mobilePanelIdx = s.first),
              ),
            ),

          Expanded(
            child: desktop3Col
                ? Row(
                    children: [
                      SizedBox(width: 268, child: _buildLeftSectionLibrary()),
                      Expanded(child: _buildCenterCanvas(liveBundle)),
                      SizedBox(width: 345, child: _buildRightInspector()),
                    ],
                  )
                : (_mobilePanelIdx == 0
                    ? _buildLeftSectionLibrary()
                    : _mobilePanelIdx == 1
                        ? _buildCenterCanvas(liveBundle)
                        : _buildRightInspector()),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftSectionLibrary() {
    final filtered = _templates.where((t) {
      if (_templateCategory != 'all' && (t['category'] ?? '').toString().toLowerCase() != _templateCategory.toLowerCase()) return false;
      if (_templateSearch.trim().isNotEmpty) {
        final q = _templateSearch.trim().toLowerCase();
        if (!(t['display_name'] ?? '').toString().toLowerCase().contains(q) &&
            !(t['section_type'] ?? '').toString().toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    final ct = CmsTheme.of(context);
    return Container(
      decoration: BoxDecoration(color: ct.card, border: Border(right: BorderSide(color: ct.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Add Section', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ct.heading)),
                Text('Drag or click + to insert block', style: TextStyle(fontSize: 11, color: ct.textMuted)),
                const SizedBox(height: 8),
                CMSSearchField(hint: 'Search sections...', onChanged: (v) => setState(() => _templateSearch = v)),
                const SizedBox(height: 8),
                CMSLookupDropdown(
                  lookupKey: 'CMS_SECTION_CATEGORY',
                  value: _templateCategory,
                  includeAllOption: true,
                  allLabel: 'All Categories',
                  onChanged: (v) => setState(() => _templateCategory = v ?? 'all'),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: ct.border),
          Expanded(
            flex: 6,
            child: ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: filtered.length,
              itemBuilder: (_, i) {
                final tpl = filtered[i];
                final card = Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: ct.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: ct.border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.drag_indicator_rounded, size: 16, color: ct.textMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((tpl['display_name'] ?? '').toString(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.heading)),
                            Text((tpl['category'] ?? '').toString(), style: TextStyle(fontSize: 10.5, color: ct.textMuted)),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.add_circle_outline_rounded, size: 18, color: ct.primary),
                        onPressed: () => _addTemplate(tpl),
                        tooltip: 'Add Section',
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                );
                return Draggable<Map<String, dynamic>>(
                  data: tpl,
                  feedback: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(width: 230, child: card),
                  ),
                  child: card,
                );
              },
            ),
          ),
          Divider(height: 1, color: ct.border),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            color: ct.surfaceAlt,
            child: Text('Page Sections (${_sections.length})', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
          ),
          Expanded(
            flex: 4,
            child: ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              itemCount: _sections.length,
              onReorderItem: (oldIndex, target) {
                _moveSection(oldIndex, target);
              },
              itemBuilder: (_, idx) {
                final s = _sections[idx];
                final selected = idx == _selectedSectionIdx;
                final vis = s['is_visible'] != false;
                return ListTile(
                  key: ValueKey('outline_${s['id'] ?? idx}_$idx'),
                  dense: true,
                  selected: selected,
                  selectedTileColor: ct.primary.withValues(alpha: 0.14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  onTap: () {
                    setState(() => _selectedSectionIdx = idx);
                    _syncInspectorControllers();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final secCtx = _canvasSectionKeys[idx]?.currentContext;
                      if (secCtx != null) {
                        Scrollable.ensureVisible(
                          secCtx,
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeInOut,
                          alignment: 0.08,
                        );
                      }
                    });
                  },
                  title: Text(
                    '${idx + 1}. ${(s['title'] ?? s['section_type'] ?? '').toString()}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: vis ? ct.heading : ct.textMuted),
                  ),
                  trailing: IconButton(
                    icon: Icon(vis ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 15),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _pushUndo();
                      setState(() => _sections[idx]['is_visible'] = !vis);
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCenterCanvas(InstituteWebsiteBundle bundle) {
    final ct = CmsTheme.of(context);
    return DragTarget<Map<String, dynamic>>(
      onAcceptWithDetails: (details) => _addTemplate(details.data),
      builder: (_, candidateData, __) {
        final draggingOver = candidateData.isNotEmpty;
        return Container(
          color: draggingOver ? ct.primary.withValues(alpha: 0.12) : ct.bg,
          padding: const EdgeInsets.all(14),
          child: CMSResponsivePreview(
            mode: _previewMode,
            child: _sections.isEmpty
                ? const Center(
                    child: CMSEmptyState(
                      icon: Icons.add_to_photos_outlined,
                      title: 'Empty Page Canvas',
                      message: 'Drag sections from the left panel or click + next to any template to start building this page.',
                    ),
                  )
                : SingleChildScrollView(
                    controller: _canvasScrollCtrl,
                    padding: const EdgeInsets.only(bottom: 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int idx = 0; idx < _sections.length; idx++)
                          () {
                            final raw = _sections[idx];
                            final selected = idx == _selectedSectionIdx;
                            final visible = raw['is_visible'] != false;
                            final sectionModel = WebsitePageSection.fromJson({...raw, 'sort_order': idx + 1});
                            final secKey = _canvasSectionKeys.putIfAbsent(idx, () => GlobalKey());
                            return Column(
                              key: secKey,
                              children: [
                                if (idx == 0)
                                  Container(
                                    margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFDDE6F2)),
                                    ),
                                    child: Row(
                                      children: [
                                        WebsiteMediaImage(
                                          url: bundle.displayLogoUrl,
                                          fallbackAsset: 'brand_crest_logo.png',
                                          width: 28,
                                          height: 28,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            bundle.displayBrandName.isNotEmpty ? bundle.displayBrandName : 'Institute Portal',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0B3A82)),
                                          ),
                                        ),
                                        const Text('Home   About Us   Academics   Admissions   Contact', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                                        const SizedBox(width: 10),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(color: const Color(0xFF1D63DC), borderRadius: BorderRadius.circular(6)),
                                          child: Text(bundle.theme.headerCtaLabel.isEmpty ? 'Apply Now' : bundle.theme.headerCtaLabel, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white)),
                                        ),
                                      ],
                                    ),
                                  ),
                                InkWell(
                                  onTap: () {
                                    setState(() {
                                      _selectedSectionIdx = idx;
                                      _mobilePanelIdx = 2;
                                    });
                                    _syncInspectorControllers();
                                  },
                                  child: Container(
                                    margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: selected ? ct.primary : const Color(0xFFDDE6F2),
                                        width: selected ? 2 : 1,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Stack(
                                      children: [
                                        Opacity(
                                          opacity: visible ? 1.0 : 0.42,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(8),
                                            child: IgnorePointer(
                                              child: InstituteSectionRenderer(bundle: bundle, sections: [sectionModel]),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 6,
                                          left: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                            decoration: BoxDecoration(color: selected ? ct.primary : const Color(0xFF0B3A82).withValues(alpha: 0.85), borderRadius: BorderRadius.circular(7)),
                                            child: Text(
                                              '${raw['title'] ?? raw['section_type']}${visible ? '' : ' (Hidden)'}',
                                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                                            ),
                                          ),
                                        ),
                                        if (selected)
                                          Positioned(
                                            top: 6,
                                            right: 8,
                                            child: Container(
                                              decoration: BoxDecoration(color: ct.primary, borderRadius: BorderRadius.circular(8)),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  IconButton(icon: const Icon(Icons.arrow_upward, size: 15, color: Colors.white), onPressed: idx > 0 ? () => _moveSection(idx, idx - 1) : null, visualDensity: VisualDensity.compact, tooltip: 'Move Up'),
                                                  IconButton(icon: const Icon(Icons.arrow_downward, size: 15, color: Colors.white), onPressed: idx < _sections.length - 1 ? () => _moveSection(idx, idx + 1) : null, visualDensity: VisualDensity.compact, tooltip: 'Move Down'),
                                                  IconButton(icon: const Icon(Icons.copy, size: 15, color: Colors.white), onPressed: () => _duplicateSection(idx), visualDensity: VisualDensity.compact, tooltip: 'Duplicate'),
                                                  IconButton(
                                                    icon: Icon(visible ? Icons.visibility : Icons.visibility_off, size: 15, color: Colors.white),
                                                    onPressed: () {
                                                      _pushUndo();
                                                      setState(() => _sections[idx]['is_visible'] = !visible);
                                                    },
                                                    visualDensity: VisualDensity.compact,
                                                    tooltip: visible ? 'Hide' : 'Show',
                                                  ),
                                                  IconButton(icon: const Icon(Icons.delete_outline, size: 15, color: Colors.white), onPressed: () => _deleteSection(idx), visualDensity: VisualDensity.compact, tooltip: 'Delete'),
                                                ],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }(),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _buildRightInspector() {
    final ct = CmsTheme.of(context);
    if (_sections.isEmpty || _selectedSectionIdx >= _sections.length) {
      return Container(
        color: ct.card,
        padding: const EdgeInsets.all(20),
        child: const CMSEmptyState(icon: Icons.touch_app_outlined, title: 'No Section Selected', message: 'Click any section on the canvas to configure its Content, Design, Layout & Advanced rules.'),
      );
    }

    final sec = _sections[_selectedSectionIdx];
    final secType = (sec['section_type'] ?? '').toString();
    final cfg = (sec['config'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final style = (sec['style_config'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final slides = (cfg['slides'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    String? itemsListKey;
    const candidateKeys = [
      'items',
      'cards',
      'kpis',
      'pillars',
      'milestones',
      'dates',
      'events',
      'highlights',
      'links',
      'documents',
      'quick_downloads',
      'faqs',
      'features',
      'steps',
      'columns',
    ];
    for (final k in candidateKeys) {
      if (cfg[k] is List && (cfg[k] as List).any((e) => e is Map)) {
        itemsListKey = k;
        break;
      }
    }
    if (itemsListKey == null) {
      for (final entry in cfg.entries) {
        if (entry.key == 'slides') continue;
        if (entry.value is List && (entry.value as List).any((e) => e is Map)) {
          itemsListKey = entry.key;
          break;
        }
      }
    }
    itemsListKey ??= const {
      'year_at_glance',
      'stats_counter',
      'feature_cards',
      'icon_grid',
      'vision_mission',
      'two_col_content',
      'three_col_content',
      'quick_access_strip',
      'downloads_list',
      'faq_accordion',
      'testimonial_slider',
      'testimonials',
      'programme_cards',
      'academic_stages',
      'programmes_5col',
      'grade_cards',
      'event_cards',
      'events',
      'news_cards',
      'news',
      'facilities_showcase',
      'facilities_grid',
      'gallery_grid',
      'gallery_preview',
      'image_gallery',
      'leadership_grid',
      'achievements_grid',
      'accreditation_grid',
      'sports_grid',
      'clubs_grid',
      'activities_grid',
      'student_life_grid',
      'announcements_list',
      'curriculum_framework',
      'grade_explorer',
      'assessment_overview',
      'teaching_methodology',
      'student_support_grid',
      'about_overview',
      'admission_process',
      'eligibility_criteria',
      'important_dates_list',
      'faq_directory',
    }.contains(secType)
        ? 'items'
        : null;
    final List<Map<String, dynamic>> listItems = itemsListKey != null
        ? (cfg[itemsListKey] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [];
    final String resolvedListKey = itemsListKey ?? 'items';
    final bool showItemDocUploader = secType == 'downloads_list' ||
        secType == 'academic_calendar' ||
        secType == 'policies_list' ||
        listItems.any((it) => it.containsKey('file_url') || it.containsKey('download_url'));
    const iconOptions = [
      'flag',
      'layers',
      'emoji_events',
      'calendar',
      'school',
      'science',
      'sports',
      'menu_book',
      'verified',
      'groups',
      'star',
      'info',
      'download',
      'checklist',
      'location',
      'phone',
      'mail',
    ];
    const swatchHexes = ['#10B981', '#2563EB', '#D97706', '#EF4444', '#7C3AED', '#0B3A82'];

    Widget buildInspectorFieldGroupTitle(String label, IconData icon) => Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: Row(
            children: [
              Icon(icon, size: 15, color: ct.primary),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
            ],
          ),
        );

    return Container(
      decoration: BoxDecoration(color: ct.card, border: Border(left: BorderSide(color: ct.border))),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 18, color: ct.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Section Settings', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ct.heading)),
                      Text('${sec['title'] ?? secType} ($secType)', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: ct.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          TabBar(
            controller: _inspectorTabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelPadding: const EdgeInsets.symmetric(horizontal: 14),
            labelColor: ct.primary,
            unselectedLabelColor: ct.textMuted,
            indicatorColor: ct.primary,
            labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            tabs: const [
              Tab(text: 'Content'),
              Tab(text: 'Design'),
              Tab(text: 'Layout'),
              Tab(text: 'Advanced'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _inspectorTabs,
              children: [
                // 1. Content Tab
                ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    if (secType == 'split_hero' || secType == 'hero_carousel') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Banner Slides (${slides.length})', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
                          TextButton.icon(
                            onPressed: () {
                              final next = [
                                ...slides,
                                {
                                  'title': 'New Slide Heading',
                                  'subtitle': 'Describe your campus or programme.',
                                  'primary_label': 'Apply Now',
                                  'primary_route': '/admissions/apply',
                                  'secondary_label': 'Explore Campus',
                                  'secondary_route': '/about',
                                  'image_url': '/api/v1/public/media-asset/subpage_hero_campus.png',
                                }
                              ];
                              _mutateSelectedConfig('slides', next);
                              _selectedSlideIdx = next.length - 1;
                            },
                            icon: const Icon(Icons.add, size: 15),
                            label: const Text('Add Slide', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      for (int i = 0; i < slides.length; i++)
                        ListTile(
                          dense: true,
                          selected: i == _selectedSlideIdx,
                          selectedTileColor: ct.primary.withValues(alpha: ct.isDark ? 0.16 : 0.10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          onTap: () => setState(() => _selectedSlideIdx = i),
                          leading: WebsiteMediaImage(url: (slides[i]['image_url'] ?? '').toString(), width: 38, height: 28, borderRadius: BorderRadius.circular(5)),
                          title: Text((slides[i]['title'] ?? 'Slide ${i + 1}').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.heading)),
                          trailing: slides.length > 1
                              ? IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                                  onPressed: () {
                                    final next = [...slides]..removeAt(i);
                                    _mutateSelectedConfig('slides', next);
                                    if (_selectedSlideIdx >= next.length) _selectedSlideIdx = 0;
                                  },
                                )
                              : null,
                        ),
                      if (slides.isNotEmpty) ...[
                        const Divider(height: 20),
                        Builder(
                          builder: (_) {
                            final cur = slides[_selectedSlideIdx.clamp(0, slides.length - 1)];
                            final sTitle = TextEditingController(text: (cur['title'] ?? '').toString());
                            final sSub = TextEditingController(text: (cur['subtitle'] ?? '').toString());
                            final sImg = TextEditingController(text: (cur['image_url'] ?? '').toString());
                            final sPBtn = TextEditingController(text: (cur['primary_label'] ?? '').toString());
                            final sSBtn = TextEditingController(text: (cur['secondary_label'] ?? '').toString());
                            void saveSlide(String k, String v) {
                              final next = [...slides];
                              final idx = _selectedSlideIdx.clamp(0, next.length - 1);
                              next[idx] = {...next[idx], k: v};
                              _mutateSelectedConfig('slides', next);
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                CMSFormField(label: 'Eyebrow Badge', controller: _secEyebrowCtrl, onChanged: (v) => _mutateSelectedConfig('eyebrow', v)),
                                const SizedBox(height: 8),
                                CMSFormField(label: 'Slide Heading', controller: sTitle, onChanged: (v) => saveSlide('title', v)),
                                const SizedBox(height: 8),
                                CMSFormField(label: 'Slide Subtitle', controller: sSub, maxLines: 2, onChanged: (v) => saveSlide('subtitle', v)),
                                const SizedBox(height: 8),
                                CMSFormField(label: 'Primary Button Label', controller: sPBtn, onChanged: (v) => saveSlide('primary_label', v)),
                                const SizedBox(height: 8),
                                CMSPageDropdown(
                                  pages: _allPages,
                                  valueSlugOrRoute: (cur['primary_route'] ?? '/admissions/apply').toString(),
                                  label: 'Primary Button Link',
                                  onChanged: (v) {
                                    if (v != null) saveSlide('primary_route', v);
                                  },
                                ),
                                const SizedBox(height: 8),
                                CMSFormField(label: 'Secondary Button Label', controller: sSBtn, onChanged: (v) => saveSlide('secondary_label', v)),
                                const SizedBox(height: 8),
                                CMSPageDropdown(
                                  pages: _allPages,
                                  valueSlugOrRoute: (cur['secondary_route'] ?? '/about').toString(),
                                  label: 'Secondary Button Link',
                                  onChanged: (v) {
                                    if (v != null) saveSlide('secondary_route', v);
                                  },
                                ),
                                const SizedBox(height: 8),
                                CMSImageUploader(
                                  label: 'Slide Banner Image',
                                  controller: sImg,
                                  onChanged: () => saveSlide('image_url', sImg.text),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ] else ...[
                      buildInspectorFieldGroupTitle('Heading & Intro', Icons.title_rounded),
                      CMSFormField(label: 'Eyebrow Badge', controller: _secEyebrowCtrl, onChanged: (v) => _mutateSelectedConfig('eyebrow', v)),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Heading / Title', controller: _secTitleCtrl, onChanged: (v) => _mutateSelectedConfig('title', v)),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Subtitle', controller: _secSubtitleCtrl, maxLines: 2, onChanged: (v) => _mutateSelectedConfig('subtitle', v)),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Section Description / Intro', controller: _secDescCtrl, maxLines: 2, onChanged: (v) => _mutateSelectedConfig('description', v)),

                      if (secType == 'academic_calendar') ...[
                        Divider(height: 22, color: ct.border),
                        buildInspectorFieldGroupTitle('Calendar Options & PDF', Icons.calendar_month_rounded),
                        CMSFormField(
                          label: 'Academic Years (comma-separated)',
                          controller: _secYearsCtrl,
                          hint: '2025 – 2026, 2026 – 2027',
                          onChanged: (v) => _mutateSelectedConfig('years', v.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()),
                        ),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Default Academic Year', controller: _secDefaultYearCtrl, onChanged: (v) => _mutateSelectedConfig('default_year', v)),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Download Button Label', controller: _secDownloadLabelCtrl, onChanged: (v) => _mutateSelectedConfig('download_label', v)),
                        const SizedBox(height: 8),
                        CMSDocumentUploader(
                          label: 'Calendar PDF Attachment',
                          controller: _secDownloadUrlCtrl,
                          onChanged: () => _mutateSelectedConfig('download_url', _secDownloadUrlCtrl.text),
                        ),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Key Events Prefix Heading', controller: _secKeyEventsHeadingCtrl, onChanged: (v) => _mutateSelectedConfig('key_events_heading', v)),
                      ],

                      if (itemsListKey != null) ...[
                        Divider(height: 22, color: ct.border),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Items / Cards (${listItems.length})',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                final next = [
                                  ...listItems,
                                  <String, dynamic>{
                                    'title': 'New Item',
                                    'subtitle': 'Details',
                                    'date': '',
                                    'icon': 'star',
                                    'color': '#2563EB',
                                  },
                                ];
                                _mutateSelectedConfig(resolvedListKey, next);
                              },
                              icon: const Icon(Icons.add, size: 15),
                              label: const Text('Add Item', style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                        for (int li = 0; li < listItems.length; li++)
                          Container(
                            key: ValueKey('sec_${_selectedSectionIdx}_${resolvedListKey}_item_$li'),
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: ct.surfaceAlt,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: ct.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: ct.primary.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text('#${li + 1}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: ct.primary)),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      icon: const Icon(Icons.arrow_upward_rounded, size: 15),
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Move Up',
                                      onPressed: li > 0
                                          ? () {
                                              final next = [...listItems];
                                              final cur = next.removeAt(li);
                                              next.insert(li - 1, cur);
                                              _mutateSelectedConfig(resolvedListKey, next);
                                            }
                                          : null,
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.arrow_downward_rounded, size: 15),
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Move Down',
                                      onPressed: li < listItems.length - 1
                                          ? () {
                                              final next = [...listItems];
                                              final cur = next.removeAt(li);
                                              next.insert(li + 1, cur);
                                              _mutateSelectedConfig(resolvedListKey, next);
                                            }
                                          : null,
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.copy_rounded, size: 14),
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Duplicate Item',
                                      onPressed: () {
                                        final next = [...listItems];
                                        next.insert(li + 1, Map<String, dynamic>.from(next[li]));
                                        _mutateSelectedConfig(resolvedListKey, next);
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'Remove Item',
                                      onPressed: () {
                                        final next = [...listItems]..removeAt(li);
                                        _mutateSelectedConfig(resolvedListKey, next);
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                TextFormField(
                                  initialValue: (listItems[li]['title'] ?? listItems[li]['author_name'] ?? listItems[li]['name'] ?? listItems[li]['label'] ?? listItems[li]['question'] ?? '').toString(),
                                  decoration: const InputDecoration(labelText: 'Title / Name / Label', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) {
                                    final next = [...listItems];
                                    final k = next[li].containsKey('question')
                                        ? 'question'
                                        : (next[li].containsKey('author_name')
                                            ? 'author_name'
                                            : (next[li].containsKey('label') && !next[li].containsKey('title') ? 'label' : 'title'));
                                    next[li] = {...next[li], k: v};
                                    _mutateSelectedConfig(resolvedListKey, next);
                                  },
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Tooltip(
                                        message: 'Date / Value / Metric',
                                        child: TextFormField(
                                          initialValue: (listItems[li]['date'] ?? listItems[li]['value'] ?? '').toString(),
                                          decoration: const InputDecoration(
                                            labelText: 'Date / Metric',
                                            hintText: 'Date / Value / Metric',
                                            isDense: true,
                                            border: OutlineInputBorder(),
                                          ),
                                          onChanged: (v) {
                                            final next = [...listItems];
                                            final k = next[li].containsKey('value') && !next[li].containsKey('date') ? 'value' : 'date';
                                            next[li] = {...next[li], k: v};
                                            _mutateSelectedConfig(resolvedListKey, next);
                                          },
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Tooltip(
                                        message: 'Badge / Category Tag',
                                        child: TextFormField(
                                          initialValue: (listItems[li]['badge'] ?? listItems[li]['category'] ?? '').toString(),
                                          decoration: const InputDecoration(
                                            labelText: 'Badge / Tag',
                                            hintText: 'Badge / Category',
                                            isDense: true,
                                            border: OutlineInputBorder(),
                                          ),
                                          onChanged: (v) {
                                            final next = [...listItems];
                                            final k = next[li].containsKey('category') && !next[li].containsKey('badge') ? 'category' : 'badge';
                                            next[li] = {...next[li], k: v};
                                            _mutateSelectedConfig(resolvedListKey, next);
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                TextFormField(
                                  initialValue: (listItems[li]['subtitle'] ?? listItems[li]['summary'] ?? listItems[li]['description'] ?? listItems[li]['quote'] ?? listItems[li]['answer'] ?? '').toString(),
                                  maxLines: 2,
                                  decoration: const InputDecoration(labelText: 'Subtitle / Summary / Quote', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) {
                                    final next = [...listItems];
                                    final k = next[li].containsKey('answer')
                                        ? 'answer'
                                        : (next[li].containsKey('quote')
                                            ? 'quote'
                                            : (next[li].containsKey('summary')
                                                ? 'summary'
                                                : (next[li].containsKey('description') && !next[li].containsKey('subtitle') ? 'description' : 'subtitle')));
                                    next[li] = {...next[li], k: v};
                                    _mutateSelectedConfig(resolvedListKey, next);
                                  },
                                ),
                                const SizedBox(height: 8),
                                AppSearchableDropdown<String>(
                                  value: iconOptions.contains((listItems[li]['icon'] ?? listItems[li]['icon_name'] ?? '').toString())
                                      ? (listItems[li]['icon'] ?? listItems[li]['icon_name']).toString()
                                      : 'star',
                                  items: iconOptions,
                                  itemLabel: (ic) => ic,
                                  label: 'Icon',
                                  compact: true,
                                  onChanged: (v) {
                                    if (v == null) return;
                                    final next = [...listItems];
                                    next[li] = {...next[li], 'icon': v, if (next[li].containsKey('icon_name')) 'icon_name': v};
                                    _mutateSelectedConfig(resolvedListKey, next);
                                  },
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Tooltip(
                                        message: 'Accent Highlight Hex (e.g. #10B981)',
                                        child: TextFormField(
                                          initialValue: (listItems[li]['color'] ?? '').toString(),
                                          decoration: const InputDecoration(
                                            labelText: 'Accent Hex',
                                            hintText: '#10B981',
                                            isDense: true,
                                            border: OutlineInputBorder(),
                                          ),
                                          onChanged: (v) {
                                            final next = [...listItems];
                                            next[li] = {...next[li], 'color': v};
                                            _mutateSelectedConfig(resolvedListKey, next);
                                          },
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    for (final hex in swatchHexes)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 3),
                                        child: InkWell(
                                          onTap: () {
                                            final next = [...listItems];
                                            next[li] = {...next[li], 'color': hex};
                                            _mutateSelectedConfig(resolvedListKey, next);
                                          },
                                          borderRadius: BorderRadius.circular(10),
                                          child: Container(
                                            width: 18,
                                            height: 18,
                                            decoration: BoxDecoration(
                                              color: parseWebsiteHexColor(hex),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: (listItems[li]['color'] ?? '') == hex ? ct.heading : Colors.white24,
                                                width: (listItems[li]['color'] ?? '') == hex ? 2 : 1,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                CMSPageDropdown(
                                  pages: _allPages,
                                  valueSlugOrRoute: (listItems[li]['route'] ?? listItems[li]['url'] ?? '').toString(),
                                  label: 'Target Link / Page',
                                  onChanged: (v) {
                                    if (v == null) return;
                                    final next = [...listItems];
                                    next[li] = {...next[li], 'route': v};
                                    _mutateSelectedConfig(resolvedListKey, next);
                                  },
                                ),
                                const SizedBox(height: 8),
                                CMSInlineImageField(
                                  label: 'Item Image',
                                  initialValue: (listItems[li]['image_url'] ?? listItems[li]['image'] ?? listItems[li]['thumb'] ?? '').toString(),
                                  onChanged: (v) {
                                    final next = [...listItems];
                                    final imgKey = next[li].containsKey('image')
                                        ? 'image'
                                        : (next[li].containsKey('thumb') ? 'thumb' : 'image_url');
                                    next[li] = {...next[li], imgKey: v, 'image_url': v};
                                    _mutateSelectedConfig(resolvedListKey, next);
                                  },
                                ),
                                if (showItemDocUploader) ...[
                                  const SizedBox(height: 8),
                                  CMSInlineDocumentField(
                                    label: 'Item Document / PDF',
                                    initialValue: (listItems[li]['file_url'] ?? listItems[li]['download_url'] ?? listItems[li]['url'] ?? '').toString(),
                                    onChanged: (v) {
                                      final next = [...listItems];
                                      next[li] = {...next[li], 'file_url': v, 'download_url': v};
                                      _mutateSelectedConfig(resolvedListKey, next);
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],

                      Divider(height: 22, color: ct.border),
                      buildInspectorFieldGroupTitle('Buttons & Media', Icons.smart_button_outlined),
                      CMSFormField(label: 'Primary CTA Label', controller: _secPrimaryLabelCtrl, onChanged: (v) => _mutateSelectedConfig('primary_label', v)),
                      const SizedBox(height: 8),
                      CMSPageDropdown(
                        pages: _allPages,
                        valueSlugOrRoute: _secPrimaryRouteCtrl.text,
                        label: 'Primary CTA Target Page',
                        onChanged: (v) {
                          if (v != null) {
                            _secPrimaryRouteCtrl.text = v;
                            _mutateSelectedConfig('primary_route', v);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Secondary CTA Label', controller: _secSecondaryLabelCtrl, onChanged: (v) => _mutateSelectedConfig('secondary_label', v)),
                      const SizedBox(height: 8),
                      CMSPageDropdown(
                        pages: _allPages,
                        valueSlugOrRoute: _secSecondaryRouteCtrl.text,
                        label: 'Secondary CTA Target Page',
                        onChanged: (v) {
                          if (v != null) {
                            _secSecondaryRouteCtrl.text = v;
                            _mutateSelectedConfig('secondary_route', v);
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                      CMSImageUploader(
                        label: 'Section Image',
                        controller: _secImgCtrl,
                        onChanged: () => _mutateSelectedConfig('image_url', _secImgCtrl.text),
                      ),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Video / Embed URL', controller: _secVideoCtrl, onChanged: (v) => _mutateSelectedConfig('video_url', v)),
                      Divider(height: 22, color: ct.border),
                      buildInspectorFieldGroupTitle('Rich Body / Custom Content', Icons.article_outlined),
                      CMSRichTextEditor(label: 'Body Content / Description', controller: _secBodyCtrl, minLines: 4),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ElevatedButton.icon(
                          onPressed: () => _mutateSelectedConfig(secType == 'custom_html_sandbox' ? 'html' : 'body', _secBodyCtrl.text),
                          icon: const Icon(Icons.check_rounded, size: 15),
                          label: const Text('Apply Body Text', style: TextStyle(fontSize: 12)),
                          style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
                        ),
                      ),
                    ],
                  ],
                ),

                // 2. Design Tab
                ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    CMSFormField(label: 'Background Hex Color (e.g. #F4F7FC)', controller: _secBgHexCtrl, onChanged: (v) => _mutateSelectedStyle('background_color', v)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final hex in const ['#FFFFFF', '#F4F7FC', '#EEF4FF', '#F0FDF4', '#0B3A82', '#1E293B'])
                          InkWell(
                            onTap: () {
                              _secBgHexCtrl.text = hex;
                              _mutateSelectedStyle('background_color', hex);
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(color: parseWebsiteHexColor(hex), borderRadius: BorderRadius.circular(6), border: Border.all(color: ct.border)),
                              child: Text(hex, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: hex == '#0B3A82' || hex == '#1E293B' ? Colors.white : Colors.black87)),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Text Hex Color (e.g. #0F172A)', controller: _secTextHexCtrl, onChanged: (v) => _mutateSelectedStyle('text_color', v)),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Card Surface Hex Color', controller: _secCardBgHexCtrl, onChanged: (v) => _mutateSelectedStyle('card_bg_color', v)),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Accent Highlight Hex Color', controller: _secAccentHexCtrl, onChanged: (v) => _mutateSelectedStyle('accent_color', v)),
                    const SizedBox(height: 10),
                    CMSInlineImageField(
                      label: 'Section Background Image',
                      initialValue: (style['background_image'] ?? '').toString(),
                      onChanged: (v) => _mutateSelectedStyle('background_image', v),
                    ),
                    const SizedBox(height: 10),
                    CMSLookupDropdown(
                      lookupKey: 'CMS_FONT_FAMILY',
                      value: (style['font_family'] ?? 'Plus Jakarta Sans').toString(),
                      label: 'Section Font Family',
                      onChanged: (v) => _mutateSelectedStyle('font_family', v),
                    ),
                    const SizedBox(height: 12),
                    Text('Border Radius: ${(style['border_radius'] as num?)?.toInt() ?? 14} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                    Slider(
                      value: ((style['border_radius'] as num?)?.toDouble() ?? 14).clamp(0, 32),
                      min: 0,
                      max: 32,
                      divisions: 16,
                      onChanged: (v) => _mutateSelectedStyle('border_radius', v.round()),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: style['border_enabled'] != false,
                      title: Text('Show Section / Card Borders', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                      onChanged: (v) => _mutateSelectedStyle('border_enabled', v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: style['shadow_enabled'] != false,
                      title: Text('Enable Soft Elevation Shadow', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                      onChanged: (v) => _mutateSelectedStyle('shadow_enabled', v),
                    ),
                  ],
                ),

                // 3. Layout Tab
                ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    AppSearchableDropdown<String>(
                      value: (style['width_mode'] ?? 'boxed').toString(),
                      items: const ['boxed', 'full_width'],
                      itemLabel: (v) => v == 'full_width' ? 'Full Width' : 'Boxed Container (1280px)',
                      label: 'Container Width',
                      onChanged: (v) => _mutateSelectedStyle('width_mode', v ?? 'boxed'),
                    ),
                    const SizedBox(height: 12),
                    AppSearchableDropdown<int>(
                      value: ((cfg['columns'] as num?)?.toInt() ?? 3).clamp(1, 5),
                      items: const [1, 2, 3, 4, 5],
                      itemLabel: (n) => '$n Column${n > 1 ? 's' : ''}',
                      label: 'Desktop Grid Columns',
                      onChanged: (n) => _mutateSelectedConfig('columns', n ?? 3),
                    ),
                    const SizedBox(height: 12),
                    AppSearchableDropdown<String>(
                      value: const ['left', 'center', 'right'].contains((style['text_align'] ?? 'left').toString())
                          ? (style['text_align'] ?? 'left').toString()
                          : 'left',
                      items: const ['left', 'center', 'right'],
                      itemLabel: (a) => '${a[0].toUpperCase()}${a.substring(1)} Aligned',
                      label: 'Header Alignment',
                      onChanged: (a) => _mutateSelectedStyle('text_align', a ?? 'left'),
                    ),
                    const SizedBox(height: 12),
                    Text('Vertical Padding: ${(style['padding_y'] as num?)?.toInt() ?? 40} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                    Slider(
                      value: ((style['padding_y'] as num?)?.toDouble() ?? 40).clamp(0, 96),
                      min: 0,
                      max: 96,
                      divisions: 12,
                      onChanged: (v) => _mutateSelectedStyle('padding_y', v.round()),
                    ),
                    const SizedBox(height: 8),
                    Text('Grid Item Gap: ${(style['gap'] as num?)?.toInt() ?? 16} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                    Slider(
                      value: ((style['gap'] as num?)?.toDouble() ?? 16).clamp(8, 36),
                      min: 8,
                      max: 36,
                      divisions: 7,
                      onChanged: (v) => _mutateSelectedStyle('gap', v.round()),
                    ),
                  ],
                ),

                // 4. Advanced Tab
                ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: sec['is_visible'] != false,
                      title: Text('Section Visible on Website', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                      onChanged: (v) {
                        _pushUndo();
                        setState(() => _sections[_selectedSectionIdx]['is_visible'] = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    CMSFormField(label: 'Section Anchor ID', controller: _secIdAttrCtrl, hint: 'e.g. admissions-cta', onChanged: (v) => _mutateSelectedStyle('section_id', v)),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Sanitized Style Token', controller: _secCssClassCtrl, onChanged: (v) => _mutateSelectedStyle('css_class', v)),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: style['hide_mobile'] == true,
                      title: Text('Hide on Mobile (<768px)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                      onChanged: (v) => _mutateSelectedStyle('hide_mobile', v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: style['hide_tablet'] == true,
                      title: Text('Hide on Tablet (768–1023px)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                      onChanged: (v) => _mutateSelectedStyle('hide_tablet', v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: style['hide_desktop'] == true,
                      title: Text('Hide on Desktop (>=1024px)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                      onChanged: (v) => _mutateSelectedStyle('hide_desktop', v),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
