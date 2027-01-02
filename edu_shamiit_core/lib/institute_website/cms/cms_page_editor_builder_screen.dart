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
  bool _purgingCache = false;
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
  String _outlineSearch = '';
  bool _insertAfterSelected = false;
  bool _outlineExpanded = false;
  final Set<String> _collapsedItemKeys = {};
  int _mobilePanelIdx = 1; // 0 = Library, 1 = Canvas, 2 = Settings
  late TabController _inspectorTabs;
  final ScrollController _canvasScrollCtrl = ScrollController();
  final ScrollController _contentScrollCtrl = ScrollController();
  int _lastInspectorSectionIdx = -1;
  final Map<int, GlobalKey> _canvasSectionKeys = {};

  // Active section quick controllers (synced when selecting section)
  final _secOutlineNameCtrl = TextEditingController();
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
  final _secTrailingLabelCtrl = TextEditingController();
  final _secTrailingRouteCtrl = TextEditingController();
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
  final _secGradStartCtrl = TextEditingController();
  final _secGradEndCtrl = TextEditingController();
  final _secBorderHexCtrl = TextEditingController();
  final _secIdAttrCtrl = TextEditingController();
  final _secCssClassCtrl = TextEditingController();
  final _secAdminNoteCtrl = TextEditingController();
  final _secCustomKeyCtrl = TextEditingController();
  final _secCustomValCtrl = TextEditingController();
  final _secRawConfigCtrl = TextEditingController();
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
    _contentScrollCtrl.dispose();
    _secOutlineNameCtrl.dispose();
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
    _secTrailingLabelCtrl.dispose();
    _secTrailingRouteCtrl.dispose();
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
    _secGradStartCtrl.dispose();
    _secGradEndCtrl.dispose();
    _secBorderHexCtrl.dispose();
    _secIdAttrCtrl.dispose();
    _secCssClassCtrl.dispose();
    _secAdminNoteCtrl.dispose();
    _secCustomKeyCtrl.dispose();
    _secCustomValCtrl.dispose();
    _secRawConfigCtrl.dispose();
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

  String? _feedKeyForSectionType(String secType) {
    switch (secType.toLowerCase().trim()) {
      case 'testimonial_slider':
      case 'testimonials':
        return 'testimonials';
      case 'programme_cards':
      case 'academic_stages':
      case 'programmes_5col':
      case 'grade_cards':
      case 'curriculum_framework':
      case 'grade_explorer':
        return 'programmes';
      case 'event_cards':
      case 'events':
      case 'news_events_explorer':
        return 'events';
      case 'news_cards':
      case 'news':
      case 'news_events_split':
        return 'news';
      case 'gallery_grid':
      case 'gallery_preview':
      case 'image_gallery':
        return 'gallery';
      case 'facilities_showcase':
      case 'facilities_grid':
      case 'facilities_explorer':
        return 'facilities';
      case 'achievements_grid':
        return 'achievements';
      case 'announcements_list':
        return 'announcements';
      case 'journey_timeline':
      case 'timeline':
        return 'timeline';
      case 'accreditations_showcase':
      case 'accreditation_grid':
        return 'accreditations';
      case 'leadership_team':
      case 'leadership_grid':
        return 'leadership';
      case 'policies_directory':
      case 'policies_list':
        return 'policies';
      case 'downloads_repository':
      case 'downloads_list':
      case 'downloads':
        return 'downloads';
      case 'important_dates_list':
        return 'important_dates';
      case 'faq_directory':
      case 'faq_accordion':
        return 'faqs';
      case 'student_support_grid':
      case 'student_support':
        return 'support_services';
      case 'teaching_methodology':
        return 'teaching_items';
      default:
        return null;
    }
  }

  String _defaultEyebrowForSection(String secType) {
    switch (secType.toLowerCase().trim()) {
      case 'testimonial_slider':
      case 'testimonials':
        return 'Community Voices';
      case 'event_cards':
      case 'events':
        return 'Events Calendar';
      case 'news_cards':
      case 'news':
      case 'news_events_split':
        return 'Campus News';
      case 'gallery_grid':
      case 'gallery_preview':
      case 'image_gallery':
        return 'Campus Life Gallery';
      case 'facilities_showcase':
      case 'facilities_grid':
        return 'Infrastructure';
      case 'image_text':
      case 'about_split':
      case 'legacy_split':
      case 'text_image':
      case 'about_overview':
        return 'About Our School';
      case 'programme_cards':
      case 'academic_stages':
      case 'programmes_5col':
      case 'grade_cards':
        return 'Academics';
      default:
        return '';
    }
  }

  (String, String, String, String) _defaultCtaDefaults(String secType) {
    switch (secType.toLowerCase().trim()) {
      case 'cta_banner':
      case 'campus_visit_cta':
        return ('Apply Online Now', '/admissions/apply', 'Contact Admissions', '/contact');
      case 'image_text':
      case 'about_split':
      case 'legacy_split':
        return ('Know More About Us', '/about', '', '');
      case 'about_overview':
        return ('Explore Our Campus', '/facilities', '', '');
      case 'admission_process':
        return ('Start Online Application', '/admissions/apply', '', '');
      default:
        return ('', '', '', '');
    }
  }

  (String, String) _defaultTrailingCtaDefaults(String secType) {
    switch (secType.toLowerCase().trim()) {
      case 'event_cards':
      case 'events':
        return ('View Full Calendar', '/campus-life/events');
      case 'news_cards':
      case 'news':
        return ('All News & Notices', '/news-events');
      case 'gallery_grid':
      case 'gallery_preview':
      case 'image_gallery':
        return ('Explore Full Gallery', '/campus-life/gallery');
      case 'facilities_showcase':
      case 'facilities_grid':
        return ('All Facilities', '/facilities');
      default:
        return ('', '');
    }
  }

  void _syncInspectorControllers() {
    if (_sections.isEmpty || _selectedSectionIdx < 0 || _selectedSectionIdx >= _sections.length) return;
    final sec = _sections[_selectedSectionIdx];
    final secType = (sec['section_type'] ?? '').toString();
    final cfg = (sec['config'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final style = (sec['style_config'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final slides = (cfg['slides'] as List? ?? const []).whereType<Map>().toList();
    final firstSlide = slides.isNotEmpty ? Map<String, dynamic>.from(slides.first) : const <String, dynamic>{};
    final ctaDefaults = _defaultCtaDefaults(secType);
    final trailingDefaults = _defaultTrailingCtaDefaults(secType);

    _secOutlineNameCtrl.text = (sec['title'] ?? '').toString();
    _secTitleCtrl.text = (cfg['title'] ?? cfg['heading'] ?? sec['title'] ?? '').toString();
    _secEyebrowCtrl.text = (cfg['eyebrow'] ?? firstSlide['eyebrow'] ?? cfg['badge_text'] ?? _defaultEyebrowForSection(secType)).toString();
    _secSubtitleCtrl.text = (cfg['subtitle'] ?? cfg['subheading'] ?? sec['subtitle'] ?? '').toString();
    _secBodyCtrl.text = (cfg['body'] ?? cfg['content_md'] ?? cfg['html'] ?? '').toString();
    _secDescCtrl.text = (cfg['description'] ?? '').toString();
    _secImgCtrl.text = (cfg['image_url'] ?? cfg['hero_image_url'] ?? '').toString();
    _secPrimaryLabelCtrl.text = (cfg['primary_label'] ?? cfg['cta_label'] ?? cfg['label'] ?? ctaDefaults.$1).toString();
    _secPrimaryRouteCtrl.text = (cfg['primary_route'] ?? cfg['cta_route'] ?? cfg['cta_url'] ?? cfg['route'] ?? ctaDefaults.$2).toString();
    _secSecondaryLabelCtrl.text = (cfg['secondary_label'] ?? ctaDefaults.$3).toString();
    _secSecondaryRouteCtrl.text = (cfg['secondary_route'] ?? ctaDefaults.$4).toString();
    _secTrailingLabelCtrl.text = (cfg['trailing_label'] ?? trailingDefaults.$1).toString();
    _secTrailingRouteCtrl.text = (cfg['trailing_route'] ?? trailingDefaults.$2).toString();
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
    _secGradStartCtrl.text = (style['gradient_start'] ?? '').toString();
    _secGradEndCtrl.text = (style['gradient_end'] ?? '').toString();
    _secBorderHexCtrl.text = (style['border_color'] ?? '').toString();
    _secIdAttrCtrl.text = (style['section_id'] ?? '').toString();
    _secCssClassCtrl.text = (style['css_class'] ?? '').toString();
    _secAdminNoteCtrl.text = (style['admin_note'] ?? '').toString();
    _secRawConfigCtrl.text = const JsonEncoder.withIndent('  ').convert(cfg);
    _selectedSlideIdx = 0;
    if (_lastInspectorSectionIdx != _selectedSectionIdx) {
      _lastInspectorSectionIdx = _selectedSectionIdx;
      if (_contentScrollCtrl.hasClients) {
        _contentScrollCtrl.jumpTo(0);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _contentScrollCtrl.hasClients) {
          _contentScrollCtrl.jumpTo(0);
        }
      });
    }
  }

  void _mutateSelectedConfig(String key, dynamic val) {
    if (_sections.isEmpty || _selectedSectionIdx >= _sections.length) return;
    _pushUndo();
    setState(() {
      final sec = Map<String, dynamic>.from(_sections[_selectedSectionIdx]);
      final cfg = Map<String, dynamic>.from((sec['config'] as Map?) ?? {});
      if (val == null) {
        cfg.remove(key);
      } else {
        cfg[key] = val;
      }
      sec['config'] = cfg;
      if (key == 'title') sec['title'] = val?.toString();
      if (key == 'subtitle') sec['subtitle'] = val?.toString();
      _sections[_selectedSectionIdx] = sec;
      _secRawConfigCtrl.text = const JsonEncoder.withIndent('  ').convert(cfg);
    });
  }

  void _mutateSelectedMeta(String key, dynamic val) {
    if (_sections.isEmpty || _selectedSectionIdx >= _sections.length) return;
    _pushUndo();
    setState(() {
      final sec = Map<String, dynamic>.from(_sections[_selectedSectionIdx]);
      sec[key] = val;
      _sections[_selectedSectionIdx] = sec;
    });
  }

  List<Map<String, dynamic>> _effectiveTemplates() {
    final existingTypes = _templates.map((e) => (e['section_type'] ?? '').toString().toLowerCase()).toSet();
    const builtInExtras = <Map<String, dynamic>>[
      {'section_type': 'heading_block', 'display_name': 'Heading & Eyebrow Block', 'category': 'content', 'default_config': {'eyebrow': 'Section Tag', 'heading': 'Section Headline', 'subheading': 'Supporting subheading text', 'align': 'center'}},
      {'section_type': 'quote_block', 'display_name': 'Highlight Quote Block', 'category': 'content', 'default_config': {'title': 'Quote', 'quote': 'Education is the most powerful tool to shape the future.', 'author': 'Principal'}},
      {'section_type': 'stats_counter', 'display_name': 'Stats & KPI Counter Band', 'category': 'data', 'default_config': {'title': 'By the Numbers', 'items': [{'value': '99%', 'label': 'Pass Rate'}, {'value': '25+', 'label': 'Years'}, {'value': '3,500+', 'label': 'Students'}]}},
      {'section_type': 'two_col_content', 'display_name': '2-Column Feature Cards', 'category': 'content', 'default_config': {'title': 'Key Pillars', 'columns': 2, 'cards': [{'title': 'Academic Rigour', 'body': 'Focused conceptual clarity.', 'icon': 'school'}, {'title': 'Holistic Care', 'body': 'Mentorship and student wellness.', 'icon': 'star'}]}},
      {'section_type': 'three_col_content', 'display_name': '3-Column Highlights', 'category': 'content', 'default_config': {'title': 'Why Choose Us', 'columns': 3, 'cards': [{'title': 'CBSE Curriculum', 'body': 'NEP 2020 aligned pedagogy.', 'icon': 'menu_book'}, {'title': 'Modern Labs', 'body': 'STEM, robotics & language labs.', 'icon': 'science'}, {'title': 'Sports & Arts', 'body': 'Balanced co-curricular growth.', 'icon': 'sports'}]}},
      {'section_type': 'button_cta', 'display_name': 'Centered Action Button', 'category': 'navigation', 'default_config': {'title': 'Apply for Admission', 'cta_label': 'Apply Online Now', 'cta_url': '/admissions/apply'}},
      {'section_type': 'image_block', 'display_name': 'Full Media Image Block', 'category': 'media', 'default_config': {'title': 'Campus Showcase', 'image_url': '/api/v1/public/media-asset/home_about_campus.png', 'caption': 'Lush green academic campus'}},
      {'section_type': 'video_block', 'display_name': 'Video / Virtual Tour Block', 'category': 'media', 'default_config': {'title': 'Campus Virtual Tour', 'video_url': 'https://www.youtube.com/', 'poster_url': '/api/v1/public/media-asset/subpage_hero_campus.png', 'caption': 'Watch campus walkthrough'}},
      {'section_type': 'divider_block', 'display_name': 'Section Divider Line', 'category': 'layout', 'default_config': {'height': 24}},
      {'section_type': 'spacer_block', 'display_name': 'Vertical Spacer', 'category': 'layout', 'default_config': {'height': 40}},
      {'section_type': 'custom_html_sandbox', 'display_name': 'Rich Text / Custom Content', 'category': 'content', 'default_config': {'title': 'Custom Content Block', 'html': 'Write formatted announcements or rich notes here.'}},
    ];
    return [
      ..._templates,
      for (final b in builtInExtras)
        if (!existingTypes.contains((b['section_type'] ?? '').toString())) b,
    ];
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
      final defaultIdx = _insertAfterSelected && _sections.isNotEmpty
          ? (_selectedSectionIdx + 1).clamp(0, _sections.length)
          : _sections.length;
      final idx = insertAt != null ? insertAt.clamp(0, _sections.length) : defaultIdx;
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
                        openWebsiteLivePreview(context, s);
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Live Preview'),
                    ),
                    OutlinedButton.icon(
                      onPressed: (_saving || _purgingCache) ? null : _purgeCache,
                      icon: _purgingCache
                          ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.cleaning_services_rounded, size: 16),
                      label: Text(_purgingCache ? 'Clearing...' : 'Clear Cache'),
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
                      SizedBox(width: 286, child: _buildLeftSectionLibrary()),
                      Expanded(child: _buildCenterCanvas(liveBundle)),
                      SizedBox(width: 375, child: _buildRightInspector(liveBundle)),
                    ],
                  )
                : (_mobilePanelIdx == 0
                    ? _buildLeftSectionLibrary()
                    : _mobilePanelIdx == 1
                        ? _buildCenterCanvas(liveBundle)
                        : _buildRightInspector(liveBundle)),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftSectionLibrary() {
    final allTemplates = _effectiveTemplates();
    final filtered = allTemplates.where((t) {
      if (_templateCategory != 'all' &&
          (t['category'] ?? '').toString().toLowerCase() != _templateCategory.toLowerCase()) {
        return false;
      }
      if (_templateSearch.trim().isNotEmpty) {
        final q = _templateSearch.trim().toLowerCase();
        if (!(t['display_name'] ?? '').toString().toLowerCase().contains(q) &&
            !(t['section_type'] ?? '').toString().toLowerCase().contains(q) &&
            !(t['category'] ?? '').toString().toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    final outlineQuery = _outlineSearch.trim().toLowerCase();
    final ct = CmsTheme.of(context);
    return Material(
      color: ct.card,
      child: Container(
        decoration: BoxDecoration(border: Border(right: BorderSide(color: ct.border))),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Add Section', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: ct.heading)),
                          Text('Drag or click + to insert block (${filtered.length})', style: TextStyle(fontSize: 10.5, color: ct.textMuted)),
                        ],
                      ),
                    ),
                    Tooltip(
                      message: _insertAfterSelected ? 'Inserting right after selected section' : 'Appending to bottom of page',
                      child: InkWell(
                        onTap: () => setState(() => _insertAfterSelected = !_insertAfterSelected),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(
                            color: _insertAfterSelected ? ct.primary.withValues(alpha: 0.14) : ct.surfaceAlt,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: _insertAfterSelected ? ct.primary : ct.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.playlist_add_rounded, size: 14, color: _insertAfterSelected ? ct.primary : ct.textMuted),
                              const SizedBox(width: 4),
                              Text(_insertAfterSelected ? 'After Sel' : 'Append', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: _insertAfterSelected ? ct.primary : ct.textMuted)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                CMSSearchField(hint: 'Search sections or blocks...', onChanged: (v) => setState(() => _templateSearch = v)),
                const SizedBox(height: 6),
                CMSLookupDropdown(
                  lookupKey: 'CMS_SECTION_CATEGORY',
                  value: _templateCategory,
                  includeAllOption: true,
                  allLabel: 'All Categories',
                  onChanged: (v) => setState(() => _templateCategory = v ?? 'all'),
                ),
                const SizedBox(height: 5),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final chip in const [('all', 'All'), ('hero', 'Hero'), ('content', 'Content'), ('data', 'Stats'), ('media', 'Media'), ('navigation', 'CTAs'), ('layout', 'Layout')])
                        Padding(
                          padding: const EdgeInsets.only(right: 5),
                          child: InkWell(
                            onTap: () => setState(() => _templateCategory = chip.$1),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: _templateCategory.toLowerCase() == chip.$1 ? ct.primary : ct.surfaceAlt,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: _templateCategory.toLowerCase() == chip.$1 ? ct.primary : ct.border),
                              ),
                              child: Text(
                                chip.$2,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: _templateCategory.toLowerCase() == chip.$1 ? Colors.white : ct.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: ct.border),
          Expanded(
            flex: _outlineExpanded ? 3 : 5,
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              itemCount: filtered.length,
              itemBuilder: (_, i) {
                final tpl = filtered[i];
                final card = Container(
                  margin: const EdgeInsets.only(bottom: 5),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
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
                            Text('${tpl['category'] ?? ''} • ${tpl['section_type'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: ct.textMuted)),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.add_circle_outline_rounded, size: 18, color: ct.primary),
                        onPressed: () => _addTemplate(tpl),
                        tooltip: _insertAfterSelected ? 'Insert After Selected' : 'Append Section',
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
                    child: SizedBox(width: 240, child: card),
                  ),
                  child: card,
                );
              },
            ),
          ),
          Divider(height: 1, color: ct.border),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 7, 8, 6),
            color: ct.surfaceAlt,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Page Sections (${_sections.length})', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.visibility_rounded, size: 15),
                      tooltip: 'Show All Sections',
                      visualDensity: VisualDensity.compact,
                      onPressed: _sections.isEmpty
                          ? null
                          : () {
                              _pushUndo();
                              setState(() {
                                for (final sec in _sections) {
                                  sec['is_visible'] = true;
                                }
                              });
                            },
                    ),
                    IconButton(
                      icon: Icon(_outlineExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, size: 16),
                      tooltip: _outlineExpanded ? 'Reset Split Height' : 'Expand Page Sections',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _outlineExpanded = !_outlineExpanded),
                    ),
                  ],
                ),
                if (_sections.length > 4) ...[
                  const SizedBox(height: 4),
                  CMSSearchField(hint: 'Filter page sections...', onChanged: (v) => setState(() => _outlineSearch = v)),
                ],
              ],
            ),
          ),
          Expanded(
            flex: _outlineExpanded ? 7 : 6,
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              itemCount: _sections.length,
              onReorderItem: (oldIndex, target) {
                _moveSection(oldIndex, target);
              },
              itemBuilder: (_, idx) {
                final s = _sections[idx];
                final titleText = (s['title'] ?? s['section_type'] ?? '').toString();
                final sType = (s['section_type'] ?? '').toString();
                if (outlineQuery.isNotEmpty &&
                    !titleText.toLowerCase().contains(outlineQuery) &&
                    !sType.toLowerCase().contains(outlineQuery)) {
                  return SizedBox.shrink(key: ValueKey('outline_hidden_${s['id'] ?? idx}_$idx'));
                }
                final selected = idx == _selectedSectionIdx;
                final vis = s['is_visible'] != false;
                return InkWell(
                  key: ValueKey('outline_${s['id'] ?? idx}_$idx'),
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
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    decoration: BoxDecoration(
                      color: selected ? ct.primary.withValues(alpha: 0.14) : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: selected ? Border.all(color: ct.primary.withValues(alpha: 0.35)) : null,
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: idx,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: Icon(Icons.drag_indicator_rounded, size: 15, color: ct.textMuted),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${idx + 1}. $titleText',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: vis ? ct.heading : ct.textMuted),
                              ),
                              Text(
                                '$sType${vis ? '' : ' • Hidden'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: ct.textMuted),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy_rounded, size: 13),
                          tooltip: 'Duplicate Section',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                          onPressed: () => _duplicateSection(idx),
                        ),
                        IconButton(
                          icon: Icon(vis ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 14),
                          tooltip: vis ? 'Hide Section' : 'Show Section',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                          onPressed: () {
                            _pushUndo();
                            setState(() => _sections[idx]['is_visible'] = !vis);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 14, color: CmsColors.rose),
                          tooltip: 'Delete Section',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                          onPressed: () => _deleteSection(idx),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Divider(height: 1, color: ct.border),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            color: ct.surfaceAlt,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.palette_outlined, size: 14),
                  label: const Text('Theme', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => context.go('/admin/website/theme'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.menu_open_rounded, size: 14),
                  label: const Text('Menus', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => context.go('/admin/website/menus'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.dynamic_feed_rounded, size: 14),
                  label: const Text('Content', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => context.go('/admin/website/content'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.perm_media_outlined, size: 14),
                  label: const Text('Media', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => context.go('/admin/website/media'),
                ),
              ],
            ),
          ),
        ],
      ),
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
                                if (idx == 0) ...[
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
                                  if ((_pageData['slug'] ?? 'home').toString().trim().toLowerCase() != 'home')
                                    Container(
                                      width: double.infinity,
                                      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          colors: [Color(0xFF0B3A82), Color(0xFF1D63DC)],
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Home  /  ${(_pageData['title'] ?? 'Page').toString()}',
                                            style: const TextStyle(fontSize: 10.5, color: Color(0xFFBFDBFE), fontWeight: FontWeight.w600),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            (_pageData['title'] ?? 'Website Page').toString(),
                                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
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

  Widget _buildRightInspector(InstituteWebsiteBundle liveBundle) {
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
      'stages',
      'programmes',
      'stats',
      'metrics',
      'highlights',
      'testimonials',
      'kpis',
      'pillars',
      'milestones',
      'dates',
      'events',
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
    final mappedFeedKey = _feedKeyForSectionType(secType);
    itemsListKey ??= (mappedFeedKey != null ||
            const {
              'year_at_glance',
              'stats_counter',
              'feature_cards',
              'icon_grid',
              'vision_mission',
              'two_col_content',
              'three_col_content',
              'quick_access_strip',
              'quick_strip',
              'downloads_list',
              'faq_accordion',
              'assessment_overview',
              'about_overview',
              'admission_process',
              'eligibility_criteria',
              'generic_grid',
            }.contains(secType))
        ? 'items'
        : null;

    final List<Map<String, dynamic>> rawCfgItems = itemsListKey != null
        ? (cfg[itemsListKey] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [];
    final List<Map<String, dynamic>> feedFallbackItems =
        (rawCfgItems.isEmpty && mappedFeedKey != null) ? liveBundle.feedList(mappedFeedKey) : const [];
    final bool isUsingFeedFallback = rawCfgItems.isEmpty && feedFallbackItems.isNotEmpty;
    final List<Map<String, dynamic>> listItems = isUsingFeedFallback
        ? feedFallbackItems.map((e) => Map<String, dynamic>.from(e)).toList()
        : rawCfgItems;

    final String resolvedListKey = itemsListKey ?? 'items';
    final List<String> bullets = (cfg['bullets'] as List? ?? const []).map((e) => e.toString()).toList();
    final List<Map<String, dynamic>> heroHighlights = (cfg['highlights'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final bool showItemDocUploader = secType == 'downloads_list' ||
        secType == 'downloads_repository' ||
        secType == 'policies_directory' ||
        secType == 'academic_calendar' ||
        secType == 'policies_list' ||
        listItems.any((it) => it.containsKey('file_url') || it.containsKey('download_url'));
    const iconOptions = [
      'flag',
      'layers',
      'emoji_events',
      'calendar',
      'event_available',
      'school',
      'science',
      'sports',
      'menu_book',
      'verified',
      'groups',
      'domain',
      'park',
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
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading),
                ),
              ),
            ],
          ),
        );

    return Material(
      color: ct.card,
      child: Container(
        decoration: BoxDecoration(border: Border(left: BorderSide(color: ct.border))),
        child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 4),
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
                IconButton(
                  icon: Icon(sec['is_visible'] != false ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 17, color: ct.textMuted),
                  tooltip: sec['is_visible'] != false ? 'Visible (Click to Hide)' : 'Hidden (Click to Show)',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _mutateSelectedMeta('is_visible', !(sec['is_visible'] != false)),
                ),
                IconButton(
                  icon: Icon(Icons.copy_rounded, size: 16, color: ct.textMuted),
                  tooltip: 'Duplicate Section',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _duplicateSection(_selectedSectionIdx),
                ),
              ],
            ),
          ),
          TabBar(
            controller: _inspectorTabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelPadding: const EdgeInsets.symmetric(horizontal: 11),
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
                KeyedSubtree(
                  key: const ValueKey('cms_inspector_content_scroll'),
                  child: ListView(
                    key: ValueKey('cms_inspector_content_list_$_selectedSectionIdx'),
                    controller: _contentScrollCtrl,
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                    children: [
                    if (secType == 'split_hero' || secType == 'hero_carousel' || secType == 'hero_split_carousel' || secType == 'hero') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Banner Slides (${slides.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              final next = [
                                ...slides,
                                {
                                  'eyebrow': 'New Slide Highlight',
                                  'headline': 'New Slide Heading',
                                  'title': 'New Slide Heading',
                                  'subtitle': 'Describe your campus or programme.',
                                  'primary_cta_label': 'Apply Now',
                                  'primary_label': 'Apply Now',
                                  'primary_cta_route': '/admissions/apply',
                                  'primary_route': '/admissions/apply',
                                  'secondary_cta_label': 'Explore Campus',
                                  'secondary_label': 'Explore Campus',
                                  'secondary_cta_route': '/about',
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
                          title: Text((slides[i]['headline'] ?? slides[i]['title'] ?? 'Slide ${i + 1}').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.heading)),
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
                            final idx = _selectedSlideIdx.clamp(0, slides.length - 1);
                            final cur = slides[idx];
                            void saveSlide(String k, String v, {String? aliasKey}) {
                              final next = [...slides];
                              final updated = {...next[idx], k: v};
                              if (aliasKey != null) updated[aliasKey] = v;
                              next[idx] = updated;
                              _mutateSelectedConfig('slides', next);
                            }

                            return Container(
                              key: ValueKey('hero_slide_${_selectedSectionIdx}_$idx'),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  TextFormField(
                                    initialValue: (cur['eyebrow'] ?? cfg['badge_text'] ?? cfg['eyebrow'] ?? '').toString(),
                                    decoration: const InputDecoration(labelText: 'Slide Eyebrow Badge', isDense: true, border: OutlineInputBorder()),
                                    onChanged: (v) => saveSlide('eyebrow', v),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: (cur['headline'] ?? cur['title'] ?? '').toString(),
                                    decoration: const InputDecoration(labelText: 'Slide Headline', isDense: true, border: OutlineInputBorder()),
                                    onChanged: (v) => saveSlide('headline', v, aliasKey: 'title'),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: (cur['subtitle'] ?? '').toString(),
                                    maxLines: 2,
                                    decoration: const InputDecoration(labelText: 'Slide Subtitle', isDense: true, border: OutlineInputBorder()),
                                    onChanged: (v) => saveSlide('subtitle', v),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: (cur['primary_cta_label'] ?? cur['primary_label'] ?? '').toString(),
                                    decoration: const InputDecoration(labelText: 'Primary Button Label', isDense: true, border: OutlineInputBorder()),
                                    onChanged: (v) => saveSlide('primary_cta_label', v, aliasKey: 'primary_label'),
                                  ),
                                  const SizedBox(height: 8),
                                  CMSPageDropdown(
                                    pages: _allPages,
                                    valueSlugOrRoute: (cur['primary_cta_route'] ?? cur['primary_route'] ?? '/admissions/apply').toString(),
                                    label: 'Primary Button Link',
                                    onChanged: (v) {
                                      if (v != null) saveSlide('primary_cta_route', v, aliasKey: 'primary_route');
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: (cur['secondary_cta_label'] ?? cur['secondary_label'] ?? '').toString(),
                                    decoration: const InputDecoration(labelText: 'Secondary Button Label', isDense: true, border: OutlineInputBorder()),
                                    onChanged: (v) => saveSlide('secondary_cta_label', v, aliasKey: 'secondary_label'),
                                  ),
                                  const SizedBox(height: 8),
                                  CMSPageDropdown(
                                    pages: _allPages,
                                    valueSlugOrRoute: (cur['secondary_cta_route'] ?? cur['secondary_route'] ?? '/about').toString(),
                                    label: 'Secondary Button Link',
                                    onChanged: (v) {
                                      if (v != null) saveSlide('secondary_cta_route', v, aliasKey: 'secondary_route');
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                  CMSInlineImageField(
                                    label: 'Slide Banner Image',
                                    initialValue: (cur['image_url'] ?? '').toString(),
                                    onChanged: (v) => saveSlide('image_url', v),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                      Divider(height: 22, color: ct.border),
                      Row(
                        children: [
                          Expanded(child: buildInspectorFieldGroupTitle('Hero Highlights (${heroHighlights.length})', Icons.verified_outlined)),
                          TextButton.icon(
                            onPressed: () {
                              final next = [...heroHighlights, {'icon': 'star', 'title': 'New Highlight'}];
                              _mutateSelectedConfig('highlights', next);
                            },
                            icon: const Icon(Icons.add, size: 14),
                            label: const Text('Add Highlight', style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: cfg['hide_highlights'] != true,
                        title: Text('Show Highlights Strip', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                        onChanged: (v) => _mutateSelectedConfig('hide_highlights', !v),
                      ),
                      for (int hi = 0; hi < heroHighlights.length; hi++)
                        Container(
                          key: ValueKey('hero_hl_${_selectedSectionIdx}_$hi'),
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(8), border: Border.all(color: ct.border)),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: (heroHighlights[hi]['title'] ?? heroHighlights[hi]['label'] ?? '').toString(),
                                      decoration: InputDecoration(labelText: 'Highlight #${hi + 1} Label', isDense: true, border: const OutlineInputBorder()),
                                      onChanged: (v) {
                                        final next = [...heroHighlights];
                                        next[hi] = {...next[hi], 'title': v};
                                        _mutateSelectedConfig('highlights', next);
                                      },
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                                    onPressed: () {
                                      final next = [...heroHighlights]..removeAt(hi);
                                      _mutateSelectedConfig('highlights', next);
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              AppSearchableDropdown<String>(
                                value: iconOptions.contains((heroHighlights[hi]['icon'] ?? '').toString())
                                    ? heroHighlights[hi]['icon'].toString()
                                    : 'star',
                                items: iconOptions,
                                itemLabel: (ic) => ic,
                                label: 'Highlight Icon',
                                compact: true,
                                onChanged: (v) {
                                  if (v == null) return;
                                  final next = [...heroHighlights];
                                  next[hi] = {...next[hi], 'icon': v};
                                  _mutateSelectedConfig('highlights', next);
                                },
                              ),
                            ],
                          ),
                        ),
                    ] else ...[
                      buildInspectorFieldGroupTitle('Heading & Intro', Icons.title_rounded),
                      CMSFormField(
                        label: 'Outline Section Label',
                        controller: _secOutlineNameCtrl,
                        onChanged: (v) => _mutateSelectedMeta('title', v),
                      ),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Eyebrow Badge', controller: _secEyebrowCtrl, onChanged: (v) => _mutateSelectedConfig('eyebrow', v)),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: cfg['hide_eyebrow'] != true,
                        title: Text('Show Eyebrow Pill', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                        onChanged: (v) => _mutateSelectedConfig('hide_eyebrow', !v),
                      ),
                      CMSFormField(label: 'Heading / Title', controller: _secTitleCtrl, onChanged: (v) => _mutateSelectedConfig(secType == 'heading_block' ? 'heading' : 'title', v)),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Subtitle', controller: _secSubtitleCtrl, maxLines: 2, onChanged: (v) => _mutateSelectedConfig(secType == 'heading_block' ? 'subheading' : 'subtitle', v)),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Section Description / Intro', controller: _secDescCtrl, maxLines: 2, onChanged: (v) => _mutateSelectedConfig('description', v)),

                      if (secType == 'quote_block') ...[
                        Divider(height: 22, color: ct.border),
                        buildInspectorFieldGroupTitle('Quote Details', Icons.format_quote_rounded),
                        TextFormField(
                          key: ValueKey('quote_text_$_selectedSectionIdx'),
                          initialValue: (cfg['quote'] ?? cfg['body'] ?? '').toString(),
                          maxLines: 3,
                          decoration: const InputDecoration(labelText: 'Quote Text', isDense: true, border: OutlineInputBorder()),
                          onChanged: (v) => _mutateSelectedConfig('quote', v),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          key: ValueKey('quote_author_$_selectedSectionIdx'),
                          initialValue: (cfg['author'] ?? '').toString(),
                          decoration: const InputDecoration(labelText: 'Quote Author / Attribution', isDense: true, border: OutlineInputBorder()),
                          onChanged: (v) => _mutateSelectedConfig('author', v),
                        ),
                      ],

                      if (secType == 'divider_block' || secType == 'spacer_block') ...[
                        Divider(height: 22, color: ct.border),
                        buildInspectorFieldGroupTitle('Divider / Spacer Sizing', Icons.height_rounded),
                        Text('Height: ${(cfg['height'] as num?)?.toInt() ?? 24} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                        Slider(
                          value: ((cfg['height'] as num?)?.toDouble() ?? 24).clamp(4, 160),
                          min: 4,
                          max: 160,
                          divisions: 39,
                          onChanged: (v) => _mutateSelectedConfig('height', v.round()),
                        ),
                      ],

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

                      if (secType == 'image_text' || secType == 'about_split' || secType == 'legacy_split' || cfg.containsKey('bullets')) ...[
                        Divider(height: 22, color: ct.border),
                        Row(
                          children: [
                            Expanded(child: buildInspectorFieldGroupTitle('Bullet Highlights (${bullets.length})', Icons.checklist_rounded)),
                            TextButton.icon(
                              onPressed: () {
                                final next = [...bullets, 'New key highlight point'];
                                _mutateSelectedConfig('bullets', next);
                              },
                              icon: const Icon(Icons.add, size: 14),
                              label: const Text('Add Bullet', style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: cfg['hide_bullets'] != true,
                          title: Text('Show Bullet Points', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                          onChanged: (v) => _mutateSelectedConfig('hide_bullets', !v),
                        ),
                        for (int bi = 0; bi < bullets.length; bi++)
                          Padding(
                            key: ValueKey('sec_${_selectedSectionIdx}_bullet_$bi'),
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    initialValue: bullets[bi],
                                    decoration: InputDecoration(labelText: 'Bullet #${bi + 1}', isDense: true, border: const OutlineInputBorder()),
                                    onChanged: (v) {
                                      final next = [...bullets];
                                      next[bi] = v;
                                      _mutateSelectedConfig('bullets', next);
                                    },
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                                  onPressed: () {
                                    final next = [...bullets]..removeAt(bi);
                                    _mutateSelectedConfig('bullets', next);
                                  },
                                ),
                              ],
                            ),
                          ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: cfg['hide_image'] != true,
                          title: Text('Show Section Photo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                          onChanged: (v) => _mutateSelectedConfig('hide_image', !v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: cfg['hide_stats'] != true,
                          title: Text('Show Right Metric KPIs', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                          onChanged: (v) => _mutateSelectedConfig('hide_stats', !v),
                        ),
                      ],

                      if (itemsListKey != null || mappedFeedKey != null) ...[
                        Divider(height: 22, color: ct.border),
                        buildInspectorFieldGroupTitle('Feed, Grid & Header Action', Icons.grid_view_rounded),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdown<int>(
                                value: const [1, 2, 3, 4, 5].contains((cfg['columns'] as num?)?.toInt())
                                    ? (cfg['columns'] as num).toInt()
                                    : (secType == 'programme_cards' ? 5 : (secType == 'facilities_showcase' || secType == 'quick_strip' ? 4 : 3)),
                                items: const [1, 2, 3, 4, 5],
                                itemLabel: (n) => '$n Cols',
                                label: 'Grid Columns',
                                compact: true,
                                onChanged: (n) => _mutateSelectedConfig('columns', n ?? 3),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: AppSearchableDropdown<int>(
                                value: const [3, 4, 6, 8, 12, 24].contains((cfg['limit'] as num?)?.toInt())
                                    ? (cfg['limit'] as num).toInt()
                                    : 6,
                                items: const [3, 4, 6, 8, 12, 24],
                                itemLabel: (n) => n >= 24 ? 'All (24)' : 'Max $n items',
                                label: 'Display Limit',
                                compact: true,
                                onChanged: (n) => _mutateSelectedConfig('limit', n ?? 6),
                              ),
                            ),
                          ],
                        ),
                        if (_secTrailingLabelCtrl.text.isNotEmpty ||
                            secType == 'event_cards' ||
                            secType == 'news_cards' ||
                            secType == 'gallery_grid' ||
                            secType == 'facilities_showcase') ...[
                          const SizedBox(height: 8),
                          CMSFormField(
                            label: 'Header Action Button Label',
                            controller: _secTrailingLabelCtrl,
                            onChanged: (v) => _mutateSelectedConfig('trailing_label', v),
                          ),
                          const SizedBox(height: 8),
                          CMSPageDropdown(
                            pages: _allPages,
                            valueSlugOrRoute: _secTrailingRouteCtrl.text,
                            label: 'Header Action Button Target',
                            onChanged: (v) {
                              if (v != null) {
                                _secTrailingRouteCtrl.text = v;
                                _mutateSelectedConfig('trailing_route', v);
                              }
                            },
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: cfg['hide_cta'] != true,
                            title: Text('Show Header Action Button', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                            onChanged: (v) => _mutateSelectedConfig('hide_cta', !v),
                          ),
                        ],
                      ],

                      if (itemsListKey != null) ...[
                        Divider(height: 22, color: ct.border),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Items / Cards (${listItems.length})',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading),
                                  ),
                                  if (isUsingFeedFallback)
                                    Text(
                                      'Synced from $mappedFeedKey feed — edit any card to customize',
                                      style: TextStyle(fontSize: 10.5, color: ct.primary, fontWeight: FontWeight.w600),
                                    ),
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (!isUsingFeedFallback && mappedFeedKey != null && rawCfgItems.isNotEmpty)
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () => _mutateSelectedConfig(resolvedListKey, null),
                                    child: const Text('Live Feed', style: TextStyle(fontSize: 11)),
                                  ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () {
                                    final newItem = <String, dynamic>{
                                      if (secType == 'testimonial_slider' || secType == 'testimonials') ...{
                                        'author_name': 'New Reviewer',
                                        'subtitle': 'Parent / Student',
                                        'summary': 'Write quote or testimonial here...',
                                        'rating': 5,
                                        'image_url': '/api/v1/public/media-asset/student_ananya_avatar.png',
                                      } else ...{
                                        'title': 'New Item',
                                        'subtitle': 'Details',
                                        'summary': 'Item description',
                                        'date': '',
                                        'icon': 'star',
                                        'color': '#2563EB',
                                      },
                                    };
                                    final next = [...listItems, newItem];
                                    _mutateSelectedConfig(resolvedListKey, next);
                                  },
                                  icon: const Icon(Icons.add, size: 15),
                                  label: const Text('Add Item', style: TextStyle(fontSize: 11.5)),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (listItems.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(8), border: Border.all(color: ct.border)),
                            child: Text('No items yet. Click "Add Item" above to add cards.', style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                          ),
                        for (int li = 0; li < listItems.length; li++)
                          () {
                            final itemKey = 'sec_${_selectedSectionIdx}_${resolvedListKey}_item_$li';
                            final isCollapsed = _collapsedItemKeys.contains(itemKey);
                            final previewTitle = (listItems[li]['author_name'] ??
                                    listItems[li]['title'] ??
                                    listItems[li]['name'] ??
                                    listItems[li]['label'] ??
                                    listItems[li]['question'] ??
                                    'Item ${li + 1}')
                                .toString();
                            return Container(
                              key: ValueKey(itemKey),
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
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(previewTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: ct.heading)),
                                      ),
                                      IconButton(
                                        icon: Icon(isCollapsed ? Icons.expand_more_rounded : Icons.expand_less_rounded, size: 16),
                                        visualDensity: VisualDensity.compact,
                                        tooltip: isCollapsed ? 'Expand Item' : 'Collapse Item',
                                        onPressed: () => setState(() {
                                          if (isCollapsed) {
                                            _collapsedItemKeys.remove(itemKey);
                                          } else {
                                            _collapsedItemKeys.add(itemKey);
                                          }
                                        }),
                                      ),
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
                                  if (!isCollapsed) ...[
                                    const SizedBox(height: 6),
                                    TextFormField(
                                      initialValue: (listItems[li]['author_name'] ?? listItems[li]['title'] ?? listItems[li]['name'] ?? listItems[li]['label'] ?? listItems[li]['question'] ?? '').toString(),
                                      decoration: const InputDecoration(labelText: 'Title / Author / Name / Question', isDense: true, border: OutlineInputBorder()),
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
                                    TextFormField(
                                      initialValue: (listItems[li]['subtitle'] ?? listItems[li]['academic_level'] ?? '').toString(),
                                      decoration: const InputDecoration(labelText: 'Subtitle / Role / Level', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) {
                                        final next = [...listItems];
                                        final k = next[li].containsKey('academic_level') && !next[li].containsKey('subtitle') ? 'academic_level' : 'subtitle';
                                        next[li] = {...next[li], k: v};
                                        _mutateSelectedConfig(resolvedListKey, next);
                                      },
                                    ),
                                    const SizedBox(height: 8),
                                    TextFormField(
                                      initialValue: (listItems[li]['summary'] ?? listItems[li]['quote'] ?? listItems[li]['body_md'] ?? listItems[li]['description'] ?? listItems[li]['excerpt'] ?? listItems[li]['answer'] ?? listItems[li]['body'] ?? '').toString(),
                                      maxLines: 3,
                                      decoration: const InputDecoration(labelText: 'Quote / Summary / Description / Answer', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) {
                                        final next = [...listItems];
                                        final k = next[li].containsKey('answer')
                                            ? 'answer'
                                            : (next[li].containsKey('quote')
                                                ? 'quote'
                                                : (next[li].containsKey('summary') || secType == 'testimonial_slider'
                                                    ? 'summary'
                                                    : (next[li].containsKey('description') ? 'description' : 'body')));
                                        next[li] = {...next[li], k: v};
                                        _mutateSelectedConfig(resolvedListKey, next);
                                      },
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Tooltip(
                                            message: 'Date / Value / Metric / Year',
                                            child: TextFormField(
                                              initialValue: (listItems[li]['event_date'] ?? listItems[li]['date'] ?? listItems[li]['value'] ?? listItems[li]['year'] ?? '').toString(),
                                              decoration: const InputDecoration(
                                                labelText: 'Date / Metric / Year',
                                                isDense: true,
                                                border: OutlineInputBorder(),
                                              ),
                                              onChanged: (v) {
                                                final next = [...listItems];
                                                final k = next[li].containsKey('event_date')
                                                    ? 'event_date'
                                                    : (next[li].containsKey('value') && !next[li].containsKey('date') ? 'value' : 'date');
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
                                              initialValue: (listItems[li]['badge'] ?? listItems[li]['category'] ?? listItems[li]['tag'] ?? '').toString(),
                                              decoration: const InputDecoration(
                                                labelText: 'Badge / Category',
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
                                    if (secType == 'testimonial_slider' || secType == 'testimonials' || listItems[li].containsKey('rating')) ...[
                                      const SizedBox(height: 8),
                                      AppSearchableDropdown<int>(
                                        value: ((listItems[li]['rating'] as num?)?.toInt() ?? 5).clamp(1, 5),
                                        items: const [5, 4, 3, 2, 1],
                                        itemLabel: (r) => '$r Star${r > 1 ? 's' : ''}',
                                        label: 'Star Rating',
                                        compact: true,
                                        onChanged: (r) {
                                          if (r == null) return;
                                          final next = [...listItems];
                                          next[li] = {...next[li], 'rating': r};
                                          _mutateSelectedConfig(resolvedListKey, next);
                                        },
                                      ),
                                    ],
                                    const SizedBox(height: 8),
                                    TextFormField(
                                      initialValue: (listItems[li]['cta'] ?? listItems[li]['cta_label'] ?? '').toString(),
                                      decoration: const InputDecoration(labelText: 'Item Action / CTA Label', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) {
                                        final next = [...listItems];
                                        next[li] = {...next[li], 'cta': v};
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
                                              initialValue: (listItems[li]['color'] ?? listItems[li]['tint'] ?? '').toString(),
                                              decoration: const InputDecoration(
                                                labelText: 'Color / Tint Hex',
                                                hintText: '#10B981',
                                                isDense: true,
                                                border: OutlineInputBorder(),
                                              ),
                                              onChanged: (v) {
                                                final next = [...listItems];
                                                next[li] = {...next[li], 'color': v, if (next[li].containsKey('tint')) 'tint': v};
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
                                      valueSlugOrRoute: (listItems[li]['route'] ?? listItems[li]['cta_route'] ?? listItems[li]['url'] ?? '').toString(),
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
                                      label: 'Item Image / Photo',
                                      initialValue: (listItems[li]['cover_image_url'] ?? listItems[li]['image_url'] ?? listItems[li]['featured_image_url'] ?? listItems[li]['image'] ?? listItems[li]['thumb'] ?? '').toString(),
                                      onChanged: (v) {
                                        final next = [...listItems];
                                        final imgKey = next[li].containsKey('cover_image_url')
                                            ? 'cover_image_url'
                                            : (next[li].containsKey('image')
                                                ? 'image'
                                                : (next[li].containsKey('thumb') ? 'thumb' : 'image_url'));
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
                                ],
                              ),
                            );
                          }(),
                      ],

                      Divider(height: 22, color: ct.border),
                      buildInspectorFieldGroupTitle('Buttons & Media', Icons.smart_button_outlined),
                      CMSFormField(
                        label: 'Primary CTA Label',
                        controller: _secPrimaryLabelCtrl,
                        onChanged: (v) {
                          _mutateSelectedConfig('primary_label', v);
                          if (cfg.containsKey('cta_label') || secType == 'image_text' || secType == 'button_cta' || secType == 'about_overview') {
                            _mutateSelectedConfig('cta_label', v);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      CMSPageDropdown(
                        pages: _allPages,
                        valueSlugOrRoute: _secPrimaryRouteCtrl.text,
                        label: 'Primary CTA Target Page',
                        onChanged: (v) {
                          if (v != null) {
                            _secPrimaryRouteCtrl.text = v;
                            _mutateSelectedConfig('primary_route', v);
                            if (cfg.containsKey('cta_route') || secType == 'image_text' || secType == 'about_overview') {
                              _mutateSelectedConfig('cta_route', v);
                            }
                            if (secType == 'button_cta') _mutateSelectedConfig('cta_url', v);
                          }
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: cfg['hide_primary_cta'] != true,
                        title: Text('Show Primary CTA Button', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                        onChanged: (v) => _mutateSelectedConfig('hide_primary_cta', !v),
                      ),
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
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: cfg['hide_secondary_cta'] != true,
                        title: Text('Show Secondary CTA Button', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ct.textDark)),
                        onChanged: (v) => _mutateSelectedConfig('hide_secondary_cta', !v),
                      ),
                      const SizedBox(height: 8),
                      CMSImageUploader(
                        label: 'Section Image',
                        controller: _secImgCtrl,
                        onChanged: () => _mutateSelectedConfig('image_url', _secImgCtrl.text),
                      ),
                      const SizedBox(height: 8),
                      CMSFormField(label: 'Video / Embed URL', controller: _secVideoCtrl, onChanged: (v) => _mutateSelectedConfig('video_url', v)),

                      Divider(height: 22, color: ct.border),
                      buildInspectorFieldGroupTitle('Rich Body & Custom Properties', Icons.article_outlined),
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
                      const SizedBox(height: 12),
                      buildInspectorFieldGroupTitle('All Config Keys (${cfg.length})', Icons.tune_outlined),
                      for (final entry in cfg.entries)
                        if (entry.value is String || entry.value is num || entry.value is bool)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey('kv_${_selectedSectionIdx}_${entry.key}'),
                                    initialValue: '${entry.value ?? ''}',
                                    decoration: InputDecoration(
                                      labelText: entry.key,
                                      isDense: true,
                                      border: const OutlineInputBorder(),
                                    ),
                                    onChanged: (v) => _mutateSelectedConfig(entry.key, v),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 15, color: CmsColors.rose),
                                  tooltip: 'Remove ${entry.key}',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _mutateSelectedConfig(entry.key, null),
                                ),
                              ],
                            ),
                          ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(child: CMSFormField(label: 'Add Custom Key', controller: _secCustomKeyCtrl, hint: 'e.g. badge_text')),
                          const SizedBox(width: 6),
                          Expanded(child: CMSFormField(label: 'Value', controller: _secCustomValCtrl, hint: 'Value')),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: () {
                            final k = _secCustomKeyCtrl.text.trim();
                            if (k.isEmpty) return;
                            _mutateSelectedConfig(k, _secCustomValCtrl.text);
                            _secCustomKeyCtrl.clear();
                            _secCustomValCtrl.clear();
                          },
                          icon: const Icon(Icons.add, size: 14),
                          label: const Text('Add Config Key', style: TextStyle(fontSize: 11.5)),
                        ),
                      ),
                    ],
                  ],
                  ),
                ),

                // 2. Design Tab
                ListView(
                  key: const ValueKey('cms_inspector_design_scroll'),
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
                    Row(
                      children: [
                        Expanded(child: CMSFormField(label: 'Gradient Start Hex', controller: _secGradStartCtrl, hint: '#0B3A82', onChanged: (v) => _mutateSelectedStyle('gradient_start', v))),
                        const SizedBox(width: 8),
                        Expanded(child: CMSFormField(label: 'Gradient End Hex', controller: _secGradEndCtrl, hint: '#1D63DC', onChanged: (v) => _mutateSelectedStyle('gradient_end', v))),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Text Hex Color (e.g. #0F172A)', controller: _secTextHexCtrl, onChanged: (v) => _mutateSelectedStyle('text_color', v)),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Card Surface Hex Color', controller: _secCardBgHexCtrl, onChanged: (v) => _mutateSelectedStyle('card_bg_color', v)),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Accent Highlight Hex Color', controller: _secAccentHexCtrl, onChanged: (v) => _mutateSelectedStyle('accent_color', v)),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Border Hex Color', controller: _secBorderHexCtrl, hint: '#DDE6F2', onChanged: (v) => _mutateSelectedStyle('border_color', v)),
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
                      value: style['border_enabled'] == true,
                      title: Text('Show Section Outer Border', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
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
                  key: const ValueKey('cms_inspector_layout_scroll'),
                  padding: const EdgeInsets.all(14),
                  children: [
                    AppSearchableDropdown<String>(
                      value: const ['boxed', 'narrow', 'full_width'].contains((style['width_mode'] ?? 'boxed').toString())
                          ? (style['width_mode'] ?? 'boxed').toString()
                          : 'boxed',
                      items: const ['boxed', 'narrow', 'full_width'],
                      itemLabel: (v) => v == 'full_width' ? 'Full Width' : (v == 'narrow' ? 'Narrow Focus (960px)' : 'Boxed Container (1280px)'),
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
                      value: ((style['padding_y'] as num?)?.toDouble() ?? 40).clamp(0, 120),
                      min: 0,
                      max: 120,
                      divisions: 15,
                      onChanged: (v) => _mutateSelectedStyle('padding_y', v.round()),
                    ),
                    Text('Horizontal Padding: ${(style['padding_x'] as num?)?.toInt() ?? 0} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                    Slider(
                      value: ((style['padding_x'] as num?)?.toDouble() ?? 0).clamp(0, 72),
                      min: 0,
                      max: 72,
                      divisions: 9,
                      onChanged: (v) => _mutateSelectedStyle('padding_x', v.round()),
                    ),
                    Text('Vertical Margin: ${(style['margin_y'] as num?)?.toInt() ?? 0} px', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                    Slider(
                      value: ((style['margin_y'] as num?)?.toDouble() ?? 0).clamp(0, 64),
                      min: 0,
                      max: 64,
                      divisions: 8,
                      onChanged: (v) => _mutateSelectedStyle('margin_y', v.round()),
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
                  key: const ValueKey('cms_inspector_advanced_scroll'),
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
                    CMSFormField(label: 'Admin Note (Internal Only)', controller: _secAdminNoteCtrl, maxLines: 2, onChanged: (v) => _mutateSelectedStyle('admin_note', v)),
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
                    Divider(height: 22, color: ct.border),
                    Text('Raw Section Config JSON', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ct.heading)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _secRawConfigCtrl,
                      maxLines: 8,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                      decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              try {
                                final parsed = jsonDecode(_secRawConfigCtrl.text);
                                if (parsed is Map) {
                                  _pushUndo();
                                  setState(() {
                                    final copy = Map<String, dynamic>.from(_sections[_selectedSectionIdx]);
                                    copy['config'] = Map<String, dynamic>.from(parsed);
                                    _sections[_selectedSectionIdx] = copy;
                                  });
                                  _syncInspectorControllers();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Applied raw JSON config to section.')),
                                  );
                                }
                              } catch (e) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Invalid JSON: $e')),
                                );
                              }
                            },
                            icon: const Icon(Icons.data_object_rounded, size: 15),
                            label: const Text('Apply JSON', style: TextStyle(fontSize: 11.5)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          icon: const Icon(Icons.delete_forever_rounded, color: CmsColors.rose),
                          tooltip: 'Delete Section',
                          onPressed: () => _deleteSection(_selectedSectionIdx),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }
}
